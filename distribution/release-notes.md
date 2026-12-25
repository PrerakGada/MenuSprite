MenuSprite 0.6.5 Preview 1 for Apple Silicon Macs running macOS 26+.

## What changed

- **Switching Claude accounts no longer signs you out.** MenuSprite now keeps the signed-in account's saved login up to date while it runs, including after Claude Code renews it or you use `/login` there. Before, that saved copy could go out of date, and switching back to it ended in "Login expired · Please run /login".
- **Expired logins are caught before a switch.** If a saved Claude login no longer works, nothing changes and the AI Accounts board tells you to sign in to that account again. Auto-switch passes over expired accounts and tries the next one.

A saved login that had already expired before this update needs one more sign-in: AI Accounts → gear → **Add account…**. Claude logins also end on Anthropic's own schedule (about 30 days), after which you sign in again.

## Install or update

If you have 0.6.3 or later, MenuSprite updates itself: it downloads this version in the background and installs it when you restart the app, or choose **Check for Updates…** in the MenuSprite menu.

[Download the signed, notarized DMG](https://github.com/PrerakGada/menusprite-releases/releases/download/v0.6.5-preview.1/MenuSprite-0.6.5-preview.1-arm64-installer3.dmg), open it, and drag **MenuSprite** onto **Applications**. Quit the old app before replacing it. Your saved settings remain in place.

Homebrew:

```sh
brew update
brew upgrade --cask prerakgada/tap/menusprite
```

For a first installation, use `brew install --cask prerakgada/tap/menusprite`.

The DMG and ZIP contain the same Developer ID signed and Apple-notarized 0.6.5 (26) app. The ZIP is used by Homebrew and in-app updates. Older releases remain available.

## Scope and privacy

Includes system monitoring, automatic in-app updates, the Menu Bar composer and profiles, the Sprite studio, creator and gallery, `.menusprite` sharing and the Discover page, Wi-Fi and Bluetooth sprites, agent authoring, configurable readouts, the hub panel, native CPU/RAM/Power panels, power controls (with the helper turned on), Permissions & Access, keep-awake, the Dynamic Island (off until you turn it on) and optional Claude, Codex and Antigravity usage and account tools. Update checks fetch only the public appcast feed from GitHub (`PrerakGada/menusprite-releases`) with system profiling disabled. Discover shows the starter catalog bundled in the app and checks `menusprite.prerakgada.in` for a newer list at most every six hours while the page is open; that request carries nothing about you or your Mac. Importing from a link downloads only the link you opened. AI readings contact the provider using its local CLI login or command. While you have saved Claude accounts, MenuSprite also checks once a minute whether the Claude login on this Mac changed, and when it did asks Anthropic whose it is before updating the saved copy in your keychain. Shell-command values run only the commands you or your agent put into a sprite, as you, at the refresh interval set; an imported sprite's commands are shown before you add it and never run during import. A power setting another app left on is changed only when you click its button on the Power page; turning sleep back on without power controls goes through macOS's own administrator prompt. Agents reach MenuSprite through a socket only your user account can open. Claude Code session titles are read from Claude Code's local session files on this Mac. Island features ask for Calendar, Camera, Microphone or folder access only when you use them; the Wi-Fi name needs Location and Bluetooth readings need Bluetooth access, each asked for only from its board. A reset is spent only when you press **Use** twice on the AI Accounts board, through the same Anthropic or OpenAI endpoint Claude Code or Codex uses. Continuing stopped Claude Code sessions after a switch types a continue line into those iTerm2 tabs only while that setting is on, and macOS asks for Automation access the first time. With Screen Recording allowed, the left strip captures only the menu bar's rows of the wallpaper and macOS's shading behind the bar, without any app's windows or the menu titles, after an app switch, unlock or wallpaper change and every 30 seconds; the picture stays in memory and is never saved or sent. There is no MenuSprite account or telemetry. The only thing MenuSprite sends of its own is a message you write in Report a Problem… or Send Feedback…, when you press Send, to Prerak's feedback service at api.prerakgada.in. The server notes a rough location (country, region and city) from your connection and stores no IP address.

The experimental Work & Clients report stays excluded, as do capture, clipboard history and a community marketplace where anyone can publish. Per-app Power is CPU-energy-derived, and hardware sensors vary by Mac. Account-limit percentages are not project AI costs.

Distributed through the `prerakgada/tap` tap, not the official Homebrew Cask catalog. This remains a public preview.
