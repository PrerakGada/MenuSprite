MenuSprite 0.6.4 Preview 1 for Apple Silicon Macs running macOS 26+.

## What changed

- **A new MenuSprite window.** The five tabs are replaced by a sidebar: **Menu Bar** (`⌘1`), **Discover** (`⌘2`), **Power & Hardware** (`⌘3`, with Battery & Charge, Keep Awake and fan control), **Dynamic Island** (`⌘4`), **AI Accounts** (`⌘5`) and a dedicated **Settings** page (`⌘,`) that gathers General, Menu Bar & Strip, Permissions & Access, Updates, AI & Agent CLI, and Feedback & About in one place. The hub panel is now quick glances and actions, with a footer for Menu Bar, Power, Settings and Quit.
- **Menu Bar composer and profiles.** See your whole menu bar as one canvas (left strip, notch, right side and a tray of hidden sprites), drag sprites to reorder them or move them between sides, and watch a width meter so nothing gets pushed under the notch. Save arrangements as **profiles** and switch between them in one click from the hub; five starter profiles are included. Your existing setup becomes your first profile, and a backup of the old settings file is kept.
- **Sprite studio, reimagined.** A guided creator builds a new sprite in about 30 seconds from six visual blueprints. The studio now has **Design**, **Pro / Tree** and **Click Board** tabs, a zoomed and a true-size preview, and a value simulator to try your rules. New styling: pill and tinted backgrounds, rounded corners, vertical, horizontal, segmented and ring bars, rounded and monospaced fonts, and status dots. Sprites render as sharp vector images on Retina displays, and a sprite can switch layouts without losing its pieces.
- **Share sprites with `.menusprite` files.** Export a sprite, a pack or a whole profile from the app or with `menusprite export`, and import by double-clicking in Finder, AirDrop, drag and drop, the clipboard, a `menusprite://` link or an HTTPS link (`menusprite import` from the command line). Every import is checked first and shown to you in an import sheet that lists any shell commands it contains; nothing runs until you add it.
- **Discover.** A page of starter sprites, packs and profiles (system dashboard, AI usage board, developer pack, GitHub pull requests, git status and more) you can preview and add.
- **Settings left on by another app.** If you used another utility (Amphetamine, AlDente, batt, Macs Fan Control, TG Pro…) and removed it while one of its settings was still on, the Mac could stay stuck with no way back: system sleep switched off, charging switched off in the firmware, or fans held at a fixed speed. MenuSprite now spots these, explains each one at the top of the Power page (with a banner in the hub), and switches it back when you click. Turning sleep back on works even without power controls, through one macOS administrator prompt.
- **Fixes.** Opening Settings → AI & Agent CLI no longer quits MenuSprite. The gallery's sets show the right "n of m" counts again.

## Install or update

If you have 0.6.3, MenuSprite updates itself: it downloads this version in the background and installs it when you restart the app, or choose **Check for Updates…** in the MenuSprite menu.

[Download the signed, notarized DMG](https://github.com/PrerakGada/menusprite-releases/releases/download/v0.6.4-preview.1/MenuSprite-0.6.4-preview.1-arm64-installer3.dmg), open it, and drag **MenuSprite** onto **Applications**. Quit the old app before replacing it. Your saved settings remain in place.

Homebrew:

```sh
brew update
brew upgrade --cask prerakgada/tap/menusprite
```

For a first installation, use `brew install --cask prerakgada/tap/menusprite`.

The DMG and ZIP contain the same Developer ID signed and Apple-notarized 0.6.4 (25) app. The ZIP is used by Homebrew and in-app updates. Older releases remain available.

## Scope and privacy

Includes system monitoring, automatic in-app updates, the Menu Bar composer and profiles, the Sprite studio, creator and gallery, `.menusprite` sharing and the Discover page, Wi-Fi and Bluetooth sprites, agent authoring, configurable readouts, the hub panel, native CPU/RAM/Power panels, power controls (with the helper turned on), Permissions & Access, keep-awake, the Dynamic Island (off until you turn it on) and optional Claude, Codex and Antigravity usage and account tools. Update checks fetch only the public appcast feed from GitHub (`PrerakGada/menusprite-releases`) with system profiling disabled. Discover shows the starter catalog bundled in the app and checks `menusprite.prerakgada.in` for a newer list at most every six hours while the page is open; that request carries nothing about you or your Mac. Importing from a link downloads only the link you opened. AI readings contact the provider using its local CLI login or command. Shell-command values run only the commands you or your agent put into a sprite, as you, at the refresh interval set; an imported sprite's commands are shown before you add it and never run during import. A power setting another app left on is changed only when you click its button on the Power page; turning sleep back on without power controls goes through macOS's own administrator prompt. Agents reach MenuSprite through a socket only your user account can open. Claude Code session titles are read from Claude Code's local session files on this Mac. Island features ask for Calendar, Camera, Microphone or folder access only when you use them; the Wi-Fi name needs Location and Bluetooth readings need Bluetooth access, each asked for only from its board. A reset is spent only when you press **Use** twice on the AI Accounts board, through the same Anthropic or OpenAI endpoint Claude Code or Codex uses. Continuing stopped Claude Code sessions after a switch types a continue line into those iTerm2 tabs only while that setting is on, and macOS asks for Automation access the first time. With Screen Recording allowed, the left strip captures only the menu bar's rows of the wallpaper and macOS's shading behind the bar, without any app's windows or the menu titles, after an app switch, unlock or wallpaper change and every 30 seconds; the picture stays in memory and is never saved or sent. There is no MenuSprite account or telemetry. The only thing MenuSprite sends of its own is a message you write in Report a Problem… or Send Feedback…, when you press Send, to Prerak's feedback service at api.prerakgada.in. The server notes a rough location (country, region and city) from your connection and stores no IP address.

The experimental Work & Clients report stays excluded, as do capture, clipboard history and a community marketplace where anyone can publish. Per-app Power is CPU-energy-derived, and hardware sensors vary by Mac. Account-limit percentages are not project AI costs.

Distributed through the `prerakgada/tap` tap, not the official Homebrew Cask catalog. This remains a public preview.
