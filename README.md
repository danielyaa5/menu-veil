<p align="center">
  <img src="Assets/AppIcon.png" alt="MenuVeil app icon" width="128" height="128" />
</p>

<h1 align="center">MenuVeil</h1>

<p align="center">
  Hide macOS left-side application menus (<code>File</code>, <code>Edit</code>, <code>View</code>, <code>Window</code>, <code>Help</code>) until you hover — and reclaim that space for your overflowed right-side menu bar status icons.
</p>

## Why

macOS's built-in menu bar auto-hide hides the entire top bar, including the clock and status icons. In menu-heavy apps like Chrome or Xcode, the left-side `File … Help` strip pushes your right-side status icons behind macOS's `«` overflow chevron. **MenuVeil** hides the left-side app menus until you hover over the app name / left edge, and mirrors your overflowed status icons right into that reclaimed menu bar space — clickable, without stealing focus from your active window.

## Features

- **Reclaim space for overflow status icons:** Discovers status icons pushed behind macOS's `«` overflow chevron (or parked off-bar) and renders clickable mirrored copies right-aligned inside the veiled menu bar strip, seamlessly extending your status bar without stealing keyboard focus.
- **Hover to reveal app menus:** Move your cursor over the app name or left edge of the veil to smoothly reveal `File / Edit / View / Window / Help`. Once revealed, move freely across the full menu strip; leave the bar and it re-veils automatically.
- **Dropdown & Mission Control aware:** Tracks native menu popups (`HIToolbox` menu notifications + popup window layers) so open menus stay revealed, and hides automatically during Mission Control / Exposé.
- **Seamless menu bar blending:** Automatically matches macOS Light/Dark Reduce Transparency tones and desktop wallpapers with zero permissions, or upgrades to exact live Retina icon and menu-bar strip capture when Screen Recording is granted.
- **Zero SIP changes:** Lightweight native Swift/AppKit app (`LSUIElement`) with native `SMAppService` Launch at Login.

## Requirements

- macOS 14.0 (Sonoma) or newer (with full `MenuBarAgent` overflow support on macOS 27+)
- Swift 5.9+ (for building from source)

## Build & Install

```bash
git clone https://github.com/danielyaa5/menu-veil.git
cd menu-veil
./scripts/build-app.sh
cp -R dist/MenuVeil.app /Applications/
open /Applications/MenuVeil.app
```

To build a release zip:

```bash
CREATE_ZIP=1 ./scripts/build-app.sh
```

To sign with your own Apple Developer identity:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
```

## Run Tests

```bash
swift test
```

## Permissions

- **Accessibility (recommended):** Lets MenuVeil measure each frontmost app's exact `File … Help` menu width, discover status icons hidden behind macOS's `«` overflow chevron, and forward clicks via `AXPress`. MenuVeil detects the grant within 0.5s with no restart required.
- **Screen Recording (optional):** Enables live Retina glyph capture of your status icons (so mirrored overflow icons show their exact native menu bar glyphs rather than app icons) and exact pixel-matched backdrop sampling over dynamic/photo wallpapers.

## License

MIT — see [LICENSE](LICENSE).
