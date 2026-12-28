import AVFoundation
import Observation
import CryptoKit

// Only a fingerprint of the approved destination and hardware survives a restart.
// Each standby still needs a fresh grant. Device names and Dot display names can change.
@MainActor @Observable final class HandsFreePreference {
    private let defaults: UserDefaults
    private let key = "handsFreeAutoStart.v1"
    private(set) var saved: Data?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        saved = defaults.data(forKey: key)
    }

    func clear() {
        saved = nil
        defaults.removeObject(forKey: key)
    }

    func grant(dot: PersonalDot, camera: CameraModel, mediaUID: String, device: String,
               userConfirmed: Bool = false) -> RemoteHandsFree? {
        guard let id = camera.glassesID, camera.glassesLinked == true, camera.glassesWorn != false,
              !dot.workspace.isEmpty, !dot.id.isEmpty, !dot.thread.isEmpty,
              let scope = try? JSONEncoder().encode([dot.workspace, dot.id, dot.thread, id, mediaUID]) else { return nil }
        let fingerprint = Data(SHA256.hash(data: scope))
        guard userConfirmed ? !camera.backgrounded : saved == fingerprint,
              let grant = RemoteHandsFree(dot: dot, camera: camera, mediaUID: mediaUID,
                                          device: device, restoring: !userConfirmed) else { return nil }
        if userConfirmed {
            saved = fingerprint
            defaults.set(fingerprint, forKey: key)
        }
        grant.onDisable = { [weak self] in
            if self?.saved == fingerprint { self?.clear() }
        }
        return grant
    }
}

// Losing a route invalidates the live grant. Only an explicit opt-out clears the preference.
@MainActor @Observable final class RemoteHandsFree {
    let target: SavedDot
    let mediaUID: String
    let device: String
    let glassesID: String
    weak var camera: CameraModel?
    private(set) var revoked = false
    @ObservationIgnored fileprivate var onDisable: (() -> Void)?

    convenience init?(dot: PersonalDot, camera: CameraModel, mediaUID: String, device: String) {
        self.init(dot: dot, camera: camera, mediaUID: mediaUID, device: device, restoring: false)
    }

    fileprivate init?(dot: PersonalDot, camera: CameraModel, mediaUID: String, device: String, restoring: Bool) {
        guard restoring || !camera.backgrounded, camera.registered, !camera.simulated,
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
        return camera.registered && !camera.simulated && camera.glassesID == glassesID &&
            camera.glassesLinked != false && camera.glassesWorn != false
    }

    func matches(_ dot: PersonalDot, device: String?) -> Bool {
        valid && target == SavedDot(dot) && device == self.device
    }

    func revoke() { revoked = true }

    func turnOff() {
        revoke()
        onDisable?()
        onDisable = nil
    }
}

@MainActor protocol HandsFreeCuePlaying {
    func play(_ cue: HandsFreeSounds.Cue)
    func stop()
}

// Short local UI sounds. The call owns the audio category, route and activation.
@MainActor final class HandsFreeSounds: HandsFreeCuePlaying {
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
