import UIKit

/// What the app's words call the device they are read on. On an iPhone every sentence reads exactly as
/// written for it, "phone" or "iPhone"; on an iPad both read "iPad".
struct DeviceWording: Equatable, Sendable {
    let isPad: Bool

    /// "phone", or "iPad".
    var phone: String { isPad ? "iPad" : "phone" }

    /// "iPhone", or "iPad".
    var iPhone: String { isPad ? "iPad" : "iPhone" }

    /// The device the app is running on.
    static let current = DeviceWording(isPad: UIDevice.current.userInterfaceIdiom == .pad)
}
