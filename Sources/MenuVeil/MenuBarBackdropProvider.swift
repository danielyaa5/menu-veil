import AppKit
import CoreGraphics
import CoreImage
import ScreenCaptureKit

/// Produces a visual backdrop (either an exact 1px-tall live menu bar slice when Screen Recording is granted,
/// or a zero-permission wallpaper/system-matched fill) so the veil blends seamlessly into the macOS menu bar.
final class MenuBarBackdropProvider {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    enum Backdrop {
        case solidColor(CGColor)
        case stretchedImage(CGImage)
    }

    static var isScreenCaptureGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenCaptureAccess() {
        _ = CGRequestScreenCaptureAccess()
    }

    /// Computes a synchronous zero-permission backdrop for the given screen and veil frame.
    func immediateBackdrop(for screen: NSScreen, veilRect: CGRect, appearance: NSAppearance) -> Backdrop {
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // When Reduce Transparency is enabled, macOS paints an opaque flat menu bar matching these exact system tones.
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let color: NSColor = isDark
                ? NSColor(srgbRed: 40.0 / 255.0, green: 40.0 / 255.0, blue: 40.0 / 255.0, alpha: 1.0)
                : NSColor(srgbRed: 218.0 / 255.0, green: 218.0 / 255.0, blue: 218.0 / 255.0, alpha: 1.0)
            return .solidColor(color.cgColor)
        }

        // Translucent menu bar without Screen Recording permission: sample the top strip of the desktop wallpaper
        // (zero permissions required) and composite macOS's light/dark frosted glass tint over it.
        if let wallpaperBackdrop = synthesizeWallpaperBackdrop(for: screen, veilRect: veilRect, isDark: isDark) {
            return .stretchedImage(wallpaperBackdrop)
        }

        let fallback: NSColor = isDark
            ? NSColor(srgbRed: 34.0 / 255.0, green: 34.0 / 255.0, blue: 36.0 / 255.0, alpha: 1.0)
            : NSColor(srgbRed: 224.0 / 255.0, green: 224.0 / 255.0, blue: 226.0 / 255.0, alpha: 1.0)
        return .solidColor(fallback.cgColor)
    }

    /// If Screen Recording permission is already granted, samples a 2px-tall strip at the very top of the menu bar
    /// (above all menu text glyphs) for a 0-RGB-error match on any wallpaper or Liquid Glass style.
    func sampleLiveMenuBarStripIfPermitted(
        for screen: NSScreen,
        displayID: CGDirectDisplayID,
        veilRect: CGRect,
        completion: @escaping (CGImage?) -> Void
    ) {
        guard Self.isScreenCaptureGranted else {
            completion(nil)
            return
        }

        let scale = screen.backingScaleFactor
        let relativeMinX = max(0, veilRect.minX - screen.frame.minX)
        let widthPt = max(1, min(veilRect.width, screen.frame.width - relativeMinX))
        // Sample y = 1..3pt at the very top of the menu bar (pure backdrop, completely above menu item text).
        let sourceRect = CGRect(x: relativeMinX, y: 1, width: widthPt, height: 2)

        Task {
            do {
                let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
                    await MainActor.run { completion(nil) }
                    return
                }
                let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.sourceRect = sourceRect
                config.width = max(1, Int(round(widthPt * scale)))
                config.height = max(1, Int(round(2 * scale)))
                config.showsCursor = false

                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                await MainActor.run { completion(image) }
            } catch {
                await MainActor.run { completion(nil) }
            }
        }
    }

    private func synthesizeWallpaperBackdrop(for screen: NSScreen, veilRect: CGRect, isDark: Bool) -> CGImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let fullImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let imgW = CGFloat(fullImage.width)
        let imgH = CGFloat(fullImage.height)
        guard imgW > 0, imgH > 0, screen.frame.width > 0, screen.frame.height > 0 else { return nil }

        // Map screen rect into aspect-fill wallpaper pixel coordinates.
        let screenAspect = screen.frame.width / screen.frame.height
        let imgAspect = imgW / imgH
        let visibleImgRect: CGRect
        if imgAspect > screenAspect {
            let scaledW = imgH * screenAspect
            visibleImgRect = CGRect(x: (imgW - scaledW) / 2, y: 0, width: scaledW, height: imgH)
        } else {
            let scaledH = imgW / screenAspect
            visibleImgRect = CGRect(x: 0, y: (imgH - scaledH) / 2, width: imgW, height: scaledH)
        }

        let fracMinX = max(0, min(1, (veilRect.minX - screen.frame.minX) / screen.frame.width))
        let fracW = max(0.01, min(1 - fracMinX, veilRect.width / screen.frame.width))
        let fracH = max(0.01, min(0.1, veilRect.height / screen.frame.height))

        // CGImage origin is top-left when cropped via cropping(to:).
        let cropRect = CGRect(
            x: visibleImgRect.minX + fracMinX * visibleImgRect.width,
            y: visibleImgRect.minY,
            width: max(2, fracW * visibleImgRect.width),
            height: max(2, fracH * visibleImgRect.height)
        ).integral

        guard let cropped = fullImage.cropping(to: cropRect) else { return nil }

        let ciInput = CIImage(cgImage: cropped)
        let blurred = ciInput
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 18)
            .cropped(to: ciInput.extent)

        let tintColor = isDark
            ? CIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 0.56)
            : CIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 0.56)
        let tint = CIImage(color: tintColor).cropped(to: ciInput.extent)
        let composited = tint.composited(over: blurred)

        return ciContext.createCGImage(composited, from: ciInput.extent)
    }
}
