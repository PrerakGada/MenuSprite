#!/usr/bin/env python3
"""Writes the Sparkle appcast for one MenuSprite release.

    python3 scripts/generate-appcast.py native/.build/distribution/v0.6.2-preview.1/MenuSprite-0.6.2-preview.1-arm64.zip \
        native/.build/distribution/v0.6.2-preview.1/appcast.xml

The update archive is the same notarized zip Homebrew installs. It is signed with MenuSprite's EdDSA key
(its public half is SUPublicEDKey in native/Resources/Info.plist) by Sparkle's own `sign_update` binary
from the SwiftPM checkout, and the signature is verified before anything is written. The key is read from
~/.sparkle/menusprite_ed25519.key (0600; override with MENUSPRITE_SPARKLE_KEY_FILE), else from the login
keychain (account in.prerakgada.MenuSprite).

Writing the file publishes nothing. Every installed copy reads
https://raw.githubusercontent.com/PrerakGada/menusprite-releases/main/appcast.xml, so committing it there
is the moment every user is offered the update: do that last, after the release assets answer 200 and
match their SHA-256 checksums.
"""
import argparse
import email.utils
import html
import json
import os
import pathlib
import plistlib
import re
import subprocess
import sys

ACCOUNT = "in.prerakgada.MenuSprite"
RELEASE_REPO = "PrerakGada/menusprite-releases"
HOMEPAGE_LINK = "https://menusprite.prerakgada.in/"

repo = pathlib.Path(__file__).resolve().parent.parent
sign_update_candidates = [
    repo / "native/.build/artifacts/sparkle/Sparkle/bin/sign_update",
    repo / "native/.build/public-preview/swift/artifacts/sparkle/Sparkle/bin/sign_update",
]
sign_update = next((p for p in sign_update_candidates if p.is_file()), sign_update_candidates[0])
key_file = pathlib.Path(os.environ.get("MENUSPRITE_SPARKLE_KEY_FILE", "~/.sparkle/menusprite_ed25519.key")).expanduser()
key_args = ["--ed-key-file", str(key_file)] if key_file.is_file() else ["--account", ACCOUNT]

parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument("asset", type=pathlib.Path, help="the notarized MenuSprite archive (.zip)")
parser.add_argument("output", type=pathlib.Path, help="where to write appcast.xml")
args = parser.parse_args()

manifest = json.loads((repo / "distribution/version.json").read_text())
version = manifest["version"]
build = str(manifest["build"])
tag = manifest["release_tag"]
archive_asset = manifest["archive_asset"]
release_title = manifest.get("release_title", f"MenuSprite {version}")

if args.asset.name != archive_asset:
    sys.exit(f"{args.asset.name} is not this release's archive ({archive_asset}).")
if not args.asset.is_file():
    sys.exit(f"No file at {args.asset}.")
if not build.isdigit():
    # Sparkle compares sparkle:version with the installed CFBundleVersion; it must be the plain build number.
    sys.exit(f"build {build!r} is not a whole number.")
if not sign_update.is_file():
    sys.exit(f"{sign_update} is missing: run `swift package --package-path native resolve` first.")

# Sign, then verify the signature against the same file before writing anything.
signed = subprocess.run([str(sign_update), *key_args, str(args.asset)], capture_output=True, text=True)
match = re.search(r'sparkle:edSignature="([^"]+)"\s+(?:sparkle:)?length="(\d+)"', signed.stdout)
if signed.returncode or not match:
    sys.exit(f"sign_update failed ({signed.returncode}): {signed.stderr.strip() or signed.stdout.strip()}")
signature, length = match.groups()
if int(length) != args.asset.stat().st_size:
    sys.exit(f"sign_update reported {length} bytes; the file has {args.asset.stat().st_size}.")
verified = subprocess.run(
    [str(sign_update), *key_args, "--verify", str(args.asset), signature],
    capture_output=True,
    text=True,
)
if verified.returncode:
    sys.exit(f"The signature does not verify: {verified.stderr.strip() or verified.stdout.strip()}")


def notes_html(markdown: str) -> str:
    """Release notes above manual install/checksum sections as simple HTML."""
    body = markdown
    for marker in ("\n## Checksums", "\n## Install or update"):
        if marker in body:
            body = body.split(marker, 1)[0]
    body = body.strip()

    def inline(text: str) -> str:
        text = html.escape(text, quote=False)
        text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
        text = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)
        return re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", lambda m: f'<a href="{html.escape(m[2])}">{m[1]}</a>', text)

    out = []
    for block in re.split(r"\n\s*\n", body):
        lines = [line.rstrip() for line in block.strip().splitlines()]
        if not lines:
            continue
        if lines[0].startswith("#"):
            out.append(f"<h3>{inline(lines[0].lstrip('#').strip())}</h3>")
            lines = lines[1:]
        if lines and all(line.startswith("- ") for line in lines):
            out.append("<ul>" + "".join(f"<li>{inline(line[2:])}</li>" for line in lines) + "</ul>")
        elif lines:
            out.append(f"<p>{inline(' '.join(lines))}</p>")
    return "\n".join(out)


notes_candidates = [
    repo / f"distribution/release-notes-{version}.md",
    repo / "distribution/release-notes.md",
]
notes_file = next((p for p in notes_candidates if p.is_file()), None)
if notes_file is None:
    sys.exit(f"Write distribution/release-notes-{version}.md (or distribution/release-notes.md) first.")
notes = notes_html(notes_file.read_text())

info_plist = plistlib.load((repo / "native/Resources/Info.plist").open("rb"))
min_system = str(info_plist.get("LSMinimumSystemVersion", "26.0"))
url = f"https://github.com/{RELEASE_REPO}/releases/download/{tag}/{args.asset.name}"

appcast = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MenuSprite</title>
    <link>{HOMEPAGE_LINK}</link>
    <description>MenuSprite updates</description>
    <language>en</language>
    <item>
      <title>{html.escape(release_title)}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{min_system}</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/{RELEASE_REPO}/releases/tag/{tag}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[{notes}]]></description>
      <enclosure url="{url}" length="{length}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
    </item>
  </channel>
</rss>
"""
args.output.parent.mkdir(parents=True, exist_ok=True)
args.output.write_text(appcast)
print(f"{args.output}: {version} (build {build}), {length} bytes, signature verified")
