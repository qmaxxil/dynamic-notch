import SwiftUI

/// Oben bündig mit dem Bildschirmrand, unten abgerundet.
struct NotchShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(
            bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous
        ).path(in: rect)
    }
}

/// Glasstil der offenen Notch. false = dichtes Liquid Glass ohne Tönung (Standard), true = ganz klar ohne Unschärfe.
enum NotchGlass {
    static let key = "glasGanzKlar"
}

/// Schwarz an der Kamera, darunter Glas. Geschlossen ganz schwarz, damit sie mit der Notch verschmilzt.
private struct NotchBackground: View {
    let isOpen: Bool
    let topHeight: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(NotchGlass.key) private var clear = false

    private var shape: NotchShape { NotchShape(radius: isOpen ? 30 : 10) }

    var body: some View {
        ZStack {
            if isOpen && !reduceTransparency { (clear ? AnyView(clearGlass) : AnyView(glass)).transition(.opacity) }
            // Nur die Kamerazeile ist schwarz und läuft weich ins klare Glas aus, wie beim Control Center.
            let camera = topHeight / NotchModel.openSize.height
            shape.fill(LinearGradient(stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: isOpen ? camera : 1),
                .init(color: .black.opacity(isOpen && !reduceTransparency ? 0 : 1), location: isOpen ? min(camera + 0.07, 1) : 1),
                .init(color: .black.opacity(isOpen && !reduceTransparency ? 0 : 1), location: 1),
            ], startPoint: .top, endPoint: .bottom))
        }
    }

    /// Ganz klar, ohne Unschärfe: nur leicht getönt, mit hellem Glasrand oben und unten.
    private var clearGlass: some View {
        shape.fill(.black.opacity(0.22))
            .overlay {
                shape.stroke(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.06), .white.opacity(0.25)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            }
            .overlay {
                // Weicher Lichtschein am oberen Glasrand, wie bei Apples Glas.
                shape.stroke(.white.opacity(0.12), lineWidth: 6).blur(radius: 6).clipShape(shape)
            }
    }

    @ViewBuilder private var glass: some View {
        if #available(macOS 26, *) {
            // Dichte Liquid-Glass-Variante (.regular) ohne Tönung, milchig wie das Control Center: bricht das Licht an den Rändern und passt sich selbst
            // an helle Hintergründe an, damit weiße Schrift lesbar bleibt.
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            Rectangle().fill(.ultraThinMaterial).clipShape(shape)
        }
    }
}

struct NotchView: View {
    @ObservedObject var model: NotchModel

    @AppStorage(NotchGlass.key) private var clearGlass = false

    var body: some View {
        ZStack(alignment: .top) {
            NotchBackground(isOpen: model.isOpen, topHeight: max(model.notchSize.height, 32))
            if model.isOpen {
                openContent
                    // Ohne Unschärfe braucht weiße Schrift über hellen Fenstern einen Schatten.
                    .shadow(color: .black.opacity(clearGlass ? 0.55 : 0), radius: 2.5)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
            } else if let live = model.live {
                closedContent(live).transition(.opacity)
            }
        }
        .frame(width: model.currentSize.width, height: model.currentSize.height)
        .clipShape(NotchShape(radius: model.isOpen ? 30 : 10))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func closedContent(_ live: LiveActivity) -> some View {
        HStack(spacing: 0) {
            live.left.frame(width: NotchModel.wingWidth)
            Spacer(minLength: model.notchSize.width)
            live.right.frame(width: NotchModel.wingWidth)
        }
        .font(.system(size: 12, weight: .semibold))
        .frame(height: model.notchSize.height)
    }

    private var openContent: some View {
        VStack(spacing: 0) {
            // Tabs liegen links neben der Kamera, der Titel rechts davon.
            HStack(spacing: 4) {
                ForEach(model.modules.filter(\.showsTab), id: \.id) { module in
                    Button {
                        model.selectedID = module.id
                        // Nur echte Klicks merken, nicht Snapshots oder das Ablegen von Dateien.
                        UserDefaults.standard.set(module.id, forKey: "letzterTab")
                    } label: {
                        Image(systemName: module.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 33, height: 22)
                            .background(.white.opacity(module.id == model.selectedID ? 0.2 : 0), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(module.title)
                }
                Spacer()
                Text(model.isDropping ? "Loslassen auf …" : model.selected?.title ?? "")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                // Einstellungen auch hier, weil das Menüleisten-Symbol hinter der Notch verschwinden kann.
                Button { AppMenu.show() } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Einstellungen")
                .accessibilityLabel("Einstellungen")
            }
            .padding(.horizontal, 18)
            .frame(height: max(model.notchSize.height, 32))

            Group {
                if model.isDropping, let files = model.files {
                    DropZonesView(module: files) {
                        model.isDropping = false
                        model.selectedID = files.id
                    }
                } else {
                    model.selected?.view
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(EdgeInsets(top: 8, leading: 20, bottom: 18, trailing: 20))
        }
    }
}
