import SwiftUI

/// Guida al primo avvio: fumetto sopra la barra in basso, con la freccia che punta
/// alla scheda Settings, per invitare a inserire la lista canali.
struct FirstRunGuideOverlay: View {
    let onDismiss: () -> Void

    private let accent = Color(red: 0.24, green: 0.68, blue: 0.91)   // #3daee9 come su Windows
    private let bubbleFill = Color(red: 0.09, green: 0.11, blue: 0.16)

    var body: some View {
        GeometryReader { geo in
            // Stessa geometria di LiquidGlassFloatingTabBar: margini 14 + 6, 5 schede, spaziatura 4
            let tabCount = CGFloat(AppTab.allCases.count)
            let itemWidth = (geo.size.width - 28 - 12 - 4 * (tabCount - 1)) / tabCount
            let settingsCenterX = geo.size.width - 14 - 6 - itemWidth / 2
            let arrowTrailing = max(16, geo.size.width - settingsCenterX - 9)

            VStack(alignment: .trailing, spacing: 0) {
                Spacer()
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Text("👇")
                            .font(.title3)
                        Text("Per cominciare, inserisci la tua lista nelle Settings")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Incolla il link M3U del tuo provider e tocca \"Salva e Aggiorna Lista\".")
                        .font(.caption)
                        .foregroundColor(Color(red: 0.58, green: 0.77, blue: 0.99))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button(action: onDismiss) {
                            Text("Ho capito")
                                .font(.caption.weight(.bold))
                                .foregroundColor(Color(red: 0.04, green: 0.07, blue: 0.13))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(accent))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .frame(maxWidth: 300, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(bubbleFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(accent, lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.5), radius: 14, x: 0, y: 6)
                )
                .padding(.trailing, 14)

                // Freccia verso la scheda Settings
                GuideArrowDown()
                    .fill(accent)
                    .frame(width: 18, height: 10)
                    .padding(.trailing, arrowTrailing)
                    .padding(.top, -1)
                    .allowsHitTesting(false)

                // Spazio occupato dalla barra flottante (altezza + margine inferiore)
                // (non intercetta i tocchi: la barra sotto, compreso Settings, resta utilizzabile)
                Color.clear.frame(height: 76)
                    .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomTrailing)
        }
    }
}

private struct GuideArrowDown: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
