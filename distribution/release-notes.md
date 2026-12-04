MenuSprite 0.6.3 Preview 1 for Apple Silicon Macs running macOS 26+.

## What changed

- **Automatic in-app updates (Sparkle 2.10).** MenuSprite now checks for new preview builds automatically, downloads signed updates quietly in the background, and installs them cleanly on restart. An accent badge on the menu-bar icon, banners in the Hub and MenuSprite window, an **Updates** card in Hub → Tools, and **Check for Updates…** in the MenuSprite app menu let you review or apply updates any time. Updates are verified with EdDSA signatures before extraction and hand off the power helper cleanly before relaunching.
- **Pop-up & board dismissal and UI/UX polish.** Every board and pop-up (both right-side and left-strip items) now dismisses reliably on outside clicks, app switches, Escape, or `⌘W`, with visible close buttons (`×`) across boards and Dynamic Island panels. Fixed screenshot-mode false triggers, snapped no-helper charge limits cleanly to 80–100% (5% steps), handled fanless Macs cleanly, and polished Sprite Studio, Readings Library, Gallery, Permissions, Feedback, and Dynamic Island controls.
- **Keep Awake reliability, persistence, and closed-lid dimming.** Keep Awake now remembers active sessions and automation rules across app restarts and reboots, pauses across sleep instead of cancelling, allows closed-lid keep-awake on battery (with a 5% helper safety stop), can dim the built-in display to zero while closed-lid mode is active, and detects external `pmset disablesleep 1` locks with an explicit **Restore normal sleep** recovery action.
- **Antigravity usage tracking.** Added read-only 5-hour and weekly Antigravity usage readings (`ai.antigravity.*`), menu-bar templates, provider mark, and a dedicated section on the AI Accounts board alongside Claude and Codex. Also improved Claude plan detection and instant menu-bar sync after AI usage refreshes.
- **Left strip on every display.** Each display with a menu bar now shows its own left strip, measured against that display's front app, and clicking an item on a secondary display brings its board right there.

## Install or update

[Download the signed, notarized DMG](https://github.com/PrerakGada/menusprite-releases/releases/download/v0.6.3-preview.1/MenuSprite-0.6.3-preview.1-arm64-installer3.dmg), open it, and drag **MenuSprite** onto **Applications**. Quit the old app before replacing it. Your saved settings remain in place. Future updates can be installed directly inside MenuSprite.

Homebrew:

```sh
brew update
brew upgrade --cask prerakgada/tap/menusprite
```

For a first installation, use `brew install --cask prerakgada/tap/menusprite`.

The DMG and ZIP contain the same Developer ID signed and Apple-notarized 0.6.3 (24) app. The ZIP is used by Homebrew and in-app updates. Older releases remain available.

## Scope and privacy

Includes system monitoring, automatic in-app updates, the Sprite studio and gallery, Wi-Fi and Bluetooth sprites, agent authoring, configurable readouts, the hub panel, native CPU/RAM/Power panels, power controls (with the helper turned on), Permissions & Access, keep-awake, the Dynamic Island (off until you turn it on) and optional Claude, Codex and Antigravity usage and account tools. Update checks fetch only the public appcast feed from GitHub (`PrerakGada/menusprite-releases`) with system profiling disabled. AI readings contact the provider using its local CLI login or command. Shell-command values run only the commands you or your agent put into a sprite, as you, at the refresh interval set. Agents reach MenuSprite through a socket only your user account can open. Claude Code session titles are read from Claude Code's local session files on this Mac. Island features ask for Calendar, Camera, Microphone or folder access only when you use them; the Wi-Fi name needs Location and Bluetooth readings need Bluetooth access, each asked for only from its board. A reset is spent only when you press **Use** twice on the AI Accounts board, through the same Anthropic or OpenAI endpoint Claude Code or Codex uses. Continuing stopped Claude Code sessions after a switch types a continue line into those iTerm2 tabs only while that setting is on, and macOS asks for Automation access the first time. With Screen Recording allowed, the left strip captures only the menu bar's rows of the wallpaper and macOS's shading behind the bar, without any app's windows or the menu titles, after an app switch, unlock or wallpaper change and every 30 seconds; the picture stays in memory and is never saved or sent. There is no MenuSprite account or telemetry. The only thing MenuSprite sends of its own is a message you write in Report a Problem… or Send Feedback…, when you press Send, to Prerak's feedback service at api.prerakgada.in. The server notes a rough location (country, region and city) from your connection and stores no IP address.

The experimental Work & Clients report stays excluded, as do capture, clipboard history, marketplace and sharing. Per-app Power is CPU-energy-derived, and hardware sensors vary by Mac. Account-limit percentages are not project AI costs.

Distributed through the `prerakgada/tap` tap, not the official Homebrew Cask catalog. This remains a public preview.
