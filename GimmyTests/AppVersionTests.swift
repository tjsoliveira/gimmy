@testable import Gimmy
import XCTest

/// The About screen must tell which build is installed.
final class AppVersionTests: XCTestCase {
    func testReadsWhatTheBuildWrote() {
        let v = AppVersion(info: [
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "58",
            "GimmyCommit": "40c601d",
            "GimmyBuiltAt": "2026-11-30T19:10:00Z",
        ])
        XCTAssertEqual(v.title, "1.0 (build 58)")
        XCTAssertEqual(v.commit, "40c601d")
        XCTAssertEqual(v.builtText, "30/11/2026 às 16:10", "São Paulo time")
    }

    func testABuildMadeOutsideTheCIHasNoCommit() {
        let v = AppVersion(info: [
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "GimmyCommit": "",
            "GimmyBuiltAt": "$(GIMMY_BUILT_AT)",
        ])
        XCTAssertEqual(v.title, "1.0 (build 1)")
        XCTAssertNil(v.commit)
        XCTAssertNil(v.builtText)
        XCTAssertEqual(AppVersion(info: [:]).title, "— (build —)")
    }
}
