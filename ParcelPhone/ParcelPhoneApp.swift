// Parcel on the phone: talks to Parcel on the Mac through the relay, end to end encrypted with the pairing key.
import SwiftUI
import UserNotifications

@main
struct ParcelPhoneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var link = Link.shared
    var body: some Scene {
        WindowGroup { RootView().environmentObject(link) }
    }
}

/// Push: the device token goes to the relay (in the clear; it holds nothing but the token), which sends an
/// alert when an agent starts waiting. Tapping it opens the app on the list.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            if ok { DispatchQueue.main.async { application.registerForRemoteNotifications() } }
        }
        return true
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in Link.shared.pushToken = deviceToken.map { String(format: "%02x", $0) }.joined() }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    /// A tapped notification opens the agent it is about.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let agent = response.notification.request.content.userInfo["agent"] as? String else { return }
        await MainActor.run { Link.shared.openAgent = agent }
    }
}
