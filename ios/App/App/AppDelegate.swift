import UIKit
import Capacitor
import AVFoundation
import MediaPlayer

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Use .ambient so the game does not register with Now Playing / lock screen
        // controls. .playback would suppress the mute switch but unavoidably shows
        // the Now Playing widget - there is no way to prevent WKWebView from
        // populating MPNowPlayingInfoCenter under .playback. .ambient respects the
        // mute switch (standard behavior for games) and never triggers Now Playing.
        // .mixWithOthers lets background music keep playing underneath game audio.
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("[audio] AVAudioSession setup failed: \(error)")
        }

        return true
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        // Called when the app was launched with a url. Feel free to add additional processing here,
        // but if you want the App API to support tracking app url opens, make sure to keep this call
        return ApplicationDelegateProxy.shared.application(app, open: url, options: options)
    }

    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        // Called when the app was launched with an activity, including Universal Links.
        // Feel free to add additional processing here, but if you want the App API to support
        // tracking app url opens, make sure to keep this call
        return ApplicationDelegateProxy.shared.application(application, continue: userActivity, restorationHandler: restorationHandler)
    }

}

// Scene lifecycle (required by the iOS 27 SDK). UIKit builds the window
// from Main.storyboard, per the manifest in Info.plist.
class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    // A URL or user activity that launches the app cold arrives here.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if !connectionOptions.urlContexts.isEmpty {
            self.scene(scene, openURLContexts: connectionOptions.urlContexts)
        }
        if let activity = connectionOptions.userActivities.first {
            self.scene(scene, continue: activity)
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        // Stop all audio the instant the phone locks (or app loses focus).
        // Deactivating the AVAudioSession silences WKWebView audio and removes
        // the Now Playing registration BEFORE the lock screen renders. The web
        // layer also pauses BGM on visibilitychange; this fires earlier.
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        } catch {
            print("[audio] session deactivate failed: \(error)")
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        // Belt-and-suspenders: clear Now Playing again once fully backgrounded.
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        // Re-activate the audio session on return so BGM/SFX work again.
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("[audio] session reactivate failed: \(error)")
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, open: url, options: [:])
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, continue: userActivity, restorationHandler: { _ in })
    }
}
