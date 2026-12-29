import XCTest
import CoreGraphics
@testable import MenuVeilCore

final class MenuVeilCoreTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 903)
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 872) // 31pt menu bar

    func testVeilRectUsesExactAccessibilityFramesForAppMenusOnly() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 34, height: 30),   // Apple
            CGRect(x: 43, y: 0, width: 93, height: 30),   // App Name
            CGRect(x: 135, y: 0, width: 42, height: 30),  // File
            CGRect(x: 176, y: 0, width: 44, height: 30),  // Edit
            CGRect(x: 219, y: 0, width: 50, height: 30),  // View
            CGRect(x: 268, y: 0, width: 70, height: 30)   // Window
        ]

        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            scope: .appMenusOnly
        )

        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.minX, 135 - VeilGeometry.edgeFadePadding, accuracy: 0.01)
        XCTAssertEqual(rect!.maxX, 338 + VeilGeometry.edgeFadePadding, accuracy: 0.01)
        XCTAssertEqual(rect!.height, 30, accuracy: 0.01) // menuBarHeight - 1pt hairline
        XCTAssertEqual(rect!.maxY, 903, accuracy: 0.01)
    }

    func testVeilRectIncludesAppNameWhenConfigured() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 34, height: 30),
            CGRect(x: 43, y: 0, width: 93, height: 30),
            CGRect(x: 135, y: 0, width: 42, height: 30)
        ]

        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            scope: .includeAppName
        )

        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.minX, 43 - VeilGeometry.edgeFadePadding, accuracy: 0.01)
        XCTAssertEqual(rect!.maxX, 177 + VeilGeometry.edgeFadePadding, accuracy: 0.01)
    }

    func testVeilRectFallbackUsesMeasuredAppNameWidthAndRespectsStatusItem() {
        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: nil,
            scope: .appMenusOnly,
            measuredAppNameWidth: 72,
            fallbackWidth: 220,
            statusItemMinX: 380
        )

        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.minX, 43 + 72 + 16, accuracy: 0.01) // 131pt, well before "File" at 146pt
        XCTAssertEqual(rect!.maxX, 351, accuracy: 0.01)          // stays clear of status item at 380pt
    }

    func testVeilRectClampsToAvoidOverlappingOwnStatusItem() {
        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: nil,
            scope: .appMenusOnly,
            measuredAppNameWidth: 72,
            fallbackWidth: 420,
            statusItemMinX: 360
        )

        XCTAssertNotNil(rect)
        XCTAssertLessThanOrEqual(rect!.maxX, 356, "Veil must never cover its own status bar icon")
    }

    func testVeilRectReturnsNilWhenMenuBarAutoHidden() {
        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: screen,
            detectedItemFramesAX: nil,
            scope: .appMenusOnly
        )

        XCTAssertNil(rect)
    }

    func testTriggerZoneLeftMenuStripIgnoresRightStatusIcons() {
        let veil = CGRect(x: 131, y: 873, width: 220, height: 30)

        XCTAssertTrue(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 200, y: 890),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .leftMenuStrip
        ))

        XCTAssertFalse(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 1350, y: 890),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .leftMenuStrip
        ))

        XCTAssertTrue(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 1350, y: 890),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .entireMenuBar
        ))
    }

    func testHoverStateMachineRevealHideAndPopupTracking() {
        var sm = HoverVeilStateMachine(hideDelay: 0.25)
        let t0 = Date(timeIntervalSince1970: 1000)

        XCTAssertTrue(sm.shouldShowVeil)

        // Hovering reveals immediately
        sm.update(mouseInTriggerZone: true, hasOpenPopupMenu: false, now: t0)
        XCTAssertFalse(sm.shouldShowVeil)

        // Leaving keeps revealed until hideDelay elapses
        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: false, now: t0.addingTimeInterval(0.1))
        XCTAssertFalse(sm.shouldShowVeil)

        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: false, now: t0.addingTimeInterval(0.36))
        XCTAssertTrue(sm.shouldShowVeil)

        // Open popup menu keeps veil hidden even when cursor moves down below the menu bar
        sm.update(mouseInTriggerZone: true, hasOpenPopupMenu: false, now: t0.addingTimeInterval(1.0))
        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: true, now: t0.addingTimeInterval(3.0))
        XCTAssertFalse(sm.shouldShowVeil)

        // Once popup closes, hideDelay starts and then veil returns
        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: false, now: t0.addingTimeInterval(3.1))
        XCTAssertFalse(sm.shouldShowVeil)
        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: false, now: t0.addingTimeInterval(3.4))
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
