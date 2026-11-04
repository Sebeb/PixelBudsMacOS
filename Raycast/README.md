# Pixel Buds Bar extension

Eight no-view commands use the running app's Bluetooth session: Noise Cancellation,
Transparency, Off, Adaptive, Ring Both, Ring Left, Ring Right, and Stop Ringing.
Adaptive reports an error on models that do not support it. Ringing is never queued
while disconnected. A successful ring response confirms the transport write, since
GFPS does not acknowledge whether the buds actually sounded.

Settings > Application > Raycast extension unpacks the bundled production `.rayext`
archive into the app-owned Application Support/PixelBudsBar/Raycast directory and
opens Raycast's Import Extension command with that compiled directory. No Node or npm installation is needed to install or run it.
Enable Import Extension in Raycast Settings > Developer if it is disabled. The
public Raycast 2.10.1 importer supports compiled directories, while archive import
is restricted to internal builds. Install status means the import was handed to
Raycast, not that it finished. The verified deep link is
`raycast://extensions/raycast/developer/import-extension?context=...`, with JSON
`path` and `showOnboarding` context fields.

## Icons

Run `swift Raycast/scripts/render-icons.swift` from the repository root to
regenerate the 512px command tiles. The renderer
uses the app's noise SVGs, SF Symbols, and the original app icon artwork on a
shared graphite rounded square. Commit the PNG assets and rebuilt archive.

## Rebuild

From this directory, run `npm ci` and `npm run bundle -- --output
../Sources/PixelBudsBar/Resources/PixelBudsBar.rayext`. Commit the resulting archive
with source changes. `npx tsc -p tsconfig.json` checks TypeScript, and `npm test`
checks dispatch, device errors, and cold-launch behavior without Bluetooth.

The archive is produced by the supported Raycast CLI bundle command:
https://developers.raycast.com/information/developer-tools/cli

## Local bridge

The app binds an ephemeral TCP port on IPv4 loopback. It publishes the port, a
random per-launch bearer credential, and its bundle path in
`~/Library/Application Support/PixelBudsBar/raycast-bridge.json`. The directory is
mode 0700 and discovery file mode 0600. Requests never open a second Bluetooth
session. There is no remote listener and no credential logging.

The extension probes the endpoint, launches the registered app (or its last known
bundle path) if needed, and waits up to four seconds for the bridge. Each command
has an eight-second deadline, including connection warmup and the device write.
The app serializes external commands, checks expiry before dispatch, and cancels
the pending task on timeout. Device writes already sent cannot be undone; timeout
errors say the buds may have received the command. Disconnected ring and stop
commands fail immediately. ANC commands acquire/release the existing model's
connection consumer slot and may warm up until the deadline.

HTTP accepts only authenticated POST requests with known command names and a
finite, bounded deadline. The app forwards device errors to the caller; it never
infers success from the shared UI error banner. Discovery is removed on normal
shutdown. A stale file after a crash is harmless because the extension probes it
before use.
