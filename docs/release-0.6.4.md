# MenuSprite 0.6.4 Preview 1 — released 5 December 2026

**Published and verified** on GitHub, Homebrew, the Sparkle appcast and the website. App build 25; tag
`v0.6.4-preview.1`; Homebrew version `0.6.4,25`. The first release that 0.6.3 users receive in the app.

- Website: https://menusprite.prerakgada.in/#download
- Release: https://github.com/PrerakGada/menusprite-releases/releases/tag/v0.6.4-preview.1
- Update: in the app (Sparkle), or `brew update` then `brew upgrade --cask prerakgada/tap/menusprite`

## Included

Prerak (5 Dec) asked to release everything done since 0.6.3, then added the leftover-settings feature before it shipped.

- **New window**: sidebar (Menu Bar, Discover, Power & Hardware, Dynamic Island, AI Accounts) and a Settings page;
  the hub keeps quick glances. Work & Clients stays compiled out of public builds (`BuildFeatures.publicPreview`).
- **Menu Bar composer and profiles**, with the v2→v3 config migration (backup `monitoring.before-profiles-*.json`).
- **Sprite studio** rework: guided creator, Design / Pro / Click Board tabs, new styling primitives, Retina rendering.
- **`.menusprite` sharing** (sprite, pack, profile; Finder, AirDrop, drop, clipboard, `menusprite://`, HTTPS,
  `menusprite export|import`) with a static audit and an import sheet that runs nothing, and **Discover** with 10
  bundled starter items. The remote catalog (`menusprite.prerakgada.in/community/index.json`) does not exist yet:
  it answers 404, which Discover stores silently and keeps the bundled list.
- **Settings left on by another app** (`docs/power-controls.md` § Settings left on by another app): stuck
  `disablesleep`, a firmware charging block and forced fans, each shown on the Power page and cleared on a click;
  sleep also without the helper via an administrator prompt. The helper no longer journals another app's charge
  block as the state to restore.
- Fix: opening Settings → AI & Agent CLI no longer kills the app with `SIGPIPE`.

Built from the main checkout at `88b1765` with a clean tree (feature work committed as `551c00a` and `8c7b84e`).
A first package of `a27dd37` (without the leftover feature) was notarized but never published; it is kept under
`native/.build/distribution/v0.6.4-attempt1-superseded/`.

## Artifacts and signing

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `MenuSprite-0.6.4-preview.1-arm64.zip` | 17493650 | `30a75bf96b626b052aa65f5a515397418b24823f7c0defa04d5878a403660420` |
| `MenuSprite-0.6.4-preview.1-arm64-installer3.dmg` | 19178271 | `5cbd3c17f4b9873ee26f827ea54bfa067cc38c5caea4e32e332db61e9cc14779` |

Developer ID Application (`RC63N3VU27`), hardened runtime, Sparkle framework signed inside-out without
XPCServices. Apple accepted app submission `5ba1e3bc-5034-4cfe-b1e4-8b0e71307e8d` and DMG submission
`280c06ef-ffc0-4e67-9b20-49d44f752f7f`, both through the API key (`JY2YZ735JH`); both stapled and accepted by
Gatekeeper; `verify-power-helper.sh` passed. Appcast entry 0.6.4 (25) EdDSA-signed and verified before publishing.

## Verification

- 1,241 unit tests on the release tree passed (8 new in `ExternalOverridesTests`); source audit passed (703 files).
- `--release-validate` on the exact notarized ZIP: **32/32**.
- Upgrade check: 0.6.3's validation config rendered through the 0.6.3 and 0.6.4 release binaries
  (`--sprite-studio-render --from`): same images and sizes, only live values differ; 0.6.4 wrote its profile
  migration backup and left the source config untouched.
- `--power-render`: the new section checked in both appearances, power controls off and on.
- Homebrew: `brew info` shows `0.6.4,25 (auto updates)`; `brew fetch` ZIP byte-identical to the validated one;
  Gatekeeper accepts the extracted app; `brew livecheck` `0.6.4,25 ==> 0.6.4,25`. No real `brew install` (it
  would quit Prerak's build).
- Public DMG URL answers 200 with the local byte count; appcast on `main` lists 0.6.4 (25); the live site shows
  0.6.4 and its DMG link (first Vercel attempt answered "Not authorized", the retry deployed).

**Not verified:** a real in-app Sparkle update from an installed 0.6.3 (the first one happens for users now);
the new window, composer drag and drop, profile switching and Finder/AirDrop import clicked on screen; a real
leftover charge block, forced fan or the administrator prompt on hardware.

## Publication records

- Download repository appcast commit `ccc9445`; Homebrew tap commit `d830461`.
- Release published 2026-12-05T15:40:46Z.
- 0.6.3 (24) was published 4 Dec without a release record or a site update; this release brings the site
  from 0.6.2 straight to 0.6.4.

Private evidence: `native/.build/distribution/v0.6.4-preview.1/` (`validation-public/`, `upgrade-from-063/`).
