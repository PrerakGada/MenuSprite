MenuSprite 0.6.1 Preview 1 for Apple Silicon Macs running macOS 26+.

## What changed

- **The left strip blends into your wallpaper.** Sprites you put on the left side of the menu bar no longer sit on a black pill. The strip shows the wallpaper behind the menu bar, so it looks like part of the bar on light and dark wallpapers alike, and it follows the wallpaper when it changes. **Glass** (a dark frosted pill) and the old **Black pill** are still there if you prefer them. Full-screen apps keep the black strip, because macOS draws the menu bar black there.
- **Match any wallpaper with Screen Recording.** With Screen Recording allowed, the strip copies exactly what is behind the menu bar, including Aerials and wallpapers that change at every unlock. Without it, MenuSprite uses the wallpaper's picture file and shows glass where it cannot (Aerials, or a picture that has been deleted). MenuSprite asks for Screen Recording only when you press **Allow Screen Recording…**.
- **A Left strip page.** The Sprites window has a new **Left strip** page next to Gallery and Readings: turn the strip on or off (off moves its sprites back to the right and remembers them), choose what lies under the sprites, choose what pointing at the strip does, and put each sprite on the left or the right. The hub's Sprites card has the same controls in short.

## Install or update

[Download the signed, notarized DMG](https://github.com/PrerakGada/menusprite-releases/releases/download/v0.6.1-preview.1/MenuSprite-0.6.1-preview.1-arm64-installer3.dmg), open it, and drag **MenuSprite** onto **Applications**. Quit the old app before replacing it. Your saved settings remain in place.

Homebrew:

```sh
brew update
brew upgrade --cask prerakgada/tap/menusprite
```

For a first installation, use `brew install --cask prerakgada/tap/menusprite`.

The DMG and ZIP contain the same Developer ID signed and Apple-notarized 0.6.1 (22) app. The ZIP is used by Homebrew. Older releases remain available.

## Scope and privacy

Includes system monitoring, the Sprite studio and gallery, Wi-Fi and Bluetooth sprites, agent authoring, configurable readouts, the hub panel, native CPU/RAM/Power panels, power controls (with the helper turned on), Permissions & Access, keep-awake, the Dynamic Island (off until you turn it on) and optional Claude/Codex usage and account tools. AI readings contact the provider using its CLI login. Shell-command values run only the commands you or your agent put into a sprite, as you, at the refresh interval set. Agents reach MenuSprite through a socket only your user account can open. Claude Code session titles are read from Claude Code's local session files on this Mac. Island features ask for Calendar, Camera, Microphone or folder access only when you use them; the Wi-Fi name needs Location and Bluetooth readings need Bluetooth access, each asked for only from its board. A reset is spent only when you press **Use** twice on the AI Accounts board, through the same Anthropic or OpenAI endpoint Claude Code or Codex uses. Continuing stopped Claude Code sessions after a switch types a continue line into those iTerm2 tabs only while that setting is on, and macOS asks for Automation access the first time. With Screen Recording allowed, the left strip captures only the menu bar's rows of the screen, without the menu titles, when the wallpaper may have changed (and every two minutes); the picture stays in memory and is never saved or sent. There is no MenuSprite account or telemetry. The only thing MenuSprite sends of its own is a message you write in Report a Problem… or Send Feedback…, when you press Send, to Prerak's feedback service at api.prerakgada.in. The server notes a rough location (country, region and city) from your connection and stores no IP address.

The experimental Work & Clients report stays excluded, as do capture, clipboard history, marketplace and sharing. Per-app Power is CPU-energy-derived, and hardware sensors vary by Mac. Account-limit percentages are not project AI costs.

Distributed through the `prerakgada/tap` tap, not the official Homebrew Cask catalog. This remains a public preview.
