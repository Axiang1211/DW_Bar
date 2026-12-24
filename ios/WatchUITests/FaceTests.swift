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

    func gallery() {
        XCUIDevice.shared.press(.home); sleep(3); shot("g-home")
        at(0.5, 0.5).press(forDuration: 1.6); sleep(2)
        shot("g-long")
        for _ in 0..<5 { at(0.8, 0.45).press(forDuration: 0.02, thenDragTo: at(0.1, 0.45)); sleep(1) }
        shot("g-new")
        at(0.5, 0.45).tap(); sleep(3); shot("g-open")
    }
    func scroll(to label: String) -> XCUIElement {
        let e = face.cells[label].firstMatch
        for _ in 0..<14 {
            if e.exists, e.frame.midY > 80, e.frame.midY < 190 { break }
            XCUIDevice.shared.rotateDigitalCrown(delta: 0.6); sleep(1)
        }
        return e
    }
    func add(group: String, face name: String) {
        gallery()
        let g = scroll(to: group); print("GROUP \(g.exists)"); shot("g-scrolled"); if g.exists { g.tap() } else { at(0.5, 0.5).tap() }; sleep(3)
        shot("group"); dump("group-\(group)")
        for i in 0..<9 {
            let b = face.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
            if b.exists, b.frame.midY > 40, b.frame.midY < 200 { break }
            XCUIDevice.shared.rotateDigitalCrown(delta: 0.4); sleep(1); shot("list\(i)")
        }
        dump("list")
        at(0.5, 0.5).tap(); sleep(3); shot("detail"); dump("detail")
        let a = face.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'add'")).firstMatch
        if a.exists { a.tap() } else { at(0.5, 0.92).tap() }
        sleep(5); shot("added")
    }
    func testExplore() throws {
        continueAfterFailure = true
        let env = (try? String(contentsOfFile: "/tmp/ui-face.txt", encoding: .utf8))?.split(separator: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ["Data Rich", "Infograph"]
        add(group: env[0], face: env[1])
        XCUIDevice.shared.press(.home); sleep(2); shot("face")
        at(0.5, 0.5).press(forDuration: 1.6); sleep(2); shot("long")
        face.buttons["Edit"].firstMatch.tap(); sleep(2); shot("edit")
        for i in 0..<4 { at(0.85, 0.5).press(forDuration: 0.02, thenDragTo: at(0.1, 0.5)); sleep(1); shot("page\(i)") }
        dump("complications")
        at(0.12, 0.12).tap(); sleep(3); shot("slot"); dump("slot")
        for i in 0..<10 {
            let b = face.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'DW Bar'")).firstMatch
            if b.exists, b.frame.midY > 50, b.frame.midY < 210 { b.tap(); sleep(3); break }
            XCUIDevice.shared.rotateDigitalCrown(delta: 0.15); usleep(900_000); if i % 3 == 0 { shot("apps\(i)") }
        }
        shot("dwbar"); dump("dwbar")
        at(0.5, 0.45).tap(); sleep(3); shot("picked"); dump("picked")
        XCUIDevice.shared.press(.home); sleep(2); XCUIDevice.shared.press(.home); sleep(15); shot("done")
    }
}
