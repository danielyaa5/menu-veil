import XCTest
import CoreGraphics
@testable import MenuVeilCore

final class MenuVeilCoreTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    private let visible = CGRect(x: 0, y: 0, width: 1728, height: 1080) // 37pt menu bar

    func testVeilRectUsesExactAccessibilityFramesForAppMenusOnly() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 28, height: 37),   // Apple
            CGRect(x: 38, y: 0, width: 92, height: 37),   // App Name
            CGRect(x: 130, y: 0, width: 42, height: 37),  // File
            CGRect(x: 172, y: 0, width: 44, height: 37),  // Edit
            CGRect(x: 216, y: 0, width: 48, height: 37),  // View
            CGRect(x: 264, y: 0, width: 68, height: 37),  // Window
            CGRect(x: 332, y: 0, width: 48, height: 37)   // Help
        ]

        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            primaryScreenHeight: screen.height,
            scope: .appMenusOnly
        )

        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.minX, 130 - VeilGeometry.horizontalPadding, accuracy: 0.01)
        XCTAssertEqual(rect!.maxX, 380 + VeilGeometry.horizontalPadding, accuracy: 0.01)
        XCTAssertEqual(rect!.height, 36, accuracy: 0.01) // menuBarHeight - 1pt hairline
        XCTAssertEqual(rect!.maxY, 1117, accuracy: 0.01)
    }

    func testVeilRectIncludesAppNameWhenConfigured() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 28, height: 37),
            CGRect(x: 38, y: 0, width: 92, height: 37),
            CGRect(x: 130, y: 0, width: 42, height: 37)
        ]

        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            primaryScreenHeight: screen.height,
            scope: .includeAppName
        )

        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.minX, 38 - VeilGeometry.horizontalPadding, accuracy: 0.01)
        XCTAssertEqual(rect!.maxX, 172 + VeilGeometry.horizontalPadding, accuracy: 0.01)
    }

    func testVeilRectFallsBackWhenAccessibilityUnavailable() {
        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: nil,
            primaryScreenHeight: screen.height,
            scope: .appMenusOnly,
            fallbackWidth: 400
        )

        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.minX, VeilGeometry.fallbackStartX(for: .appMenusOnly), accuracy: 0.01)
        XCTAssertEqual(rect!.width, 400, accuracy: 0.01)
    }

    func testVeilRectReturnsNilWhenMenuBarAutoHidden() {
        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: screen, // 0pt menu bar
            detectedItemFramesAX: nil,
            primaryScreenHeight: screen.height,
            scope: .appMenusOnly
        )

        XCTAssertNil(rect)
    }

    func testTriggerZoneLeftMenuStripIgnoresRightStatusIcons() {
        let veil = CGRect(x: 130, y: 1081, width: 260, height: 36)

        // Hovering over File/Edit triggers reveal
        XCTAssertTrue(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 200, y: 1100),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .leftMenuStrip
        ))

        // Hovering over right-side clock/status icons does not trigger reveal
        XCTAssertFalse(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 1650, y: 1100),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .leftMenuStrip
        ))

        // Unless entireMenuBar mode is selected
        XCTAssertTrue(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 1650, y: 1100),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .entireMenuBar
        ))
    }

    func testHoverStateMachineRevealHideAndClickTracking() {
        var sm = HoverVeilStateMachine(hideDelay: 0.25)
        let t0 = Date(timeIntervalSince1970: 1000)

        XCTAssertTrue(sm.shouldShowVeil)

        // Hovering reveals immediately
        sm.update(mouseInTriggerZone: true, now: t0)
        XCTAssertFalse(sm.shouldShowVeil)

        // Leaving keeps revealed until hideDelay elapses
        sm.update(mouseInTriggerZone: false, now: t0.addingTimeInterval(0.1))
        XCTAssertFalse(sm.shouldShowVeil)

        sm.update(mouseInTriggerZone: false, now: t0.addingTimeInterval(0.25))
        XCTAssertFalse(sm.shouldShowVeil)

        sm.update(mouseInTriggerZone: false, now: t0.addingTimeInterval(0.36))
        XCTAssertTrue(sm.shouldShowVeil)

        // Clicking a menu keeps it revealed even after leaving the menu bar strip
        sm.update(mouseInTriggerZone: true, now: t0.addingTimeInterval(1.0))
        sm.registerMenuBarClick()
        sm.update(mouseInTriggerZone: false, now: t0.addingTimeInterval(5.0))
        XCTAssertFalse(sm.shouldShowVeil)

        // Ending tracking (click outside or Escape) starts hideDelay and then re-veils
        sm.endMenuTracking(now: t0.addingTimeInterval(5.1))
        sm.update(mouseInTriggerZone: false, now: t0.addingTimeInterval(5.4))
        XCTAssertTrue(sm.shouldShowVeil)
    }

    func testPauseOverridesVeil() {
        var sm = HoverVeilStateMachine()
        XCTAssertTrue(sm.shouldShowVeil)
        sm.setPaused(true)
        XCTAssertFalse(sm.shouldShowVeil)
        sm.setPaused(false)
        XCTAssertTrue(sm.shouldShowVeil)
    }
}
