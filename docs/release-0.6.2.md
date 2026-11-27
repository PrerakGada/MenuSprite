# MenuSprite 0.6.2 Preview 1 — released 27 November 2026

**Published and verified** on GitHub, Homebrew and the website. App build 23; tag `v0.6.2-preview.1`;
Homebrew version `0.6.2,23`.

- Website: https://menusprite.prerakgada.in/#download
- Release: https://github.com/PrerakGada/menusprite-releases/releases/tag/v0.6.2-preview.1
- Update: `brew update` followed by `brew upgrade --cask prerakgada/tap/menusprite`

## Included

Prerak (27 Nov) sent a screenshot of the left strip as a darker grey box beside a lighter bar, and asked for the fix
to be released the same day.

- **The strip stays matched to the bar's shading.** macOS's `underbelly` shading behind the bar changes with the
  front app; 0.6.1 kept the shading of its first capture, and its exclude-filter capture could take in a screenshot
  tool's dim overlay. The capture now includes only windows below every app (`windowLayer < 0`: wallpaper and
  underbelly), runs again 0.6 s and 1.5 s after each app switch and every 30 s, and fades between captures.
  (`docs/left-strip.md` § Look.)
- The Screen Recording note on the Left strip page now says when the screen is read.

**Built from a clean worktree at `ac6b541`**, so the uncommitted work in the main checkout is **not** in it: the
keep-awake lid changes (`LidDimmer`, `AwakeSession`, `PowerController`) and another session's AI usage changes.
Still excluded: Work & Clients.

## Artifacts and signing

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `MenuSprite-0.6.2-preview.1-arm64.zip` | 12818200 | `0ea22516d82e2213796c2f862374dd0b46613ce11b40a54a3b980c968477e145` |
| `MenuSprite-0.6.2-preview.1-arm64-installer3.dmg` | 14663906 | `2527453b05b616c39cb10b4136caf27ae6efccf2731269ed9c016a63c3d597bc` |

Developer ID Application (`RC63N3VU27`), hardened runtime. Apple accepted app submission
`dd876326-2287-4c2e-a1f0-803eaee16766` and DMG submission `a2a40891-06dd-469a-9558-426115d71f96`, both through the API
key (`JY2YZ735JH`); both stapled and accepted by Gatekeeper; `verify-power-helper.sh` passed.

## Verification

- 1,183 unit tests on the release tree passed; source audit (`--history`) passed.
- `--release-validate` on the exact notarized ZIP: **29/29**.
- Upgrade check: `--sprite-studio-render --from` 0.6.1's validation config: same layout as 0.6.1's own check; only
  live values differ.
- Strip on Prerak's Mac (development build of the same strip code): six samples over about a minute across a
  MenuSprite → iTerm2 switch, strip pixels equal to a fresh capture of the bar each time.
- Homebrew: `brew info` shows `0.6.2,23`; `brew fetch` ZIP byte-identical to the validated one; Gatekeeper accepts
  the extracted app; `brew livecheck` `0.6.2,23 ==> 0.6.2,23`. No real `brew install` (it would quit Prerak's build).
- Public DMG URL answers 200 with the local byte count; the live site shows 0.6.2 and its DMG link.

**Not verified:** the public build's strip itself on screen (only the development build was watched); a Mac without
Screen Recording (file source, glass fallback) has only been rendered off-screen.

## Publication records

- Download repository metadata commit `b6e5be8`; Homebrew tap commit `58848ba`.
- Release published 2026-11-27T13:17:12Z.

Private evidence: `native/.build/distribution/v0.6.2-preview.1/` in the release worktree (`validation-public/`, `upgrade-from-061/`).
