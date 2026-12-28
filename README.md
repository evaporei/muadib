<div align="center">
  <img src="assets/logos/muadib-rainbow.png" alt="Muad'Dib logo" width="128" height="128" />
  <h1>Muad'Dib</h1>
  <p>Automatic macOS <strong>Natural Scrolling</strong> switcher for external mice &mdash; zero Accessibility or Input Monitoring permissions required.</p>
</div>

- When an external **USB or Bluetooth mouse** connects, Muad'Dib immediately turns **Natural Scrolling OFF** (standard mouse wheel direction).
- When all external mice disconnect, Muad'Dib immediately turns **Natural Scrolling ON** again for your built-in trackpad.

## Why Muad'Dib?

Per-device scroll-reversal apps rely on macOS event taps (`Accessibility` / `Input Monitoring`), which on macOS 27.3 require granting broad all-application access and can introduce system-wide lag.

Muad'Dib takes a native, event-driven approach with near-zero CPU usage and zero scroll-event overhead:
1. Watches `IOHIDDevice` attach/detach events via IOKit (`IOServiceAddMatchingNotification`) and system wake (`NSWorkspace.didWakeNotification`) — no permissions needed, no polling.
2. Toggles macOS's native scroll direction live via `CFPreferences` (`com.apple.swipescrolldirection`), `CGSSetSwipeScrollDirection`, and `SwipeScrollDirectionDidChangeNotification`.
3. Automatically ignores the built-in trackpad (`Built-In = Yes`), virtual HID devices (such as Karabiner-Elements virtual pointing devices), and external trackpads (such as Apple Magic Trackpad).

## Build & Install

```bash
swift build -c release
.build/release/muadib install
```

This copies the release binary to `~/.local/bin/muadib`, installs `~/Library/LaunchAgents/com.muadib.agent.plist`, and starts the background agent immediately (and automatically on login).

Logs are written to `~/Library/Logs/muadib.log`.

## CLI Usage

```bash
# Check current Natural Scrolling state, connected external mice, and LaunchAgent status
muadib status

# Inspect detected HID pointing devices and how Muad'Dib classifies them
muadib devices
muadib devices --all

# Manually toggle Natural Scrolling
muadib set standard
muadib set natural

# Run in the foreground with verbose logging
muadib run --verbose

# Install with USB-only filtering
muadib install --usb-only

# Stop and remove the LaunchAgent
muadib uninstall
muadib uninstall --remove-binary
```

## Configuration

Optional configuration is stored at `~/.config/muadib/config.json`. Run `muadib config init` to generate it:

```json
{
  "debounceMilliseconds": 150,
  "ignoredDevices": [],
  "includeExternalTrackpads": false,
  "transport": "all"
}
```

- `transport`: `"all"` (USB + Bluetooth), `"usb"`, or `"bluetooth"`.
- `includeExternalTrackpads`: set to `true` if you also want external trackpads to disable Natural Scrolling.
- `ignoredDevices`: array of `"0xVID:0xPID"` pairs or case-insensitive product/manufacturer name substrings (handy if a programmable keyboard exposes a mouse HID interface).
- After editing `config.json`, send `SIGHUP` to the running agent (`pkill -HUP muadib`) or re-run `muadib install` to reload immediately.

## Security & Privacy

- **Zero special permissions:** Muad'Dib does not request Accessibility, Input Monitoring, or Full Disk Access, and never intercepts keystrokes, clicks, or scroll events. It only reads `IOHIDDevice` metadata (device name, transport, usage page/usage, and `Built-In` flag) via IOKit.
- **Offline & zero dependencies:** Built exclusively against Apple system frameworks (`Foundation`, `IOKit`, `CoreGraphics`, `AppKit`) with no third-party packages, no network calls, and no telemetry.
- **Private macOS API usage:** To apply scroll-direction changes immediately without logging out, Muad'Dib loads `CGSMainConnectionID` and `CGSSetSwipeScrollDirection` (with `SkyLight` fallback) via `dlopen` from SIP-protected `/System/Library/` paths, alongside writing `com.apple.swipescrolldirection` via `CFPreferences`. Because these symbols are private Apple APIs, future macOS updates could change them.
- **Files touched by `muadib install`:**
  - `~/.local/bin/muadib` (binary)
  - `~/Library/LaunchAgents/com.muadib.agent.plist` (user LaunchAgent)
  - `~/Library/Logs/muadib.log` (connect/disconnect event log)
  - `~/.config/muadib/config.json` (optional user configuration)

  Run `muadib uninstall --remove-binary` to stop and remove the agent cleanly.

## Development & Tests

```bash
swift test
```
