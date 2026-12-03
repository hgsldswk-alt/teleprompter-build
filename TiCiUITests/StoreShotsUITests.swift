import XCTest

final class StoreShotsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true; executionTimeAllowance = 1500 }

    private let languages: [(code: String, locale: String)] = [("zh-Hans", "zh_CN"), ("en", "en_US"), ("zh-Hant", "zh_TW"), ("ja", "ja_JP")]
    private let pages: [(name: String, args: [String])] = [
        ("voice-camera", ["-camera", "-pro", "-voice"]),
        ("prompter", ["-prompter"]),
        ("appearance", ["-prompter", "-settings"]),
        ("home", []),
        ("milestone", ["-milestone"]),
        ("paywall", ["-paywall"]),
        ("rhythm", ["-rhythm", "-pro"]),
        ("diy", ["-diy", "-pro"]),
        ("clip-tools", ["-clip-tools", "-pro"])
    ]

    func testStoreScreenshots() throws {
        for language in languages {
            for page in pages {
                let app = XCUIApplication()
                app.launchArguments = ["-demo"] + page.args + ["-AppleLanguages", "(" + language.code + ")", "-AppleLocale", language.locale]
                app.launch()
                defer { app.terminate() }
                _ = app.wait(for: .runningForeground, timeout: 10)
                let destination: String?
                switch page.name {
                case "rhythm": destination = "rhythm-screen"
                case "diy": destination = "diy-screen"
                case "clip-tools": destination = "clip-tools-screen"
                default: destination = nil
                }
                if let destination {
                    let opened = app.descendants(matching: .any)[destination].firstMatch.waitForExistence(timeout: 10)
                    XCTAssertTrue(opened, "\(language.code) / \(page.name)\n\(app.debugDescription)")
                    guard opened else { continue }
                }
                if page.name == "clip-tools" {
                    let captions = app.buttons["generateCaptions"]
                    for _ in 0..<3 where !captions.isHittable { app.swipeUp() }
                    let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                        captions.exists && captions.isEnabled && captions.isHittable
                    }, object: nil)
                    let canGenerate = XCTWaiter.wait(for: [ready], timeout: 8) == .completed
                    XCTAssertTrue(canGenerate, "\(language.code) 无法生成演示字幕\n\(app.debugDescription)")
                    guard canGenerate else { continue }
                    captions.tap()
                    let export = app.buttons["exportSRT"]
                    if !export.waitForExistence(timeout: 2) {
                        for _ in 0..<3 where !export.exists { app.swipeUp() }
                    }
                    let generated = export.waitForExistence(timeout: 8)
                    XCTAssertTrue(generated, "\(language.code) 未生成演示字幕\n\(app.debugDescription)")
                    guard generated else { continue }
                }
                Thread.sleep(forTimeInterval: 2)
                let attachment = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
                attachment.name = "store-" + language.code + "-" + page.name
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}
