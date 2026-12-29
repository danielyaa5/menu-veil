import XCTest
import CoreGraphics
@testable import MenuVeilCore

final class MenuVeilCoreTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 903)
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 872) // 31pt menu bar

    func testVeilRectUsesExactAccessibilityFramesWithFullGlyphPadding() {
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
        XCTAssertEqual(rect!.height, 30, accuracy: 0.01)
        XCTAssertEqual(rect!.maxY, 903, accuracy: 0.01)
    }

    func testVeilRectCoversOverflowChevronWhenRequested() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 34, height: 30),
            CGRect(x: 43, y: 0, width: 72, height: 30),
            CGRect(x: 114, y: 0, width: 509, height: 30) // Chrome File..Help
        ]
        let chevron = CGRect(x: 640, y: 1, width: 18, height: 27)

        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            scope: .appMenusOnly,
            overflowIndicatorFrameAX: chevron,
            coverOverflowIndicator: true
        )

        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.maxX, chevron.maxX + 2, accuracy: 0.01)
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
            fallbackWidth: 240,
            statusItemMinX: 400
        )

        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.minX, 43 + 72 + 16, accuracy: 0.01)
        XCTAssertEqual(rect!.maxX, 371, accuracy: 0.01)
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

    func testInlineIconLayoutPacksRightAlignedAndPreservesLeftRevealReserve() {
        let veil = CGRect(x: 110, y: 873, width: 150, height: 30)
        let items = [
            InlineIconSlotSpec(id: "a", width: 32),
            InlineIconSlotSpec(id: "b", width: 32),
            InlineIconSlotSpec(id: "c", width: 32),
            InlineIconSlotSpec(id: "d", width: 32),
            InlineIconSlotSpec(id: "e", width: 32)
        ]

        let layout = VeilGeometry.layoutInlineIcons(items: items, in: veil)
        // Available width: 150 - 4 (rightInset) - 18 (leftReserve) = 128pt -> fits 3 items (32*3 + 2*2 = 100pt), 4th would be 134pt > 128pt
        XCTAssertEqual(layout.placed.count, 3)
        XCTAssertEqual(layout.overflowCount, 2)
        XCTAssertGreaterThanOrEqual(layout.placed.last!.localFrame.minX, VeilGeometry.inlineIconsLeftReserve)
        XCTAssertEqual(layout.globalOccupiedMinX!, veil.minX + layout.placed.last!.localFrame.minX, accuracy: 0.01)
    }

    func testTriggerZonePreservesClickabilityOverInlineIconsAndRevealsOnLeftZone() {
        let veil = CGRect(x: 110, y: 873, width: 520, height: 30)
        let iconsMinX: CGFloat = 350

        // Hovering directly onto the mirrored overflow icons does NOT dismiss them
        XCTAssertFalse(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 420, y: 890),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .leftMenuStrip,
            isCurrentlyRevealed: false,
            inlineIconsMinX: iconsMinX
        ))

        // Hovering over the app name / left reveal zone DOES reveal File..Help
        XCTAssertTrue(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 80, y: 890),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .leftMenuStrip,
            isCurrentlyRevealed: false,
            inlineIconsMinX: iconsMinX
        ))

        // Once revealed, moving right across File -> Help (including x=420) keeps menus revealed
        XCTAssertTrue(VeilGeometry.isMouseInTriggerZone(
            mouseLocation: CGPoint(x: 420, y: 890),
            screenFrame: screen,
            veilRect: veil,
            triggerZone: .leftMenuStrip,
            isCurrentlyRevealed: true,
            inlineIconsMinX: iconsMinX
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

    func testPauseOverridesVeil() {
        var sm = HoverVeilStateMachine()
        XCTAssertTrue(sm.shouldShowVeil)
        sm.setPaused(true)
        XCTAssertFalse(sm.shouldShowVeil)
        sm.setPaused(false)
        XCTAssertTrue(sm.shouldShowVeil)
    }

    func testMissionControlClassifierIgnoresStageManagerLayer19Windows() {
        let displays = [CGRect(x: 0, y: 0, width: 1440, height: 903)]

        // Stage Manager off-screen thumbnails at layer 19 must NOT trigger Mission Control hiding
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

        // Real Mission Control Spaces Bar (layer 14) and ExposeShieldWindow (layer 19) MUST trigger hiding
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

    func testVeilRectNeverOverlapsLeftmostVisibleStatusIcon() {
        let axItems = [
            CGRect(x: 10, y: 0, width: 34, height: 30),
            CGRect(x: 43, y: 0, width: 93, height: 30),
            CGRect(x: 135, y: 0, width: 203, height: 30)
        ]
        let staleChevron = CGRect(x: 410, y: 1, width: 18, height: 27)
        let rect = VeilGeometry.veilRect(
            screenFrame: screen,
            visibleFrame: visible,
            detectedItemFramesAX: axItems,
            scope: .appMenusOnly,
            overflowIndicatorFrameAX: staleChevron,
            coverOverflowIndicator: true,
            leftmostVisibleStatusItemMinX: 378
        )
        XCTAssertNotNil(rect)
        XCTAssertLessThanOrEqual(rect!.maxX, 376, "Veil must never cover a visible right-side status icon")
    }
}
