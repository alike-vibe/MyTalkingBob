import UIKit
import UserNotifications

@UIApplicationMain
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var mainViewController: MainViewController?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let win = UIWindow(frame: UIScreen.main.bounds)
        let rootVC = MainViewController()
        mainViewController = rootVC
        win.rootViewController = rootVC
        win.makeKeyAndVisible()
        self.window = win

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        _ = CallManager.shared

        if let url = launchOptions?[.url] as? URL {
            handleDeepLink(url)
        }
        return true
    }

    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        return handleDeepLink(url)
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        BackgroundKeepAlive.shared.beginShortBackgroundTask()
        BackgroundKeepAlive.shared.startIfEnabled()
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        BackgroundKeepAlive.shared.endBackgroundTask()
        ServerClient.shared.startRealtimeLoop()
    }

    @discardableResult
    private func handleDeepLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "talkingbob" else { return false }
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            if action == "listen" {
                self?.mainViewController?.triggerHomeListen()
            } else if action == "call-test" {
                self?.mainViewController?.triggerTestCall()
            }
        }
        return true
    }
}
