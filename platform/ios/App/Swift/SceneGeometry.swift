import UIKit

/// Where the app's size and screen come from, for a phone whose display changes while the app runs (iPhone Duo folds and
/// unfolds between an outer and an inner display, and the window is resized to match; Apple's guidance is to stop reading
/// `UIScreen.main`). Everything that needs "how big is the screen" asks here, at the moment it needs it, not once at launch.
enum SceneGeometry {
    static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }

    /// The screen the app is on now.
    static var screen: UIScreen { scene?.screen ?? UIScreen.main }

    /// The app's window area, in points. Falls back to the screen's before a scene exists.
    static var bounds: CGRect { scene?.coordinateSpace.bounds ?? UIScreen.main.bounds }

    /// Long side over short side of the area the game draws in: 19.5 / 9 on a phone, about 1.4 on a Duo's inner display.
    static var aspect: CGFloat {
        let b = bounds.size
        let long = max(b.width, b.height), short = max(1, min(b.width, b.height))
        return long / short
    }
}
