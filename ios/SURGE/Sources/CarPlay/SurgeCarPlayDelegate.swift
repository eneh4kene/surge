import CarPlay
import Foundation

final class SurgeCarPlayDelegate: NSObject, CPTemplateApplicationSceneDelegate {
    static let shared = SurgeCarPlayDelegate()

    private var interfaceController: CPInterfaceController?
    private weak var sessionMachine: SessionMachine?

    func inject(sessionMachine: SessionMachine) {
        self.sessionMachine = sessionMachine
    }

    // MARK: - CPApplicationDelegate bridge (called from AppDelegate)

    func connect(interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        presentNowPlayingTemplate()
    }

    func disconnect() {
        self.interfaceController = nil
    }

    // MARK: - CPTemplateApplicationSceneDelegate

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController
        presentNowPlayingTemplate()
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        self.interfaceController = nil
    }

    // MARK: - Templates

    private func presentNowPlayingTemplate() {
        let template = CPNowPlayingTemplate.shared
        template.isUpNextButtonEnabled = false
        template.isAlbumArtistButtonEnabled = false
        addNowPlayingButtons(to: template)
        interfaceController?.setRootTemplate(template, animated: false, completion: nil)
    }

    private func addNowPlayingButtons(to template: CPNowPlayingTemplate) {
        // Skip button — load next track
        let skipButton = CPNowPlayingImageButton(
            image: UIImage(systemName: "forward.fill")!
        ) { [weak self] _ in
            // sessionMachine?.send(.playbackEnded)
        }

        template.updateNowPlayingButtons([skipButton])
    }
}
