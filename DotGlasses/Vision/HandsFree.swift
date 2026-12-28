import AVFoundation
import Observation

// An in-memory grant for one remote session. A normal hangup preserves it for
// redial. Revocation also affects any pending restoration holding the same grant.
@MainActor @Observable final class RemoteHandsFree {
    let target: SavedDot
    let mediaUID: String
    let device: String
    let glassesID: String
    weak var camera: CameraModel?
    private(set) var revoked = false

    init?(dot: PersonalDot, camera: CameraModel, mediaUID: String, device: String) {
        guard !camera.backgrounded, camera.registered, !camera.simulated,
              !camera.active, !camera.registering, !camera.reviewing,
              let id = camera.glassesID, !id.isEmpty, !mediaUID.isEmpty, !device.isEmpty else { return nil }
        self.target = SavedDot(dot)
        self.camera = camera
        self.glassesID = id
        self.mediaUID = mediaUID
        self.device = device
    }

    var valid: Bool {
        guard !revoked, let camera else { return false }
        return camera.registered && !camera.simulated && camera.glassesID == glassesID
    }

    func matches(_ dot: PersonalDot, device: String?) -> Bool {
        valid && target == SavedDot(dot) && device == self.device
    }

    func revoke() { revoked = true }
}

// Short local UI sounds. The call owns the audio category, route and activation.
@MainActor final class HandsFreeSounds {
    enum Cue: String {
        case ready = "HandsFreeReady", confirm = "ConfirmPhoto", capture = "Capture", sent = "Sent", stopped = "Stopped"
    }
    private var player: AVAudioPlayer?

    func play(_ cue: Cue) {
        guard AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType == .bluetoothHFP,
              let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav"),
              let sound = try? AVAudioPlayer(contentsOf: url) else { return }
        player = sound
        sound.volume = CueVolume.selected.gain
        sound.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }
}
