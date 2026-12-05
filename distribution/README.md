# MenuSprite

A native macOS menu-bar monitor with customizable readouts and app/process detail
panels. This repository distributes public preview binaries. The complete
[application source](https://github.com/PrerakGada/MenuSprite) is available under
the [MIT license](https://github.com/PrerakGada/MenuSprite/blob/main/LICENSE).

## Install

Requires **Apple Silicon and macOS 26 or newer**.

```sh
brew install --cask prerakgada/tap/menusprite
open -a MenuSprite
```

Or [download the signed, notarized DMG](https://github.com/PrerakGada/menusprite-releases/releases/download/v0.6.4-preview.1/MenuSprite-0.6.4-preview.1-arm64-installer3.dmg):

1. Open the downloaded disk image.
2. Drag **MenuSprite** onto the **Applications** shortcut in the installer window.
3. Open MenuSprite from Applications, then eject the installer disk.

When updating manually, quit MenuSprite first and choose **Replace** when Finder
asks. Your saved settings remain in place. Keep only one installed copy.
MenuSprite 0.6.3+ also checks for and downloads signed in-app updates
automatically (manageable in Settings → Updates or **Check for Updates…**),
or you can update anytime with `brew upgrade --cask prerakgada/tap/menusprite`.

The ZIP remains available for Homebrew, in-app updates, and existing download links.
Both formats contain the same 0.6.4 (25) app.

## Public preview

- CPU, memory, network, disk, GPU, battery and available read-only hardware sensors.
- Automatic in-app updates (Sparkle 2.10) with EdDSA signature verification, background downloads, and Hub/window update status.
- Configurable menu-bar items (Sprite studio & gallery, a guided sprite creator), plus a multi-display left strip that blends into the menu bar wallpaper.
- A Menu Bar composer with saved profiles you can switch in one click.
- Sharing sprites, packs and profiles as `.menusprite` files (Finder, AirDrop, drag and drop, clipboard, links), checked before import and never run on import, and a Discover page of starter sprites.
- Claude, Codex, and Antigravity limit readings, day/hour pace colors, a percent-symbol-only color option, and an AI Accounts board for Claude/Codex CLI logins.
- CPU/RAM/Power panels with ranked accessible apps/processes and helper grouping.
- A Permissions & Access page for MenuSprite's own access, with explicit requests and system-setting links.
- Keep-awake timers, restart/reboot persistence, automatic rules for power, displays and selected running apps, closed-lid display dimming, and external `pmset disablesleep` recovery.
- Wi-Fi and Bluetooth sprites and boards. The Wi-Fi network name needs Location access, asked for only from the Wi-Fi board; Bluetooth readings start only after you allow Bluetooth from its board.
- **Report a Problem…** and **Send Feedback…** in Settings → Feedback & About.

Per-app Power is **CPU-energy-derived**, not total electrical draw. GPU, display
and other components are not assigned to individual apps. Sensors vary by Mac;
unavailable values remain unavailable. CPU-temperature mapping is currently
specific to the tested M5 family. Process lists update only while their panels
are open, and do not include every protected system process.

Charge limit, discharge, Low Power Mode, the MagSafe light, fan control and
closed-lid keep-awake are included. They need MenuSprite's power helper, which
ships inside the app, stays off until you choose **Turn on power controls**, and
runs only after you allow MenuSprite in System Settings → General → Login Items &
Extensions (macOS asks for an administrator password there). The helper writes
only the controls this Mac reports as writable. The experimental Work & Clients
report stays excluded, as do capture, clipboard history and a community marketplace.
It is an early public build, not a claim of complete replacement for other utilities.

## Privacy and settings

System monitoring stays on the Mac; no MenuSprite account or telemetry is required.
Automatic update checks fetch only the public appcast feed from GitHub with
system profiling disabled. MenuSprite sends something of its own only when you press
**Send** in **Report a Problem…** or **Send Feedback…**: your message, the optional
name and email you add, and the app version, build, macOS version and Mac model
(the form lists exactly these), to the developer's feedback service at api.prerakgada.in.
The server notes a rough location (country, region and city) from your connection and
stores no IP address. Optional AI usage readings use your existing Claude Code/Codex
login or Antigravity CLI to fetch current limits, and may refresh an expiring login.
The AI Accounts board shares saved logins with Claude Switcher. Switching a login
changes the account used by the corresponding CLI; existing Codex sessions may retain
their previous account. These features do not upload your project files or mail.
Opening Permissions & Access does not request permissions or capture private content.
Settings are stored under `~/Library/Application Support/MenuSprite` and the app's
`in.prerakgada.MenuSprite` preferences. Readouts can be hidden or disabled separately.

## Feedback

In the app, open the MenuSprite hub, choose **Tools**, then **Report a Problem…**
or **Send Feedback…**. It goes straight to the developer with MenuSprite's version and build,
your macOS version and Mac model, and only when you press **Send**. Name and email
are optional; add your email if you would like a reply.

You can also report reproducible issues in this repository. Include the MenuSprite
version, macOS version and Mac model. Do not attach passwords, private process data
or personal diagnostic files without reviewing them first.
