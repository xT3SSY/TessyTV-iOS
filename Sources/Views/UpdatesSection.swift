import SwiftUI
import UIKit

/// Sezione "Aggiornamenti" nelle Settings: versione installata, ultima versione
/// pubblicata nella sorgente AltStore/SideStore e pulsanti per aggiungere la sorgente.
struct UpdatesSection: View {
    static let sourceURL = "https://raw.githubusercontent.com/xT3SSY/TessyTV-iOS/main/altstore/source.json"

    @State private var latestVersion: String?
    @State private var latestBuild: Int?
    @State private var checking = false
    @State private var checkFailed = false
    @State private var copied = false

    private let accent = Color(red: 0.96, green: 0.65, blue: 0.25)

    private var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
    private var installedBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }
    private var updateAvailable: Bool {
        guard let b = latestBuild else { return false }
        return b > installedBuild
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Aggiornamenti")
                .font(.subheadline.weight(.bold))
                .foregroundColor(accent)

            Text("Versione installata: \(installedVersion)")
                .font(.caption)
                .foregroundColor(.white.opacity(0.8))

            Group {
                if checking {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.7).tint(.white)
                        Text("Controllo in corso...")
                    }
                } else if updateAvailable, let v = latestVersion {
                    Text("Nuova versione disponibile: \(v). Aprila in AltStore o SideStore e tocca Aggiorna.")
                        .foregroundColor(Color(red: 0.45, green: 0.85, blue: 0.45))
                } else if latestVersion != nil {
                    Text("Hai già l'ultima versione.")
                } else if checkFailed {
                    Text("Impossibile controllare gli aggiornamenti.")
                }
            }
            .font(.caption)
            .foregroundColor(.white.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)

            Text("Aggiungi la sorgente TessyTV ad AltStore o SideStore: da lì l'app si aggiorna da sola (aggiornamento in background) o con un tocco.")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                sourceButton("AltStore", scheme: "altstore")
                sourceButton("SideStore", scheme: "sidestore")
            }

            HStack(spacing: 8) {
                Button {
                    UIPasteboard.general.string = Self.sourceURL
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                } label: {
                    Label(copied ? "Copiato!" : "Copia link sorgente", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.1))
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                Button {
                    Task { await check() }
                } label: {
                    Label("Controlla", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.1))
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                .disabled(checking)
            }
        }
        .padding(14)
        .liquidGlassSurface(cornerRadius: 15)
        .task { await check() }
    }

    private func sourceButton(_ name: String, scheme: String) -> some View {
        Button {
            let encoded = Self.sourceURL.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? Self.sourceURL
            guard let url = URL(string: "\(scheme)://source?url=\(encoded)") else { return }
            UIApplication.shared.open(url) { ok in
                if !ok {
                    // App non installata: copia il link così si può aggiungere a mano
                    UIPasteboard.general.string = Self.sourceURL
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                }
            }
        } label: {
            Text("Aggiungi a \(name)")
                .font(.caption.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(accent)
                .foregroundColor(.black)
                .cornerRadius(10)
        }
    }

    private func check() async {
        checking = true
        checkFailed = false
        defer { checking = false }
        guard let url = URL(string: Self.sourceURL) else { return }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        guard let response = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: response.0) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let app = apps.first(where: { ($0["bundleIdentifier"] as? String) == Bundle.main.bundleIdentifier }) ?? apps.first,
              let latest = (app["versions"] as? [[String: Any]])?.first else {
            checkFailed = true
            return
        }
        latestVersion = latest["version"] as? String
        latestBuild = Int(latest["buildVersion"] as? String ?? "")
    }
}
