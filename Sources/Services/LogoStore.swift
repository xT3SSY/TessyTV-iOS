import Foundation
import SwiftUI
import UIKit
import CryptoKit

/// Loghi dei canali: download su richiesta, cache in memoria e su disco (Caches/logo_cache).
/// Ogni logo viene scaricato una sola volta anche se più righe lo chiedono insieme.
actor LogoStore {
    static let shared = LogoStore()

    private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var failed: Set<String> = []
    private let folder: URL
    private let session: URLSession

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = caches.appendingPathComponent("logo_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.countLimit = 600
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 15
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    func image(for urlString: String) async -> UIImage? {
        let key = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.lowercased().hasPrefix("http"), let url = URL(string: key), !failed.contains(key) else { return nil }
        if let img = memory.object(forKey: key as NSString) { return img }
        if let task = inFlight[key] { return await task.value }

        let file = folder.appendingPathComponent(Self.fileName(for: key))
        let session = self.session
        let task = Task<UIImage?, Never>.detached(priority: .utility) {
            if let data = try? Data(contentsOf: file), let img = LogoStore.prepare(data) {
                return img
            }
            var req = URLRequest(url: url)
            req.setValue("IPTVSmartersPro", forHTTPHeaderField: "User-Agent")
            guard let response = try? await session.data(for: req) else { return nil }
            let (data, resp) = response
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            guard let img = LogoStore.prepare(data) else { return nil }
            try? data.write(to: file, options: .atomic)
            return img
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result = result {
            memory.setObject(result, forKey: key as NSString)
        } else {
            failed.insert(key)
        }
        return result
    }

    private static func fileName(for key: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".img"
    }

    /// Decodifica, ritaglia i bordi trasparenti (molti picon hanno ampi margini) e riduce a 160 px.
    nonisolated static func prepare(_ data: Data) -> UIImage? {
        guard let src = UIImage(data: data), let cg = src.cgImage else { return nil }
        let maxSide: CGFloat = 160
        let scale = min(1, maxSide / CGFloat(max(cg.width, cg.height)))
        let w = max(1, Int(CGFloat(cg.width) * scale)), h = max(1, Int(CGFloat(cg.height) * scale))

        // Il contesto alloca e gestisce da sé il proprio buffer di pixel
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = ctx.data else { return src }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaled = ctx.makeImage() else { return src }

        let rowBytes = ctx.bytesPerRow
        let pixels = raw.bindMemory(to: UInt8.self, capacity: rowBytes * h)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where pixels[y * rowBytes + x * 4 + 3] > 16 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return UIImage(cgImage: scaled) }
        let crop = CGRect(x: max(0, minX - 1), y: max(0, minY - 1),
                          width: min(w, maxX - minX + 3), height: min(h, maxY - minY + 3))
        if let cropped = scaled.cropping(to: crop) {
            return UIImage(cgImage: cropped)
        }
        return UIImage(cgImage: scaled)
    }
}

/// Logo del canale (o riquadro con le iniziali se manca), dimensione fissa per allineare le righe.
struct ChannelLogoView: View {
    let urlString: String
    let title: String
    var width: CGFloat = 56
    var height: CGFloat = 34

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                Text(initials)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white.opacity(0.55))
            }
        }
        .frame(width: width, height: height)
        .task(id: urlString) {
            image = nil
            guard !urlString.isEmpty else { return }
            image = await LogoStore.shared.image(for: urlString)
        }
    }

    private var initials: String {
        let words = title.replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        let s = words.prefix(2).compactMap { $0.first }.map { String($0) }.joined().uppercased()
        return s.isEmpty ? "TV" : s
    }
}
