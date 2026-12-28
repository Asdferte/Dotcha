import SwiftUI

enum AppIdentity {
    static let slogan = "Your Dot just got eyes."
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Dotcha"
}

@main
struct DotGlassesApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let standby = StandbyRecoveryController.shared
    private var model: CameraModel { standby.camera }
    var body: some Scene {
        WindowGroup {
            CameraView(model: model, account: standby.account)
                #if DEBUG && targetEnvironment(simulator)
                .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-darkUI") ? .dark :
                    ProcessInfo.processInfo.arguments.contains("-lightUI") ? .light : nil)
                #endif
                .task {
                    #if DEBUG && targetEnvironment(simulator)
                    model.useDemo(true)
                    #else
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-demo") { model.useDemo(true); return }
                    #endif
                    model.configure()
                    #endif
                }
                .onOpenURL { url in Task { await model.open(url) } }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        model.backgrounded = true
                        if model.active && !model.mayUseCamera && model.phase != .permission { model.stop() }
                    } else if phase == .active {
                        model.backgrounded = false
                    }
                }
        }
    }
}
