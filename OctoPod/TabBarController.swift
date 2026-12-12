import UIKit

class TabBarController: UITabBarController, UITabBarControllerDelegate {

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        configureTabIcons()

        if #available(iOS 18.0, *) {
            mode = .tabBar
            if UIDevice.current.userInterfaceIdiom == .pad {
                traitOverrides.horizontalSizeClass = .compact
            }
        }
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        guard viewController === selectedViewController,
              let navigation = viewController as? UINavigationController else { return true }
        switch navigation.topViewController {
        case let panel as PanelViewController:
            panel.panelTabReselected()
        case let settings as SettingsTabViewController:
            settings.scrollToTop()
        default:
            break
        }
        return true
    }

    private func configureTabIcons() {
        for case let navigation as UINavigationController in viewControllers ?? [] {
            let icon: String
            let selectedIcon: String
            switch navigation.viewControllers.first {
            case is PanelViewController:
                icon = "speedometer"
                selectedIcon = icon
            case is MoveViewController:
                icon = "move.3d"
                selectedIcon = icon
            case is TerminalViewController:
                icon = "terminal"
                selectedIcon = "terminal.fill"
            case is FilesTreeViewController:
                icon = "folder"
                selectedIcon = "folder.fill"
            case is SettingsTabViewController:
                icon = "gearshape"
                selectedIcon = "gearshape.fill"
            default:
                continue
            }
            let item = navigation.tabBarItem
            item?.image = UIImage(systemName: icon) ?? item?.image
            item?.selectedImage = UIImage(systemName: selectedIcon) ?? item?.image
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }
    

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshAppearance()
    }

    func refreshAppearance() {
        ThemeUIUtils.applyInterfaceStyle(to: self)
        ThemeUIUtils.applyTheme(tabBar: tabBar)
        // Theme switches happen on the settings tab. The other tabs stay offscreen,
        // so recolor their bars now instead of waiting until the next layout.
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate,
              appDelegate.isCoreDataReady,
              let printerManager = appDelegate.printerManager else {
            return
        }
        let color = printerManager.getDefaultPrinter()?.color
        for case let navigationController as NavigationController in viewControllers ?? [] where navigationController.isViewLoaded {
            navigationController.refreshForPrinterColors(color: color)
        }
    }

    // The window scene consults the root tab controller, not the selected
    // child's top VC. Forward so PanelViewController can own fullscreen policy.
    override var shouldAutorotate: Bool {
        selectedViewController?.shouldAutorotate ?? true
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        selectedViewController?.supportedInterfaceOrientations ?? super.supportedInterfaceOrientations
    }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        selectedViewController?.preferredInterfaceOrientationForPresentation ?? super.preferredInterfaceOrientationForPresentation
    }
}
