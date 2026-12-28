import AVFoundation
@preconcurrency import WebRTC

struct VoiceLevels: Sendable {
    var incoming: Double?
    var microphone: Double?
    var incomingEnergy: Energy?
    var micEnergy: Energy?

    // Some tracks have only cumulative statistics. Never bridge a stream change or reset.
    struct Energy: Sendable {
        let stream: String
        let total: Double
        let duration: Double

        func rms(since last: Self?) -> Double? {
            guard let last, last.stream == stream else { return nil }
            let seconds = duration - last.duration
            let energy = total - last.total
            guard seconds > 0, seconds <= 1, energy >= 0, energy <= seconds else { return nil }
            return sqrt(energy / seconds)
        }
    }
}

@MainActor protocol VoiceMedia: AnyObject {
    var onOutputStart: ((ContinuousClock.Instant) -> Void)? { get set }
    var connected: Bool { get }
    var failed: Bool { get }
    func sampleLevels(includeMicrophone: Bool, _ result: @escaping @MainActor @Sendable (VoiceLevels) -> Void)
    func offer() async throws -> String
    func accept(_ sdp: String) async throws
    func startAudio(muted: Bool)
    func mute(_ muted: Bool)
    func close()
}

// Read only the output-start marker on the existing channel. Never retain event payloads.
private final class OutputMarker: NSObject, RTCDataChannelDelegate {
    let notify: @Sendable (ContinuousClock.Instant) -> Void
    init(_ notify: @escaping @Sendable (ContinuousClock.Instant) -> Void) { self.notify = notify }
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {}
    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let instant = ContinuousClock.now
        if !buffer.isBinary, VoicePeer.startsOutput(buffer.data) { notify(instant) }
    }
}

@MainActor final class VoicePeer: VoiceMedia {
    var onOutputStart: ((ContinuousClock.Instant) -> Void)?
    private var outputMarker: OutputMarker?
    nonisolated static func startsOutput(_ data: Data) -> Bool {
        struct Event: Decodable { let type: String }
        guard data.count <= 4096 else { return false }
        return (try? JSONDecoder().decode(Event.self, from: data).type) == "output_audio_buffer.started"
    }

    private static let factory: RTCPeerConnectionFactory = {
        RTCSetMinDebugLogLevel(.none)
        RTCInitializeSSL()
        let configuration = RTCAudioSessionConfiguration.webRTC()
        configuration.category = AVAudioSession.Category.playAndRecord.rawValue
        configuration.categoryOptions = [.allowBluetoothHFP, .defaultToSpeaker]
        configuration.mode = AVAudioSession.Mode.voiceChat.rawValue
        RTCAudioSessionConfiguration.setWebRTC(configuration)
        return RTCPeerConnectionFactory()
    }()

    let pc: RTCPeerConnection
    private let mic: RTCAudioTrack
    private let channel: RTCDataChannel
    private let audio = RTCAudioSession.sharedInstance()
    private let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    private var closed = false

    init() throws {
        audio.useManualAudio = true
        audio.isAudioEnabled = false
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        config.iceServers = []
        let factory = Self.factory
        guard let pc = factory.peerConnection(with: config, constraints: constraints, delegate: nil) else {
            throw VoiceFailure(tr("음성 연결을 준비하지 못했습니다."))
        }
        self.pc = pc
        mic = factory.audioTrack(withTrackId: "microphone")
        mic.isEnabled = false
        guard pc.add(mic, streamIds: ["dotglasses"]) != nil,
              let channel = pc.dataChannel(forLabel: "oai-events", configuration: RTCDataChannelConfiguration()) else {
            pc.close()
            throw VoiceFailure(tr("오디오 채널을 열 수 없습니다."))
        }
        self.channel = channel
        outputMarker = OutputMarker { [weak self] instant in
            Task { @MainActor in self?.onOutputStart?(instant) }
        }
        channel.delegate = outputMarker
    }

    var connected: Bool { pc.connectionState == .connected }
    var failed: Bool { [.closed, .failed].contains(pc.connectionState) }

    // Reuse one WebRTC report. The avatar needs scalar levels only, never PCM.
    func sampleLevels(includeMicrophone: Bool, _ result: @escaping @MainActor @Sendable (VoiceLevels) -> Void) {
        pc.statistics { report in
            var levels = VoiceLevels()
            for stat in report.statistics.values {
                guard stat.type == "inbound-rtp" || (includeMicrophone && stat.type == "media-source"),
                      (stat.values["kind"] as? String ?? stat.values["mediaType"] as? String) == "audio"
                else { continue }
                let remote = stat.type == "inbound-rtp"
                if let level = (stat.values["audioLevel"] as? NSNumber)?.doubleValue, (0...1).contains(level) {
                    if remote { levels.incoming = max(levels.incoming ?? 0, level) }
                    else { levels.microphone = max(levels.microphone ?? 0, level) }
                } else if let energy = stat.values["totalAudioEnergy"] as? NSNumber,
                          let duration = stat.values["totalSamplesDuration"] as? NSNumber {
                    let sample = VoiceLevels.Energy(stream: stat.id, total: energy.doubleValue, duration: duration.doubleValue)
                    if remote { levels.incomingEnergy = sample }
                    else { levels.micEnergy = sample }
                }
            }
            Task { @MainActor [levels] in result(levels) }
        }
    }

    func offer() async throws -> String {
        let offer = try await pc.offer(for: constraints)
        guard !closed else { throw CancellationError() }
        try await pc.setLocalDescription(offer)
        return offer.sdp
    }

    func accept(_ sdp: String) async throws {
        guard sdp.hasPrefix("v=0"), sdp.contains("m=audio "), !sdp.contains("m=video ") else {
            throw VoiceFailure(tr("Dot의 오디오 응답 형식을 확인할 수 없습니다."))
        }
        try await pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp))
    }

    func startAudio(muted: Bool) {
        guard !closed, connected else { return }
        mic.isEnabled = !muted
        audio.isAudioEnabled = true
    }

    func mute(_ muted: Bool) { mic.isEnabled = !closed && !muted }

    func close() {
        guard !closed else { return }
        closed = true
        mic.isEnabled = false
        audio.isAudioEnabled = false
        onOutputStart = nil
        channel.delegate = nil
        outputMarker = nil
        channel.close()
        pc.close()
    }
}
