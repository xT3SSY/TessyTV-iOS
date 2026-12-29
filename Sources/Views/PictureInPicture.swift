import SwiftUI
import AVKit
import AVFoundation
import UIKit
import MobileVLCKit

// Picture in Picture.
// - In finestra: AVPlayerLayer + AVPictureInPictureController, comandati dal pulsante PiP dell'app.
// - A schermo intero (player nativo): il pulsante PiP è quello di AVPlayerViewController.
// - VLCKit 3 non supporta il PiP: i canali Live Xtream (.ts) passano al flusso HLS (.m3u8)
//   dello stesso canale; se non parte, si torna a VLC.
extension HybridPlayerController {

    // MARK: Disponibilità

    var canUsePiP: Bool {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return false }
        if useNativeAVPlayer { return avPlayer != nil }
        guard let item = currentMediaItem else { return false }
        return Self.hlsURL(forLive: item.url) != nil
    }

    /// Indirizzo HLS di un canale Live Xtream Codes, oppure nil se l'URL non ha quella forma.
    /// Accetta /live/utente/password/ID(.ts) e /utente/password/ID(.ts).
    static func hlsURL(forLive urlString: String) -> URL? {
        let cleaned = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: cleaned),
              let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }

        var parts = comps.percentEncodedPath.split(separator: "/").map(String.init)
        if parts.count == 4, parts[0].lowercased() == "live" { parts.removeFirst() }
        guard parts.count == 3 else { return nil }

        var streamID = parts[2]
        if streamID.lowercased().hasSuffix(".ts") { streamID = String(streamID.dropLast(3)) }
        guard Int(streamID) != nil else { return nil }

        comps.percentEncodedPath = "/live/\(parts[0])/\(parts[1])/\(streamID).m3u8"
        return comps.url
    }

    // MARK: Comandi

    func togglePiP() {
        if isPiPActive {
            stopPiP()
            return
        }
        guard !isPiPStarting else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            pipMessage = "Questo dispositivo non supporta il Picture in Picture."
            return
        }
        guard let item = currentMediaItem else { return }

        if useNativeAVPlayer, let av = avPlayer {
            if av.rate == 0 { av.play() }
            isPiPStarting = true
            monitorNativePlayback(startPiP: true, timeout: 8, vlcFallback: nil)
        } else if let hls = Self.hlsURL(forLive: item.url) {
            // Chiude prima VLC: molti provider ammettono una sola connessione
            vlcPlayer.stop()
            startNative(url: hls)
            isPiPStarting = true
            monitorNativePlayback(startPiP: true, timeout: 15, vlcFallback: item)
        } else {
            pipMessage = "Il Picture in Picture non è disponibile per questo formato (ad esempio MKV o AVI)."
        }
    }

    /// Chiude il PiP su richiesta dell'app, senza cambiare schermata.
    func stopPiP() {
        if isInlinePiPActive {
            suppressPiPRestore = true
            pipController?.stopPictureInPicture()
        }
        if let vc = systemPiPController {
            systemPiPController = nil
            DispatchQueue.main.async { vc.player = nil }
            refreshPiPState()
        }
    }

    // MARK: Superficie in finestra

    func mountInlineSurface(_ host: AnyObject) {
        inlineHost = host
        if pipController == nil, AVPictureInPictureController.isPictureInPictureSupported() {
            let pip = AVPictureInPictureController(playerLayer: playerLayer)
            pip?.delegate = self
            // Tornando alla Home durante la riproduzione il PiP parte da solo
            pip?.canStartPictureInPictureAutomaticallyFromInline = true
            pipController = pip
        }
        updateInlineLayer()
    }

    func unmountInlineSurface(_ host: AnyObject) {
        guard inlineHost === host else { return }
        inlineHost = nil
        updateInlineLayer()
    }

    /// Il layer in finestra tiene il player solo quando è visibile o in PiP,
    /// così non se lo contende con AVPlayerViewController.
    func updateInlineLayer() {
        let needed = isInlinePiPActive || (inlineHost != nil && systemPiPController == nil)
        let target = needed ? avPlayer : nil
        if playerLayer.player !== target { playerLayer.player = target }
    }

    func refreshPiPState() {
        isPiPActive = isInlinePiPActive || systemPiPController != nil
        updateInlineLayer()
    }

    // MARK: Avvio e ripiego su VLC

    /// Attende che il flusso nativo sia pronto, poi avvia il PiP se richiesto.
    /// Se il flusso non parte e c'è `vlcFallback`, riprende la riproduzione con VLC.
    func monitorNativePlayback(startPiP: Bool, timeout: TimeInterval, vlcFallback: MediaItem?) {
        let session = playbackSession
        let deadline = Date().addingTimeInterval(timeout)
        pollNativePlayback(session: session, deadline: deadline, startPiP: startPiP, vlcFallback: vlcFallback)
    }

    private func pollNativePlayback(session: Int, deadline: Date, startPiP: Bool, vlcFallback: MediaItem?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self, self.playbackSession == session,
                  let item = self.avPlayer?.currentItem else { return }

            if startPiP && self.isPiPActive {
                self.isPiPStarting = false
                return
            }

            if item.status == .readyToPlay {
                if !startPiP { return }
                if self.inlineHost != nil, let pip = self.pipController, pip.isPictureInPicturePossible {
                    self.isPiPStarting = false
                    pip.startPictureInPicture()
                    return
                }
            }

            if item.status == .failed || Date() > deadline {
                self.isPiPStarting = false
                if let original = vlcFallback, let url = URL(string: original.url.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    self.stopAll()
                    self.currentMediaItem = original
                    self.startVLC(url: url)
                    self.pipMessage = "Il provider non offre questo canale in un formato compatibile con il Picture in Picture."
                } else {
                    self.pipMessage = "Impossibile avviare il Picture in Picture per questo contenuto."
                }
                return
            }

            self.pollNativePlayback(session: session, deadline: deadline, startPiP: startPiP, vlcFallback: vlcFallback)
        }
    }

    // MARK: Background

    // Con la modalità background "audio" l'app non viene più sospesa durante la riproduzione:
    // VLC (senza PiP) va fermato, altrimenti continuerebbe a suonare a schermo spento.
    @objc func appDidEnterBackground() {
        guard !useNativeAVPlayer, currentMediaItem != nil, isPlaying else { return }
        resumeVLCOnForeground = true
        if isLiveStream { vlcPlayer.stop() } else { vlcPlayer.pause() }
    }

    @objc func appWillEnterForeground() {
        guard resumeVLCOnForeground else { return }
        resumeVLCOnForeground = false
        if !useNativeAVPlayer { vlcPlayer.play() }
    }
}

// MARK: - PiP dalla finestra

extension HybridPlayerController: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        suppressPiPRestore = false
        isInlinePiPActive = true
        refreshPiPState()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        suppressPiPRestore = false
        isInlinePiPActive = false
        refreshPiPState()
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        isPiPStarting = false
        isInlinePiPActive = false
        refreshPiPState()
        pipMessage = "Impossibile avviare il Picture in Picture: \(error.localizedDescription)"
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        if !suppressPiPRestore { onRestoreFromPiP?(false) }
        // Lascia a SwiftUI il tempo di rimontare la superficie video
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { completionHandler(true) }
    }
}

// MARK: - PiP dal player nativo a schermo intero

extension HybridPlayerController: AVPlayerViewControllerDelegate {
    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        // Riferimento forte: il PiP deve sopravvivere alla chiusura dello schermo intero
        systemPiPController = playerViewController
        refreshPiPState()
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        if systemPiPController === playerViewController { systemPiPController = nil }
        refreshPiPState()
    }

    func playerViewController(_ playerViewController: AVPlayerViewController,
                              failedToStartPictureInPictureWithError error: Error) {
        if systemPiPController === playerViewController { systemPiPController = nil }
        refreshPiPState()
    }

    func playerViewController(_ playerViewController: AVPlayerViewController,
                              restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        onRestoreFromPiP?(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { completionHandler(true) }
    }
}

// MARK: - Viste

/// Video del player nativo in finestra. Il layer appartiene al controller,
/// quindi il PiP continua anche se la vista viene smontata (es. scheda Settings).
struct InlinePlayerSurface: UIViewRepresentable {
    let controller: HybridPlayerController

    final class HostView: UIView {
        weak var videoLayer: AVPlayerLayer?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let videoLayer = videoLayer, videoLayer.superlayer === layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            videoLayer.frame = bounds
            CATransaction.commit()
        }
    }

    func makeCoordinator() -> HybridPlayerController { controller }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.backgroundColor = .black
        controller.playerLayer.videoGravity = .resizeAspect
        view.layer.addSublayer(controller.playerLayer)
        view.videoLayer = controller.playerLayer
        controller.mountInlineSurface(view)
        return view
    }

    func updateUIView(_ uiView: HostView, context: Context) {}

    static func dismantleUIView(_ uiView: HostView, coordinator: HybridPlayerController) {
        coordinator.unmountInlineSurface(uiView)
    }
}

/// Icona del pulsante PiP, con indicatore durante l'avvio.
struct PiPIcon: View {
    @ObservedObject var controller: HybridPlayerController

    var body: some View {
        if controller.isPiPStarting {
            ProgressView().tint(.white).scaleEffect(0.7)
        } else {
            Image(systemName: controller.isPiPActive ? "pip.exit" : "pip.enter")
        }
    }
}

/// Avviso mostrato quando il PiP non può partire.
struct PiPMessageAlert: ViewModifier {
    @ObservedObject var controller: HybridPlayerController

    func body(content: Content) -> some View {
        content.alert(
            "Picture in Picture",
            isPresented: Binding(
                get: { controller.pipMessage != nil },
                set: { if !$0 { controller.pipMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(controller.pipMessage ?? "")
        }
    }
}
