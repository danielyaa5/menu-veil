import XCTest
import CoreGraphics
@testable import MenuVeilCore

final class MenuVeilCoreTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 903)
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 872) // 31pt menu bar

    func testVeilLayoutUsesExactAccessibilityFramesWithFullGlyphPadding() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 34, height: 30),   // Apple
            CGRect(x: 43, y: 0, width: 93, height: 30),   // App Name
            CGRect(x: 135, y: 0, width: 42, height: 30),  // File
            CGRect(x: 176, y: 0, width: 44, height: 30),  // Edit
            CGRect(x: 219, y: 0, width: 50, height: 30),  // View
            CGRect(x: 268, y: 0, width: 70, height: 30)   // Window
        ]

        let layout = VeilGeometry.veilLayout(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            scope: .appMenusOnly
        )

        XCTAssertNotNil(layout)
        XCTAssertEqual(layout!.veilRect.minX, 135 - VeilGeometry.edgeFadePadding, accuracy: 0.01)
        XCTAssertEqual(layout!.veilRect.maxX, 338 + VeilGeometry.edgeFadePadding, accuracy: 0.01)
        XCTAssertEqual(layout!.fullAppMenusMaxX, 338 + VeilGeometry.edgeFadePadding, accuracy: 0.01)
        XCTAssertEqual(layout!.veilRect.height, 30, accuracy: 0.01)
        XCTAssertEqual(layout!.veilRect.maxY, 903, accuracy: 0.01)
    }

    func testVeilLayoutStopsBeforeLeftmostExpandedNativeStatusIconWhileKeepingFullMenuRevealSpan() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 34, height: 30),   // Apple
            CGRect(x: 43, y: 0, width: 72, height: 30),   // Chrome
            CGRect(x: 114, y: 0, width: 509, height: 30)  // File..Help (ends at 623)
        ]

        // Native macOS 27 expanded overflow icons reach all the way left to x = 306
        let layout = VeilGeometry.veilLayout(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            scope: .appMenusOnly,
            leftmostDrawnStatusItemMinX: 306
        )

        XCTAssertNotNil(layout)
        XCTAssertEqual(layout!.veilRect.minX, 114 - VeilGeometry.edgeFadePadding, accuracy: 0.01)
        XCTAssertEqual(layout!.veilRect.maxX, 310, accuracy: 0.01, "Veil stops in the blank left padding of the leftmost real status icon (306 + 4)")
        XCTAssertEqual(layout!.fullAppMenusMaxX, 623 + VeilGeometry.edgeFadePadding, accuracy: 0.01)
    }

    func testVeilLayoutIncludesAppNameWhenConfigured() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 34, height: 30),
            CGRect(x: 43, y: 0, width: 93, height: 30),
            CGRect(x: 135, y: 0, width: 42, height: 30)
        ]

        let layout = VeilGeometry.veilLayout(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            scope: .includeAppName
        )

        XCTAssertNotNil(layout)
        XCTAssertEqual(layout!.veilRect.minX, 43 - VeilGeometry.edgeFadePadding, accuracy: 0.01)
        XCTAssertEqual(layout!.veilRect.maxX, 177 + VeilGeometry.edgeFadePadding, accuracy: 0.01)
    }

    func testVeilLayoutFallbackUsesMeasuredAppNameWidthAndRespectsStatusItem() {
        let layout = VeilGeometry.veilLayout(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: nil,
            scope: .appMenusOnly,
            measuredAppNameWidth: 72,
            fallbackWidth: 240,
            statusItemMinX: 400
        )

        XCTAssertNotNil(layout)
        XCTAssertEqual(layout!.veilRect.minX, 43 + 72 + 16, accuracy: 0.01)
        XCTAssertEqual(layout!.veilRect.maxX, 371, accuracy: 0.01)
    }

    func testVeilLayoutReturnsNilWhenMenuBarAutoHidden() {
        let layout = VeilGeometry.veilLayout(
            screenFrame: screen,
            visibleFrame: screen,
            detectedItemFramesAX: nil,
            scope: .appMenusOnly
        )

        XCTAssertNil(layout)
    }

    func testTriggerZoneIgnoresNativeStatusIconsWhenVeiledAndKeepsFullMenuSpanWhenRevealed() {
        let layout = VeilLayoutResult(
            veilRect: CGRect(x: 106, y: 873, width: 198, height: 30), // stops at 304 (icons start at 306)
            fullAppMenusMaxX: 631
        )

        // Hovering over a real expanded status icon at x=350 must NOT trigger reveal
        XCTAssertFalse(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 350, y: 890),
            screenFrame: screen,
            layout: layout,
            triggerZone: .leftMenuStrip,
            isCurrentlyRevealed: false
        ))

        // Hovering over Apple / App Name / left veil strip DOES trigger reveal
        XCTAssertTrue(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 90, y: 890),
            screenFrame: screen,
            layout: layout,
            triggerZone: .leftMenuStrip,
            isCurrentlyRevealed: false
        ))

        // Once revealed, moving rightward across Bookmarks / Window / Help (x=550) stays revealed
        XCTAssertTrue(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 550, y: 890),
            screenFrame: screen,
            layout: layout,
            triggerZone: .leftMenuStrip,
            isCurrentlyRevealed: true
        ))
    }

    func testHoverStateMachineRevealHideAndPopupTracking() {
        var sm = HoverVeilStateMachine(hideDelay: 0.25)
        let t0 = Date(timeIntervalSince1970: 1000)

        XCTAssertTrue(sm.shouldShowVeil)

        sm.update(mouseInTriggerZone: true, hasOpenPopupMenu: false, now: t0)
        XCTAssertFalse(sm.shouldShowVeil)

        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: false, now: t0.addingTimeInterval(0.1))
        XCTAssertFalse(sm.shouldShowVeil)

        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: false, now: t0.addingTimeInterval(0.36))
        XCTAssertTrue(sm.shouldShowVeil)

        sm.update(mouseInTriggerZone: true, hasOpenPopupMenu: false, now: t0.addingTimeInterval(1.0))
        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: true, now: t0.addingTimeInterval(3.0))
        XCTAssertFalse(sm.shouldShowVeil)

        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: false, now: t0.addingTimeInterval(3.1))
        XCTAssertFalse(sm.shouldShowVeil)
        sm.update(mouseInTriggerZone: false, hasOpenPopupMenu: false, now: t0.addingTimeInterval(3.4))
        XCTAssertTrue(sm.shouldShowVeil)
    }

    func testMissionControlClassifierIgnoresStageManagerLayer19Windows() {
        let displays = [CGRect(x: 0, y: 0, width: 1440, height: 903)]

        XCTAssertFalse(VeilGeometry.isMissionControlWindow(
            ownerName: "WindowManager",
            layer: 19,
            bounds: CGRect(x: -288, y: 238, width: 66, height: 82),
            displayBoundsList: displays
        ))
        XCTAssertFalse(VeilGeometry.isMissionControlWindow(
            ownerName: "WindowManager",
            layer: 19,
            bounds: CGRect(x: -265, y: 130, width: 194, height: 180),
            displayBoundsList: displays
        ))

        XCTAssertTrue(VeilGeometry.isMissionControlWindow(
            ownerName: "WindowManager",
            layer: 14,
            bounds: CGRect(x: 0, y: 0, width: 1440, height: 96),
            displayBoundsList: displays
        ))
        XCTAssertTrue(VeilGeometry.isMissionControlWindow(
            ownerName: "WindowManager",
            layer: 19,
            bounds: CGRect(x: 0, y: 0, width: 1440, height: 903),
            displayBoundsList: displays
        ))
    }

    func testPauseOverridesVeil() {
        var sm = HoverVeilStateMachine()
        XCTAssertTrue(sm.shouldShowVeil)
        sm.setPaused(true)
        XCTAssertFalse(sm.shouldShowVeil)
        sm.setPaused(false)
        XCTAssertTrue(sm.shouldShowVeil)
    }

    func testChevronCoverRectCoversExpandedIndicatorTightly() {
        let ind = CGRect(x: 353, y: 1, width: 18, height: 27)
        let rect = VeilGeometry.chevronCoverRect(
            screenFrame: screen,
            visibleFrame: visible,
            indicatorFrameAX: ind
        )
        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.minX, 350, accuracy: 0.01)
        XCTAssertEqual(rect!.maxX, 374, accuracy: 0.01)
        XCTAssertEqual(rect!.height, 30, accuracy: 0.01)
    }
}
