MenuSprite 0.6.0 Preview 1 for Apple Silicon Macs running macOS 26+.

## What changed

- **A calmer AI Accounts board.** Each account shows just its limit bars (Weekly, Fable, Session…), with the official Claude and Codex marks so you can tell them apart at a glance. Estimated spend and the extra figures are gone from the board, and the settings (reload interval, auto-switch, adding and removing accounts) sit behind the gear.
- **Use a reset from the board.** Claude's banked resets and Codex's rate-limit resets are listed under each account with how many are left and when they expire. **Use** spends one, after a second click to confirm. If Claude only allows a reset once you reach a limit, the board says so.
- **Auto-switch before the wall.** With auto-switch on, MenuSprite moves to another saved account at 99% instead of waiting for a session to be refused, checks more often as usage nears the limit, and can type a continue line into Claude Code sessions in iTerm2 that stopped at the limit.
- **A Battery & Power board that stays still.** Every section keeps its place while values change. Battery Level and a new **Power Used** chart share one period control (24 hours to 30 days), the apps card shows the top apps with **View all**, and all power controls live in its **Controls** page.
- **A charge limit that holds.** Above your limit MenuSprite now holds the charge instead of draining it; **Discharge** is the one way to drain down to the limit. When macOS calibrates the battery and charges to 100% on its own, the board says so rather than fighting it, and the MagSafe light blinks only when the battery is really draining.
- **Left-side sprites in full-screen apps**, now that macOS keeps the menu bar there.
- **Smaller things:** hub tabs are labelled in words; boards stay open while you take a screenshot of them; AI menu-bar items update as soon as the board has new figures; with the Dynamic Island on, volume keys play macOS's feedback sound again, and Option+Shift with a volume key moves exactly 1%.

## Install or update

[Download the signed, notarized DMG](https://github.com/PrerakGada/menusprite-releases/releases/download/v0.6.0-preview.1/MenuSprite-0.6.0-preview.1-arm64-installer3.dmg), open it, and drag **MenuSprite** onto **Applications**. Quit the old app before replacing it. Your saved settings remain in place.

Homebrew:

```sh
brew update
brew upgrade --cask prerakgada/tap/menusprite
```

For a first installation, use `brew install --cask prerakgada/tap/menusprite`.

The DMG and ZIP contain the same Developer ID signed and Apple-notarized 0.6.0 (21) app. The ZIP is used by Homebrew. Older releases remain available.

## Scope and privacy

Includes system monitoring, the Sprite studio and gallery, Wi-Fi and Bluetooth sprites, agent authoring, configurable readouts, the hub panel, native CPU/RAM/Power panels, power controls (with the helper turned on), Permissions & Access, keep-awake, the Dynamic Island (off until you turn it on) and optional Claude/Codex usage and account tools. AI readings contact the provider using its CLI login. Shell-command values run only the commands you or your agent put into a sprite, as you, at the refresh interval set. Agents reach MenuSprite through a socket only your user account can open. Claude Code session titles are read from Claude Code's local session files on this Mac. Island features ask for Calendar, Camera, Microphone or folder access only when you use them; the Wi-Fi name needs Location and Bluetooth readings need Bluetooth access, each asked for only from its board. A reset is spent only when you press **Use** twice on the AI Accounts board, through the same Anthropic or OpenAI endpoint Claude Code or Codex uses. Continuing stopped Claude Code sessions after a switch types a continue line into those iTerm2 tabs only while that setting is on, and macOS asks for Automation access the first time. There is no MenuSprite account or telemetry. The only thing MenuSprite sends of its own is a message you write in Report a Problem… or Send Feedback…, when you press Send, to Prerak's feedback service at api.prerakgada.in. The server notes a rough location (country, region and city) from your connection and stores no IP address.

The experimental Work & Clients report stays excluded, as do capture, clipboard history, marketplace and sharing. Per-app Power is CPU-energy-derived, and hardware sensors vary by Mac. Account-limit percentages are not project AI costs.

Distributed through the `prerakgada/tap` tap, not the official Homebrew Cask catalog. This remains a public preview.
