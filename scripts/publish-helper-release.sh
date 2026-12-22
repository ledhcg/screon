#!/usr/bin/env bash
# Publish a notarized Screon for Mac disk image as GitHub Release helper-v<version>, with a signed update manifest, and point the
# fixed update channel (pre-release `helper-update`, read by the helper) at it. Run only when the maintainer asks for a release.
#
# Usage: scripts/publish-helper-release.sh <version> <ScreonHelper-<version>.dmg>
# The Ed25519 private key comes from UPDATE_SIGNING_KEY, or else from the login keychain item
# com.ledinhcuong.screon.update-signing-key. It is never printed or written to disk.
set -euo pipefail

VERSION="${1:?usage: publish-helper-release.sh <version> <dmg>}"
DMG="${2:?usage: publish-helper-release.sh <version> <dmg>}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "not a version: $VERSION" >&2; exit 1; }
[[ "$(basename "$DMG")" == "ScreonHelper-$VERSION.dmg" ]] || { echo "expected ScreonHelper-$VERSION.dmg" >&2; exit 1; }
cd "$(dirname "$0")/.."
PROJECT_VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' Helper/project.yml | head -n1)"
[[ "$PROJECT_VERSION" == "$VERSION" ]] || { echo "Helper/project.yml says $PROJECT_VERSION, not $VERSION" >&2; exit 1; }
xcrun stapler validate "$DMG" >/dev/null
spctl -a -t open --context context:primary-signature "$DMG"

REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
TAG="helper-v$VERSION"
CHANNEL="helper-update"
BASE="https://github.com/$REPO/releases"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

if [[ -z "${UPDATE_SIGNING_KEY:-}" ]]; then
  UPDATE_SIGNING_KEY="$(security find-generic-password -s com.ledinhcuong.screon.update-signing-key -w)"
fi
export UPDATE_SIGNING_KEY
EMBEDDED="$(sed -n 's/^ *ScreonUpdatePublicKey: *//p' Helper/project.yml | head -n1)"
[[ "$(swift scripts/sign-update-manifest.swift --public-key)" == "$EMBEDDED" ]] \
  || { echo "the signing key does not match ScreonUpdatePublicKey in Helper/project.yml" >&2; exit 1; }

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
printf '{"version":"%s","url":"%s/download/%s/ScreonHelper-%s.dmg","sha256":"%s","releaseURL":"%s/tag/%s","minimumMacOS":"15.0"}\n' \
  "$VERSION" "$BASE" "$TAG" "$VERSION" "$SHA" "$BASE" "$TAG" > "$OUT/update-manifest.json"
swift scripts/sign-update-manifest.swift "$OUT/update-manifest.json" "$OUT/update-manifest.json.sig"
unset UPDATE_SIGNING_KEY

printf 'Screon for Mac %s, signed with Developer ID and notarized by Apple (app and disk image).\n\nRequires macOS 15 or later, with Accessibility and Screen Recording granted.\n\nSHA-256 of the disk image: `%s`\n' \
  "$VERSION" "$SHA" > "$OUT/notes.md"
gh release create "$TAG" --repo "$REPO" --target "$(git rev-parse HEAD)" --title "Screon for Mac $VERSION" --latest=false \
  --notes-file "$OUT/notes.md" "$DMG" "$OUT/update-manifest.json" "$OUT/update-manifest.json.sig"

# The helper reads <channel>/update-manifest.json and its .sig; replace both only once the new release and its image exist.
if ! gh release view "$CHANNEL" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$CHANNEL" --repo "$REPO" --target "$(git rev-parse HEAD)" --prerelease --latest=false \
    --title "Screon for Mac update channel" \
    --notes "Signed update manifest read by Screon for Mac's update check. It always points at the newest helper release; download the helper from that release, not from here."
fi
gh release upload "$CHANNEL" --repo "$REPO" --clobber "$OUT/update-manifest.json" "$OUT/update-manifest.json.sig"
echo "published $TAG and updated $CHANNEL"
