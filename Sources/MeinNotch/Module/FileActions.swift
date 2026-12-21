import AppKit
import PDFKit
import UniformTypeIdentifiers

struct FileError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Alle Datei-Aktionen ohne UI. Originale werden nie verändert, neue Dateien landen in `folder`.
enum FileActions {
    static let textTypes: [UTType] = [.rtf, .rtfd, .plainText] + ["doc", "docx", "odt"].compactMap { UTType(filenameExtension: $0) }

    static func type(of url: URL) -> UTType? { UTType(filenameExtension: url.pathExtension) }
    static func isImage(_ url: URL) -> Bool { type(of: url)?.conforms(to: .image) ?? false }
    static func isText(_ url: URL) -> Bool { type(of: url).map { type in textTypes.contains { type.conforms(to: $0) } } ?? false }

    /// "Name.pdf" → "Name 2.pdf", falls es die Datei schon gibt. Überschreibt nie etwas.
    static func freeURL(_ name: String, _ ext: String, in folder: URL) -> URL {
        var number = 1
        while true {
            let base = number == 1 ? name : "\(name) \(number)"
            let url = folder.appending(path: ext.isEmpty ? base : "\(base).\(ext)")
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    static func resultName(_ urls: [URL]) -> String {
        let first = urls[0].deletingPathExtension().lastPathComponent
        return urls.count == 1 ? first : "\(first) + \(urls.count - 1)"
    }

    // MARK: PDF

    /// Wandelt Bilder und Texte um und fügt alles in der gegebenen Reihenfolge zu einem PDF zusammen.
    @MainActor
    static func makePDF(from urls: [URL], in folder: URL) throws -> URL {
        guard !urls.isEmpty else { throw FileError("Keine Dateien ausgewählt") }
        if urls.count == 1, type(of: urls[0])?.conforms(to: .pdf) == true { throw FileError("Das ist schon ein PDF") }
        let result = PDFDocument()
        for url in urls {
            if type(of: url)?.conforms(to: .pdf) == true {
                guard let document = PDFDocument(url: url), !document.isLocked else {
                    throw FileError("„\(url.lastPathComponent)“ ist geschützt oder beschädigt")
                }
                append(document, to: result)
            } else if isImage(url) {
                result.insert(try imagePage(url), at: result.pageCount)
            } else if isText(url) {
                append(try textDocument(url), to: result)
            } else {
                throw FileError("„\(url.lastPathComponent)“ kann ich nicht in PDF umwandeln")
            }
        }
        let target = freeURL(resultName(urls), "pdf", in: folder)
        guard result.pageCount > 0, result.write(to: target) else { throw FileError("PDF konnte nicht gespeichert werden") }
        return target
    }

    private static func append(_ source: PDFDocument, to target: PDFDocument) {
        for index in 0..<source.pageCount {
            if let page = source.page(at: index)?.copy() as? PDFPage { target.insert(page, at: target.pageCount) }
        }
    }

    private static func imagePage(_ url: URL) throws -> PDFPage {
        let image = NSImage(cgImage: try loadImage(url, maxSize: nil), size: .zero)
        let isLandscape = image.size.width > image.size.height
        let page = CGRect(x: 0, y: 0, width: isLandscape ? 842 : 595, height: isLandscape ? 595 : 842)
        guard let result = PDFPage(image: image, options: [.mediaBox: page, .compressionQuality: 0.85, .upscaleIfSmaller: false]) else {
            throw FileError("„\(url.lastPathComponent)“ konnte nicht gelesen werden")
        }
        return result
    }

    @MainActor
    private static func textDocument(_ url: URL) throws -> PDFDocument {
        let text: NSAttributedString
        if let type = type(of: url), type.conforms(to: .plainText) {
            var encoding = String.Encoding.utf8
            let plain = try String(contentsOf: url, usedEncoding: &encoding)
            text = NSAttributedString(string: plain, attributes: [.font: NSFont.systemFont(ofSize: 11)])
        } else {
            text = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        }
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.topMargin = 56; info.bottomMargin = 56; info.leftMargin = 56; info.rightMargin = 56
        info.isVerticallyCentered = false
        info.horizontalPagination = .fit
        let temporary = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = temporary

        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 483, height: 730))
        view.appearance = NSAppearance(named: .aqua)
        view.textStorage?.setAttributedString(text)
        view.sizeToFit()
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run(), let document = PDFDocument(url: temporary),
              let copy = document.dataRepresentation().flatMap(PDFDocument.init(data:)) else {
            throw FileError("„\(url.lastPathComponent)“ konnte nicht umgewandelt werden")
        }
        return copy
    }

    // MARK: Bilder

    private static func loadImage(_ url: URL, maxSize: Int?) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              // Über den Thumbnail-Weg wird die Kameradrehung (EXIF) mit angewendet.
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: min(maxSize ?? .max, max(width, height)),
              ] as CFDictionary) else {
            throw FileError("„\(url.lastPathComponent)“ konnte nicht gelesen werden")
        }
        return image
    }

    /// Als JPEG mit höchstens 2000 Pixeln Kantenlänge. Transparenz wird weiß.
    static func shrinkImage(_ url: URL, in folder: URL) throws -> URL {
        guard isImage(url) else { throw FileError("Verkleinern geht nur mit Bildern") }
        let image = try loadImage(url, maxSize: 2000)
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw FileError("Bild ist zu groß") }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(.white)
        context.fill(rect)
        context.draw(image, in: rect)
        let target = freeURL("\(url.deletingPathExtension().lastPathComponent) klein", "jpg", in: folder)
        guard let result = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw FileError("Bild konnte nicht gespeichert werden") }
        CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FileError("Bild konnte nicht gespeichert werden") }
        return target
    }

    // MARK: ZIP und Ordner

    static func zip(_ urls: [URL], in folder: URL) throws -> URL {
        guard !urls.isEmpty else { throw FileError("Keine Dateien ausgewählt") }
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appending(path: "zip-\(UUID().uuidString)")
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        for url in urls { _ = try copy(url, to: staging) }
        let target = freeURL(resultName(urls), "zip", in: folder)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", staging.path, target.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw FileError("ZIP konnte nicht erstellt werden") }
        return target
    }

    static func copy(_ url: URL, to folder: URL) throws -> URL {
        let target = freeURL(url.deletingPathExtension().lastPathComponent, url.pathExtension, in: folder)
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }

    static func move(_ url: URL, to folder: URL) throws -> URL {
        if url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { return url }
        let target = freeURL(url.deletingPathExtension().lastPathComponent, url.pathExtension, in: folder)
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
}
