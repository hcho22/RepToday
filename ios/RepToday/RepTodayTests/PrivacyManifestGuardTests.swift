import XCTest

/// Fails the default `RepToday` test run if the app's privacy manifest (`PrivacyInfo.xcprivacy`) is
/// dropped from the bundle or loses a declaration App Store Connect checks on upload.
///
/// The manifest is a resource Apple's tooling reads and the app never does, so nothing at runtime would
/// notice it missing: an upload would only draw an ITMS-91053 warning (an undeclared required-reason
/// API) and the privacy report would understate what the app collects. This reads the copy inside the
/// built app - the test bundle is hosted by `RepToday.app`, so `Bundle.main` is the app - which proves
/// the project wiring as well as the file.
///
/// The collected data types are pinned exactly, with their Linked flags, so a change to them is a
/// deliberate edit here and in `docs/privacy-manifest.md`, which maps each one to the App Privacy
/// answers in App Store Connect.
final class PrivacyManifestGuardTests: XCTestCase {

    private func manifest() throws -> [String: Any] {
        let url = try XCTUnwrap(
            Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "PrivacyInfo.xcprivacy is not in the app bundle"
        )
        XCTAssertEqual(
            url.deletingLastPathComponent().standardizedFileURL,
            Bundle.main.bundleURL.standardizedFileURL,
            "PrivacyInfo.xcprivacy must sit at the root of the app bundle"
        )
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: Any], "PrivacyInfo.xcprivacy is not a dictionary plist")
    }

    func testDeclaresNoTracking() throws {
        let manifest = try manifest()
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyTrackingDomains"] as? [String])?.isEmpty, true)
    }

    func testDeclaresUserDefaultsForTheAppOnly() throws {
        let types = try XCTUnwrap(try manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let reasons = Dictionary(
            uniqueKeysWithValues: types.compactMap { entry -> (String, [String])? in
                guard let type = entry["NSPrivacyAccessedAPIType"] as? String,
                      let reasons = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] else { return nil }
                return (type, reasons)
            }
        )
        XCTAssertEqual(reasons.count, types.count, "every accessed-API entry needs a type and reasons")
        // CA92.1: read and written only by this app. No App Group is shared, so not 1C8F.1.
        XCTAssertEqual(reasons, ["NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"]])
    }

    func testDeclaresTheCollectedDataTypesTheAppPrivacyAnswersUse() throws {
        let types = try XCTUnwrap(try manifest()["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        var linked: [String: Bool] = [:]
        for entry in types {
            let type = try XCTUnwrap(entry["NSPrivacyCollectedDataType"] as? String)
            XCTAssertNil(linked[type], "\(type) is declared twice")
            linked[type] = try XCTUnwrap(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool, type)
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool, false, type)
            let purposes = try XCTUnwrap(entry["NSPrivacyCollectedDataTypePurposes"] as? [String], type)
            XCTAssertFalse(purposes.isEmpty, "\(type) needs at least one purpose")
        }
        let prefix = "NSPrivacyCollectedDataType"
        XCTAssertEqual(linked, [
            // The account and what it stores.
            prefix + "EmailAddress": true,
            prefix + "Name": true,
            prefix + "UserID": true,
            prefix + "Fitness": true,
            prefix + "Health": true,
            prefix + "PhotosorVideos": true,
            prefix + "OtherUserContent": true,
            prefix + "PurchaseHistory": true,
            prefix + "OtherDataTypes": true,
            // The anonymous usage measurement, keyed only by a random per-install id.
            prefix + "ProductInteraction": false,
            prefix + "PerformanceData": false,
            prefix + "DeviceID": false,
        ])
    }
}
