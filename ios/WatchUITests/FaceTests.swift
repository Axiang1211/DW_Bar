import XCTest

/// Preview branch only: drives the simulator's watch face by hand-like touches.
final class FaceTests: XCTestCase {
    let face = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
    var n = 0
    func shot(_ name: String) {
        n += 1
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let path = "/tmp/ui/\(String(format: "%02d", n))-\(name).png"
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { print("SHOT-FAIL \(error)") }
    }
    func at(_ x: Double, _ y: Double) -> XCUICoordinate { face.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    func dump(_ t: String) { print("TREE-\(t)\n\(face.debugDescription.prefix(6000))\nTREE-END") }

    func testExplore() throws {
        continueAfterFailure = true
        XCUIDevice.shared.press(.home); sleep(3)
        print("STATE \(face.state.rawValue)")
        shot("home"); dump("home")
        at(0.5, 0.5).press(forDuration: 1.6); sleep(2)
        shot("long"); dump("long")
        let edit = face.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'edit' OR label CONTAINS '編輯'")).firstMatch
        print("EDIT \(edit.exists)")
        // To the far right: "New".
        for i in 0..<8 { at(0.8, 0.45).press(forDuration: 0.02, thenDragTo: at(0.1, 0.45)); sleep(1); if i % 3 == 2 { shot("swipe\(i)") } }
        sleep(1); shot("new"); dump("new")
        at(0.5, 0.45).tap(); sleep(3); shot("newtap"); dump("newtap")
        for i in 0..<6 { XCUIDevice.shared.rotateDigitalCrown(delta: 0.6); sleep(1); shot("crown\(i)") }
        dump("gallery")
    }
}
