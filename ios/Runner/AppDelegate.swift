import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // MAPS_API_KEY is set in ios/Flutter/Secrets.xcconfig (not committed).
    // Without one the map stays blank; the SDK throws if no key was given at all.
    GMSServices.provideAPIKey(Bundle.main.object(forInfoDictionaryKey: "MapsApiKey") as? String ?? "")
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
