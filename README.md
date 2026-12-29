# MenuVeil

Hide macOS left-side application menus (`File`, `Edit`, `View`, `Window`, `Help`) until you hover over the menu bar — while keeping your right-side status icons and clock visible all the time.

## Why

macOS's built-in menu bar auto-hide hides the entire top bar, including the clock and status icons. Menu bar managers like Ice, Thaw, and Hidden Bar only manage the right-side icons. **MenuVeil** focuses strictly on the left-side app menus.

## Features

- **Hover to reveal:** Move your cursor over the left menu strip and `File / Edit / View / Window / Help` fade right back in.
- **Dropdown-aware:** Clicking a menu keeps the strip revealed while you navigate the dropdown, then smoothly re-hides it when you finish.
- **Keep right-side icons visible:** Never touches your clock, Control Center, or status icons.
- **Cover scope options:** Hide just the app menus (`File`, `Edit`, `View`…) while keeping the active app name visible, or hide the app name too.
- **Zero SIP changes:** Uses a lightweight, click-through overlay matched to Light/Dark appearance with soft edge fades.
- **Optional exact menu bounds:** Works out of the box with zero permissions, or grant Accessibility to snap pixel-accurately to each app's actual menu width.
- **Launch at Login:** Native macOS `SMAppService` toggle from the menu bar icon.

## Requirements

- macOS 14.0 (Sonoma) or newer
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

- **No permissions required** to run with default hover reveal and fallback menu width.
- **Accessibility (optional):** Click **Enable Exact Menu Bounds (Accessibility)…** from the MenuVeil menu bar icon to dynamically measure each app's exact `File … Help` width so the veil never overlaps short or long menu bars.

## License

MIT — see [LICENSE](LICENSE).
