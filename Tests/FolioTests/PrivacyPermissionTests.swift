import XCTest
@testable import FolioCore

final class PrivacyPermissionTests: XCTestCase {
    func testResetArgumentsUseAllOrServiceName() {
        XCTAssertEqual(
            PrivacyPermissionService.resetArguments(service: nil, bundleID: "com.example.App"),
            ["reset", "All", "com.example.App"]
        )
        XCTAssertEqual(
            PrivacyPermissionService.resetArguments(service: "Camera", bundleID: "com.example.App"),
            ["reset", "Camera", "com.example.App"]
        )
    }

    func testCatalogMapsServicesWithoutPrefix() {
        let camera = PrivacyPermissionCatalog.category(forService: "kTCCServiceCamera")
        XCTAssertEqual(camera.tccutilService, "Camera")
        XCTAssertEqual(camera.titleKey, "permissions.category.camera")

        let unknown = PrivacyPermissionCatalog.category(forService: "kTCCServiceFutureFeature")
        XCTAssertEqual(unknown.tccutilService, "FutureFeature")
        XCTAssertNil(unknown.titleKey)
    }

    func testBundleIdentifierValidation() {
        XCTAssertTrue(PrivacyPermissionService.isValidBundleIdentifier("com.infinition.Folio"))
        XCTAssertTrue(PrivacyPermissionService.isValidBundleIdentifier("com.example.my-app_2"))
        XCTAssertFalse(PrivacyPermissionService.isValidBundleIdentifier(""))
        XCTAssertFalse(PrivacyPermissionService.isValidBundleIdentifier("   "))
        XCTAssertFalse(PrivacyPermissionService.isValidBundleIdentifier("com.example App"))
        XCTAssertFalse(PrivacyPermissionService.isValidBundleIdentifier("com.example/App;rm"))
    }

    func testGroupMergesRowsAndSortsCategories() {
        let rows = [
            PrivacyAccessRow(bundleID: "com.example.App", service: "kTCCServiceScreenCapture", granted: false),
            PrivacyAccessRow(bundleID: "com.example.App", service: "kTCCServiceAccessibility", granted: true),
            PrivacyAccessRow(bundleID: "com.example.App", service: "kTCCServiceAccessibility", granted: false, lastModified: Date(timeIntervalSince1970: 100)),
            PrivacyAccessRow(bundleID: "com.example.Other", service: "kTCCServiceCamera", granted: true),
            PrivacyAccessRow(bundleID: "", service: "kTCCServiceCamera", granted: true)
        ]

        let apps = PrivacyPermissionService.group(rows: rows)
        XCTAssertEqual(apps.map(\.bundleID), ["com.example.App", "com.example.Other"])

        let app = apps[0]
        XCTAssertEqual(app.categories.map(\.category.tccutilService), ["ScreenCapture", "Accessibility"])
        XCTAssertEqual(app.grantedCount, 1)
        XCTAssertEqual(app.categories.first { $0.category.tccutilService == "Accessibility" }?.granted, true)
    }

    func testGroupKeepsUnknownServicesAtEnd() {
        let rows = [
            PrivacyAccessRow(bundleID: "com.example.App", service: "kTCCServiceFutureFeature", granted: true),
            PrivacyAccessRow(bundleID: "com.example.App", service: "kTCCServiceCamera", granted: false)
        ]
        let apps = PrivacyPermissionService.group(rows: rows)
        XCTAssertEqual(apps.first?.categories.map(\.category.tccutilService), ["Camera", "FutureFeature"])
    }

    func testInvalidBundleFailsWithoutLaunchingTCCUtil() {
        let service = PrivacyPermissionService()
        let outcome = service.reset(service: nil, bundleID: "bad id")
        XCTAssertFalse(outcome.succeeded)
    }

    func testCatalogTitleKeysExistInBothLocales() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for code in ["en", "fr"] {
            let data = try Data(contentsOf: root.appendingPathComponent("locales/\(code).json"))
            let table = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
            for category in PrivacyPermissionCatalog.all {
                let key = try XCTUnwrap(category.titleKey, "Missing title key for \(category.id)")
                XCTAssertNotNil(table[key], "Missing \(key) in \(code).json")
            }
        }
    }
}
