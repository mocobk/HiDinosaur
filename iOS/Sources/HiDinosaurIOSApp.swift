import SwiftUI
import UIKit
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if canImport(HiDinosaurAppShared)
import HiDinosaurAppShared
#endif

@main
struct HiDinosaurIOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: AppViewModel

    init() {
        // `--autotest` / `--autotest-hold` swap in a scripted camera so no system
        // permission prompt appears during automated runs.
        let controller: AppController
        if CommandLine.arguments.contains("--autotest")
            || CommandLine.arguments.contains("--autotest-hold") {
            controller = AppController(cameraSource: ScriptedCameraSource(stateOnStart: .permissionDenied))
        } else {
            controller = AppController()
        }
        _model = StateObject(wrappedValue: AppViewModel(controller: controller))
    }

    var body: some Scene {
        WindowGroup {
            IOSRootView(model: model)
                .background(OrientationReader(model:model))
                .onAppear { model.start() }
                .onChange(of: scenePhase) { phase in
                    model.handleScenePhase(phase)
                }
                .task {
                    await IOSAutotest.runIfRequested(model: model)
                }
        }
    }
}

/// Observe this window, including 180° transitions with unchanged size.
/// A device notification can arrive before UIKit commits a new orientation.
private struct OrientationReader: UIViewControllerRepresentable {
    let model: AppViewModel
    func makeUIViewController(context:Context) -> Observer {
        let reader = Observer()
        reader.model = model
        return reader
    }
    func updateUIViewController(_ reader: Observer, context:Context) { reader.sync() }

    final class Observer: UIViewController {
        weak var model: AppViewModel?
        override func viewDidAppear(_ animated:Bool) {
            super.viewDidAppear(animated)
            sync()
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            sync()
        }
        override func viewWillTransition(to size:CGSize, with coordinator:UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to:size,with:coordinator)
            coordinator.animate(alongsideTransition:nil) { [weak self] _ in self?.sync() }
        }
        func sync() {
            guard let current = viewIfLoaded?.window?.windowScene?.interfaceOrientation,
                  current != .unknown, current.rawValue != model?.cameraLayout.orientation.rawValue else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let value = self.viewIfLoaded?.window?.windowScene?.interfaceOrientation else { return }
                self.model?.updateCameraOrientation(interfaceOrientation:value.rawValue)
            }
        }
    }
}
