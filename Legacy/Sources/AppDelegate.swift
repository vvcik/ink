import UIKit

@UIApplicationMain
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let store = LegacyLibraryStore()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let bookshelf = BookshelfViewController(store: store)
        let bookshelfNav = UINavigationController(rootViewController: bookshelf)
        bookshelfNav.tabBarItem = UITabBarItem(title: "书架", image: nil, tag: 0)

        let settings = SettingsViewController(store: store)
        let settingsNav = UINavigationController(rootViewController: settings)
        settingsNav.tabBarItem = UITabBarItem(title: "设置", image: nil, tag: 1)

        let tabBarController = UITabBarController()
        tabBarController.viewControllers = [bookshelfNav, settingsNav]
        tabBarController.tabBar.tintColor = .legacyAccent

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = tabBarController
        window.tintColor = .legacyAccent
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
