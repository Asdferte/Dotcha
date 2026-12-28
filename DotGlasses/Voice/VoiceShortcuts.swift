import AppIntents
import Foundation
import Observation
import UIKit

struct SavedDot: Codable, Equatable {
    let workspace, id, thread: String

    init(_ dot: PersonalDot) {
        workspace = dot.workspace
        id = dot.id
        thread = dot.thread
    }

    private static var file: URL {
        #if DEBUG && targetEnvironment(simulator)
        if let id = testID {
            return URL.applicationSupportDirectory.appending(path: "DemoDot-\(id.uuidString).json")
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "DotSelection.json")
    }

    #if DEBUG && targetEnvironment(simulator)
    private static var testID: UUID? {
        ProcessInfo.processInfo.environment["DOTCHA_RELAUNCH_TEST"].flatMap(UUID.init(uuidString:))
    }
    static var isRelaunchTest: Bool { testID != nil }
    #endif

    static func load() -> SavedDot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func save(_ dot: PersonalDot?) throws {
        var url = file
        guard let dot else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Self(dot)).write(to: url, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}

struct VoiceRequest: Identifiable, Equatable {
    enum Action: Equatable { case call, prepare, open, homeCall(PersonalDot) }
    let action: Action
    let id = UUID()
    let deadline = ContinuousClock.now + .seconds(25)
}

@MainActor @Observable final class VoiceLaunch {
    static let shared = VoiceLaunch()
    var pending: VoiceRequest?
    func send(_ action: VoiceRequest.Action) {
        if let pending, pending.deadline > .now { return }
        pending = VoiceRequest(action: action)
    }
}

struct CallPersonalDot: AppIntent {
    static let title: LocalizedStringResource = "Dot에 전화"
    static let description = IntentDescription("앱을 열어 마지막으로 선택한 Dot과 통화합니다. 잠금 해제가 필요할 수 있습니다.")
    static let supportedModes: IntentModes = [.foreground(.immediate)]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult {
        VoiceLaunch.shared.send(.call)
        return .result()
    }
}

struct PrepareDotRemote: AppIntent {
    static let title: LocalizedStringResource = "안경 리모컨 준비"
    static let description = IntentDescription("안경 연결 후 Dot 통화 화면을 열고 Bluetooth 리모컨을 준비합니다. 전화를 걸지 않습니다.")
    static let supportedModes: IntentModes = [.foreground(.immediate)]
    @MainActor func perform() async throws -> some IntentResult {
        VoiceLaunch.shared.send(.prepare)
        return .result()
    }
}

// A Bluetooth automation must not enqueue a foreground launch or change user preferences.
struct RestoreDotRemote: AppIntent {
    static let title: LocalizedStringResource = "안경 리모컨 복구"
    static let description = IntentDescription("앱 화면을 열지 않고 같은 안경에서 상시 대기를 복구합니다. 통화를 시작하지 않습니다.")
    static let supportedModes: IntentModes = [.background]
    @MainActor func perform() async throws -> some IntentResult {
        await StandbyRecoveryController.shared.restoreFromShortcut()
        return .result()
    }
}

struct VoiceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CallPersonalDot(), phrases: ["Call Dot with \(.applicationName)"],
                    shortTitle: "Dot에 전화", systemImageName: "phone.fill")
        AppShortcut(intent: PrepareDotRemote(), phrases: ["Prepare remote with \(.applicationName)"],
                    shortTitle: "안경 리모컨 준비", systemImageName: "eyeglasses")
        AppShortcut(intent: RestoreDotRemote(), phrases: ["Restore remote with \(.applicationName)"],
                    shortTitle: "안경 리모컨 복구", systemImageName: "arrow.clockwise")
    }
}
