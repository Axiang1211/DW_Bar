import XCTest

/// Preview branch only: signs in to DeepSeek with a made-up key against a local stand-in server.
final class DeepSeekTests: XCTestCase {
    let app = XCUIApplication()
    var n = 0
    /// A Form row reads as one element, "API 餘額, ¥110.00", so look inside labels and values.
    var showsBalance: Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "¥110.00", "¥110.00")).firstMatch.exists
    }
    func shot(_ name: String) {
        n += 1
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/ui/\(String(format: "%02d", n))-\(name).png"))
    }
    func launch(_ extra: [String] = []) {
        app.launchArguments = ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"] + extra
        app.launch()
    }
    func testFlow() throws {
        continueAfterFailure = true
        app.launchEnvironment["DW_SESSION"] = try String(contentsOfFile: "/tmp/phone.json", encoding: .utf8)
        launch(); sleep(8); shot("overview-before")
        app.tabBars.buttons["設定"].tap(); sleep(2); shot("settings-before")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'DeepSeek'")).firstMatch.tap(); sleep(2); shot("steps")
        let f = app.secureTextFields.firstMatch
        XCTAssertTrue(f.waitForExistence(timeout: 5))
        f.tap(); f.typeText("sk-wrong0123456789abcdef"); app.buttons["登入"].tap(); sleep(3); shot("refused")
        XCTAssertTrue(app.staticTexts["DeepSeek 不接受這把 API key，請檢查或建立新的"].exists)
        f.tap(); f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40) + "sk-test0123456789abcdef"); app.buttons["登入"].tap(); sleep(4); shot("linked")
        XCTAssertTrue(showsBalance, app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap(); sleep(1); shot("settings-after")
        app.tabBars.buttons["總覽"].tap(); sleep(2); app.swipeUp(); sleep(1); shot("overview-after")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'DeepSeek'")).firstMatch.tap(); sleep(2); shot("detail")
        app.launchEnvironment["DW_SESSION"] = nil
        launch(["-dwgallery", "YES"]); sleep(6); shot("widgets")
        launch(); sleep(6)
        app.tabBars.buttons["設定"].tap(); sleep(2)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'DeepSeek'")).firstMatch.tap(); sleep(2)
        XCTAssertTrue(showsBalance, "still linked after a restart")
        app.buttons["登出 DeepSeek"].tap(); sleep(1); shot("sign-out")
        app.buttons["登出"].firstMatch.tap(); sleep(2)
        XCTAssertTrue(app.secureTextFields.firstMatch.exists, "back to the steps")
        app.navigationBars.buttons.firstMatch.tap(); sleep(1)
        app.tabBars.buttons["總覽"].tap(); sleep(2); app.swipeUp(); sleep(1); shot("overview-signed-out")
        XCTAssertFalse(showsBalance)
    }
}
