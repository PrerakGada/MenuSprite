# MenuSprite 0.6.1 Preview 1 — released 27 November 2026

**Published and verified** on GitHub, Homebrew and the website. App build 22; tag `v0.6.1-preview.1`;
Homebrew version `0.6.1,22`.

- Website: https://menusprite.prerakgada.in/#download
- Release: https://github.com/PrerakGada/menusprite-releases/releases/tag/v0.6.1-preview.1
- Update: `brew update` followed by `brew upgrade --cask prerakgada/tap/menusprite`

## Included

Prerak (27 Nov): friends found the left strip's black pill loud on light wallpapers; release it with a place in the
UI to configure and turn off the strip, and the Screen Recording button there.

- Left strip **Wallpaper** background (default): the screen behind the bar without the `Menubar` window when
  Screen Recording is allowed, else the desktop picture file, else glass; **Glass** and **Black pill** remain.
  Full-screen spaces stay black. (`docs/left-strip.md` § Look.)
- **Left strip page** in the Sprites window (on/off, background + Screen Recording, pointing, per-sprite side);
  short form in the hub's Sprites card.
- Release scripts can notarize with the App Store Connect API key (`MENUSPRITE_NOTARY_KEY`, `_KEY_ID`, `_ISSUER`).

**Built from a clean worktree at `d64fc0e`**, so the uncommitted work in the main checkout is **not** in it: the
keep-awake lid changes (`LidDimmer`, `AwakeSession`, `PowerController`, not tried on hardware) and another session's
AI usage changes. Still excluded: Work & Clients.

## Artifacts and signing

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `MenuSprite-0.6.1-preview.1-arm64.zip` | 12821257 | `78a8539acb2c0a00321a9fcb81f6ebbcb1445da5869cb40434807f5e2802a96e` |
| `MenuSprite-0.6.1-preview.1-arm64-installer3.dmg` | 14667984 | `9981464e3aec2610bae0c5c8d31f9fe2145bda5eb13e19d29315873fd04a3bb3` |

Developer ID Application (`RC63N3VU27`), hardened runtime. Apple accepted app submission
`c3a62c95-8ed9-494a-ae1e-c4d20d6eefbf` and DMG submission `e712fdf0-e150-4600-b6ba-ca8ab68cdd83`, both through the API key
(`JY2YZ735JH`); both stapled and accepted by Gatekeeper; `verify-power-helper.sh` passed.

## Verification

- 1,184 unit tests on the release tree passed; source audit passed on commit.
- `--release-validate` on the exact notarized ZIP: **29/29**.
- Upgrade check: `--sprite-studio-render --from` 0.6.0's validation config: same layout as 0.6.0's own check; only
  live values differ.
- Strip on Prerak's Mac (development build of the same code): titles hidden, strip pixel-identical to a fresh
  capture of the bar; settings page and hub card rendered off-screen light and dark.
- Homebrew: `brew info` shows `0.6.1,22`; `brew fetch` ZIP byte-identical to the validated one; Gatekeeper accepts
  the extracted app; `brew livecheck` `0.6.1,22 ==> 0.6.1,22`. No real `brew install` (it would quit Prerak's build).
- Public DMG URL answers 200 with the local byte count; the live site shows 0.6.1 and its DMG link.

**Not verified:** the public build's strip on a Mac without Screen Recording (file source, glass fallback) has only
been rendered off-screen; Aerials and refresh after unlock not seen on screen.

## Publication records

- Download repository metadata commit `80263fb`; Homebrew tap commit `db8a0da`.
- Release published 2026-11-27T07:44:49Z.

Private evidence: `native/.build/distribution/v0.6.1-preview.1/` in the release worktree (`validation-public/`, `upgrade-from-060/`).
