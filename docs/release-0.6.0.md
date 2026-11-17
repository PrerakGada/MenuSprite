# MenuSprite 0.6.0 Preview 1 — released 17 November 2026

**Published and verified** on GitHub and Homebrew; the website update follows in the same commit.
App build 21; tag `v0.6.0-preview.1`; Homebrew version `0.6.0,21`.

- Website: https://menusprite.prerakgada.in/#download
- Release: https://github.com/PrerakGada/menusprite-releases/releases/tag/v0.6.0-preview.1
- Update: `brew update` followed by `brew upgrade --cask prerakgada/tap/menusprite`

## Included

Everything on `main` since 0.5.9, by Prerak's choice (17 Nov: version 0.6.0, all uncommitted work included):

- Compact AI Accounts board with the Claude and Codex marks; Claude banked resets and Codex rate-limit resets
  usable from the board (`docs/account-switching.md`).
- Auto-switch before the wall and continuing stopped Claude Code sessions in iTerm2 (10 Oct).
- Battery & Power as a fixed board with Power Used and a shared period control; charge-limit hold above the
  limit, gauge-calibration detection, MagSafe light only for a real drain (`docs/energy-dashboard.md`,
  `docs/charge-limit.md`).
- Left strip in full-screen apps (`docs/left-strip.md`).
- The 1–10 Oct usability pass, volume feedback tone with the Island, screenshot hold for boards, AI menu-bar items
  following the board.

Still excluded: Work & Clients.

## Artifacts and signing

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `MenuSprite-0.6.0-preview.1-arm64.zip` | 12,751,156 | `4f8b359e9589b4c007b3917eeece0f17d9c8fb6cd7a5bee8537117c4231ceced` |
| `MenuSprite-0.6.0-preview.1-arm64-installer3.dmg` | 14,608,986 | `95ee8648c8d85a531a81f113891135003d5f6668119a27fbecff1f887627fc90` |

Developer ID Application (`RC63N3VU27`), hardened runtime, secure timestamp. Apple accepted app submission
`29fa45c5-8606-40d7-a224-79ae9bf51091` and DMG submission `5d66926c-82a0-4442-8f23-d985dc85948a`; both stapled
and accepted by Gatekeeper; `scripts/verify-power-helper.sh` passed.

**The `menusprite-notary` profile failed again** (HTTP 401, invalid app-specific password). Notarized with the
team's App Store Connect API key, running `package-release.sh`'s steps from `notarytool submit` on with `--key`.
Restoring the profile is Prerak's (`scripts/setup-notarization.sh`).

## Verification

- 1,178 unit tests passed. Source audit passed (666 files, all refs) on push.
- `--release-validate` on the exact notarized ZIP: **29/29**.
- Upgrade check: `--sprite-studio-render --from` on 0.5.8's fresh-install config matches 0.5.8's own run
  (fan item layout unchanged); only live values differ.
- AI Accounts board: off-screen renders from sample data (`--accounts-render`), dark, light and settings.
- Homebrew: `brew info` shows `0.6.0,21`; `brew fetch` downloaded a ZIP byte-identical to the validated one;
  Gatekeeper accepts the extracted app (Notarized Developer ID). `brew livecheck`: `0.6.0,21 ==> 0.6.0,21`.
  No real `brew install` (it would quit Prerak's own build).
- The public DMG URL answers 200 with the local byte count.

**Not verified:** no reset has been spent for real, and the `cedar_ember` block has not been seen in a live
response; the left strip in full screen, the fixed Battery & Power board's clicks, the Discharge button and the
iTerm typing have not been used on screen. Prerak's personal build was not installed: his Apple Development
certificate expired 3 Nov and Xcode had no Apple ID signed in.

## Publication records

- Download repository metadata commit `7866718`; Homebrew tap commit `95906ea`.
- Release published 2026-11-17 13:10:52 UTC.
- Source: binary built from `dc8a175`.

Private evidence: `native/.build/distribution/v0.6.0-preview.1/` (`validation-public/`, `upgrade-fresh058/`).
