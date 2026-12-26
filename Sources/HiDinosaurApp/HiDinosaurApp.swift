import SwiftUI
import AppKit
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if canImport(HiDinosaurAppShared)
import HiDinosaurAppShared
#endif

@main
struct HiDinosaurApp: App {
    @StateObject private var model: AppViewModel

    init() {
        // `--autotest` uses a scripted camera so that no permission prompt is triggered.
        let controller: AppController
        if CommandLine.arguments.contains("--autotest") {
            controller = AppController(cameraSource: ScriptedCameraSource(stateOnStart: .permissionDenied))
        } else {
            controller = AppController()
        }
        _model = StateObject(wrappedValue: AppViewModel(controller: controller))
    }

    var body: some Scene {
        WindowGroup("HiDinosaur") {
            RootView(model: model)
                .task {
                    await Autotest.runIfRequested(model: model)
                }
        }
        .defaultSize(width: 1180, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 HiDinosaur") {
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: "HiDinosaur",
                        .init(rawValue: "Copyright"): "HiDinosaur · Blender Edition 2.4"
                    ])
                }
            }
        }
    }
}
