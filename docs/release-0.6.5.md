# MenuSprite 0.6.5 Preview 1 — released 26 December 2026

**Published and verified** on GitHub, Homebrew, the Sparkle appcast and the website. App build 26; tag
`v0.6.5-preview.1`; Homebrew version `0.6.5,26`.

- Website: https://menusprite.prerakgada.in/#download
- Release: https://github.com/PrerakGada/menusprite-releases/releases/tag/v0.6.5-preview.1
- Update: in the app (Sparkle), or `brew update` then `brew upgrade --cask prerakgada/tap/menusprite`

## Included

Soham's Claude account switching fix (PR #1) and the version bump (PR #2). See `docs/account-switching.md`.

- **Saved copies follow the live login**: checked every 60 s, so a renewal or `/login` in Claude Code no longer
  leaves a dead saved copy behind.
- **A dead saved login is refused before a switch**, with the current login left in place; auto-switch passes over it.
- One renewal per token pair at a time.
- `scripts/audit-source.py` accepts GitHub's own merge committer address.

Built from the main checkout at `bb2fc6a` with a clean tree.

## Artifacts and signing

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `MenuSprite-0.6.5-preview.1-arm64.zip` | 17507124 | `f3fb49fe5e2a0d134c0b9c002c7153a0cf4a701e6ca9b6f42ae3affcf3a597ee` |
| `MenuSprite-0.6.5-preview.1-arm64-installer3.dmg` | 19187717 | `0d27a939be0080c6b5cbef16c6e13ee05841340ca4d3db191893ea5edd27fa5f` |

Developer ID Application (`RC63N3VU27`), hardened runtime. Apple accepted app submission
`de0ddae7-da32-4e37-8f7d-3a706fc4f3b9` and DMG submission `1106597c-ab88-458e-b18c-2c4d2406f19c`, both through the
API key; both stapled and accepted by Gatekeeper.

## Verification

- 1,250 unit tests passed on the release tree; source audit passed (704 files).
- `--release-validate` on the exact notarized ZIP: **32/32**.
- Upgrade check: 0.6.4's validation config rendered through the 0.6.4 and 0.6.5 release binaries
  (`--sprite-studio-render --from`): same images and sizes, only live values differ.
- Homebrew: `brew info` shows `0.6.5,26 (auto updates)`; the `brew fetch` ZIP is byte-identical to the validated
  one; Gatekeeper accepts the extracted app; `brew livecheck` `0.6.5,26 ==> 0.6.5,26`. No real `brew install` (it
  would quit Prerak's build).
- The public DMG URL answers 200 with the local byte count; the appcast on `main` lists 0.6.5 (26).

**Not verified:** a real switch between two Claude accounts with this build, and a real in-app Sparkle update from
an installed 0.6.4.

## Publication records

- Download repository appcast commit `416f1a2`; Homebrew tap commit `5fe8b4e`.
- Release published 2026-12-26T10:32:54Z.

Private evidence: `native/.build/distribution/v0.6.5-preview.1/` (`validation-public/`, `upgrade-from-064/`).
