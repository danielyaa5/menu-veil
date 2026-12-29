<p align="center">
  <img src="Assets/AppIcon.png" alt="MenuVeil app icon" width="128" height="128" />
</p>

<h1 align="center">MenuVeil</h1>

<p align="center">
  Hide macOS left-side application menus (<code>File</code>, <code>Edit</code>, <code>View</code>, <code>Window</code>, <code>Help</code>) until you hover — and let your real right-side menu bar status icons expand natively into that space.
</p>

## Why

macOS's built-in menu bar auto-hide hides the entire top bar, including the clock and status icons. In menu-heavy apps like Chrome or Xcode, the left-side `File … Help` strip pushes your right-side status icons behind macOS's `«` overflow chevron. **MenuVeil** automatically keeps macOS 27's native overflow strip expanded so your **real** status icons fill that space (with native spacing, native dropdown anchoring directly beneath each icon, and native `⌘`-drag reordering — without stealing keyboard focus), veils any remaining exposed app menus to their left, and collapses everything cleanly on hover when you want `File … Help`.

## Features

- **100% native overflow icon expansion (macOS 27+):** Drives macOS's own `menu-bar-overflow-indicator` (`«` / `»`) so your real `NSStatusItem`s slide into the reclaimed space with native spacing, native dropdown positioning under every icon, live updates, and native `⌘`-drag reordering — zero focus stealing and zero fake mirrored buttons.
- **Hover to reveal app menus:** Move your cursor over the app name or left veiled strip to collapse the overflow strip and reveal `File / Edit / View / Window / Help`. Hovering or clicking your real status icons on the right never dismisses them.
- **Dropdown, `⌘`-drag, & Mission Control aware:** Freezes overflow state while holding `⌘` so `⌘`-dragging icons works seamlessly, keeps menus open during dropdown tracking (`HIToolbox` notifications + popup window layers), and hides cleanly during Mission Control / Exposé (while ignoring Stage Manager's off-screen thumbnails).
- **Seamless menu bar blending:** Automatically matches macOS Light/Dark Reduce Transparency tones and desktop wallpapers with zero permissions, or upgrades to exact live pixel sampling over dynamic/photo wallpapers when Screen Recording is granted.
- **Zero SIP changes:** Lightweight native Swift/AppKit app (`LSUIElement`) with native `SMAppService` Launch at Login.

## Requirements

- macOS 14.0 (Sonoma) or newer (native `«` overflow expansion requires macOS 27+)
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

- **Accessibility (recommended):** Lets MenuVeil measure each frontmost app's exact `File … Help` menu width and automatically expand/collapse macOS 27's native `«` overflow chevron on hover. MenuVeil detects the grant within 0.5s with no restart required.
- **Screen Recording (optional):** Enables exact live pixel sampling of the top 2px of the menu bar for seamless blending over dynamic/photo wallpapers.

## License

MIT — see [LICENSE](LICENSE).
