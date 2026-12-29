import Foundation
import Observation
import MWDATCore
import MWDATInputs

// Only the glasses' physical shutter is requested. Touchpad gestures,
// action buttons and the neural band remain available to the system.
@MainActor @Observable final class GlassesShutter {
    enum Status {
        case off, connecting, ready, unavailable, paused

        var label: String {
            switch self {
            case .off: return tr("촬영 버튼 꺼짐")
            case .connecting: return tr("안경 촬영 버튼 연결 중")
            case .ready: return tr("안경 위 버튼 한 번 · 사진 바로 전송")
            case .unavailable: return tr("촬영 버튼 연결 실패 · 음성으로 요청하세요")
            case .paused: return tr("안경 세션 일시 정지 · 버튼 전송 중지")
            }
        }
    }

    private(set) var status: Status = .off {
        didSet {
            guard status != oldValue else { return }
            if status == .ready, !recovering { canRecover = true }
            if status == .ready { recovering = false }
            onStatus?(status)
        }
    }
    @ObservationIgnored private var onStatus: ((Status) -> Void)?
    @ObservationIgnored private var recovery: Task<Void, Never>?
    @ObservationIgnored private var canRecover = false
    @ObservationIgnored private var recovering = false
    @ObservationIgnored private var retryDue = false
    @ObservationIgnored private var inputs: Inputs?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var tokens: [any AnyListenerToken] = []
    @ObservationIgnored private var subscription = UUID()
    @ObservationIgnored private var previousTimestamp: Int64?
    @ObservationIgnored private var onPress: (() -> Void)?
    @ObservationIgnored var resume: (() -> Void)?

    func enable(onPress: @escaping () -> Void, resume: @escaping () -> Void,
                onStatus: @escaping (Status) -> Void) {
        self.onPress = onPress
        self.resume = resume
        self.onStatus = onStatus
        status = .connecting
    }

    func disable(session: DeviceSession?) {
        recovery?.cancel()
        recovery = nil
        canRecover = false
        recovering = false
        retryDue = false
        onStatus = nil
        status = .off
        onPress = nil
        resume = nil
        previousTimestamp = nil
        let attached = inputs != nil
        detach()
        if attached, let session, session.state == .started { try? session.removeInputs() }
    }

    // Session shutdown removes the capability itself. Invalidate all queued
    // events first, including callbacks that outlive a disable/re-enable cycle.
    func detach() {
        subscription = UUID()
        listening?.cancel()
        listening = nil
        inputs = nil
        let old = tokens
        tokens.removeAll()
        Task { for token in old { await token.cancel() } }
        if status == .ready { status = .connecting }
    }

    func interrupted(paused: Bool = false) {
        guard status != .off, status != .paused else { return }
        status = paused ? .paused : .unavailable
        // The owning camera tears down the paused session, including its inputs.
        // Wait for the interruption to settle. Never replay an input or open a camera.
        guard paused, canRecover else { return }
        canRecover = false
        recovery = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            guard let self, status == .paused, !Task.isCancelled else { return }
            retryDue = true
            resume?()
        }
    }

    // Called only after the original call, glasses and live listener are rechecked.
    func resumeAfterPause() {
        guard status == .paused, retryDue, inputs == nil else { return }
        retryDue = false
        recovering = true
        status = .connecting
    }

    func acceptedPress() {
        // A real, accepted press replenishes the single reconnect attempt.
        if status == .ready { canRecover = true }
    }

    func attach(to session: DeviceSession) {
        guard status == .connecting, inputs == nil, session.state == .started else { return }
        let configuration = InputsConfiguration(sources: [.captureButton], consumeBack: false)
        guard let input = try? session.addInputs(configuration: configuration) else {
            interrupted()
            return
        }
        inputs = input
        let id = subscription
        tokens.append(input.statePublisher.listen { [weak self] _ in
            Task { @MainActor in self?.updateState(id) }
        })
        tokens.append(input.errorPublisher.listen { [weak self] _ in
            Task { @MainActor in
                guard let self, self.subscription == id else { return }
                self.interrupted()
            }
        })
        updateState(id)
        listening = Task { [weak self] in
            for await event in input.events {
                guard !Task.isCancelled, let self, subscription == id else { return }
                guard case .capture(.shortPress, source: .captureButton, timestampMs: let timestamp) = event,
                      input.state == .active, status == .ready, session.state == .started else { continue }
                // Drain presses while busy too. An old press must never become
                // an instruction to send another photo later.
                guard previousTimestamp != timestamp || timestamp == 0 else { continue }
                previousTimestamp = timestamp
                onPress?()
            }
            if let self, subscription == id { interrupted() }
        }
    }

    private func updateState(_ id: UUID) {
        guard subscription == id, let inputs, status == .connecting || status == .ready else { return }
        switch inputs.state {
        case .active: status = .ready
        case .inactive, .deactivating: if status == .ready { interrupted() }
        case .activating: break
        @unknown default: interrupted()
        }
    }
}
