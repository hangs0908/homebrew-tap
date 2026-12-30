#!/usr/bin/env bash
# Update Casks/sirchr.rb from the latest hangs0908/sirchr GitHub release.
# Only version and sha256 change, and only when the release is newer.
# The downloaded zip sha256 must match the release asset digest.
#
# Test injection (optional):
#   SIRCHR_RELEASE_JSON  path to a GitHub release JSON payload
#   SIRCHR_ZIP_PATH      path to a local sirchr-<ver>.zip (skips download)
#   SIRCHR_CASK_PATH     path to the cask file (default: Casks/sirchr.rb)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CASK="${SIRCHR_CASK_PATH:-$ROOT/Casks/sirchr.rb}"
API_URL="${SIRCHR_RELEASE_API:-https://api.github.com/repos/hangs0908/sirchr/releases/latest}"

if [[ ! -f "$CASK" ]]; then
  echo "cask not found: $CASK" >&2
  exit 1
fi

WORKDIR="$(mktemp -d)"
TMP_CASK=""
cleanup() {
  rm -rf "$WORKDIR"
  if [[ -n "${TMP_CASK}" && -f "${TMP_CASK}" ]]; then
    rm -f "$TMP_CASK"
  fi
}
trap cleanup EXIT

RELEASE_JSON="$WORKDIR/release.json"
if [[ -n "${SIRCHR_RELEASE_JSON:-}" ]]; then
  if [[ ! -f "$SIRCHR_RELEASE_JSON" ]]; then
    echo "SIRCHR_RELEASE_JSON not found: $SIRCHR_RELEASE_JSON" >&2
    exit 1
  fi
  cp "$SIRCHR_RELEASE_JSON" "$RELEASE_JSON"
else
  curl -fsSL \
    --retry 3 \
    --retry-delay 2 \
    --max-time 30 \
    -H "Accept: application/vnd.github+json" \
    -H "User-Agent: hangs0908-homebrew-tap-sirchr-updater" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    -o "$RELEASE_JSON" \
    "$API_URL"
fi

python3 - "$CASK" "$RELEASE_JSON" "$WORKDIR" <<'PY'
import json
import os
import re
import sys

cask_path, release_path, workdir = sys.argv[1], sys.argv[2], sys.argv[3]

VERSION_RE = re.compile(r'^(\s*version\s+")([^"]+)(".*)$', re.M)
SHA_RE = re.compile(r'^(\s*sha256\s+")([^"]+)(".*)$', re.M)
NUMERIC_RE = re.compile(r"^\d+(?:\.\d+)*$")
DIGEST_RE = re.compile(r"^sha256:([0-9a-fA-F]{64})$")


def strip_v(version: str) -> str:
    version = version.strip()
    if version[:1] in ("v", "V"):
        version = version[1:]
    return version


def parse_numeric(version: str):
    version = strip_v(version)
    if not NUMERIC_RE.fullmatch(version):
        raise ValueError(f"non-numeric version: {version!r}")
    return version, tuple(int(part) for part in version.split("."))


def compare_numeric(left: str, right: str) -> int:
    _, a = parse_numeric(left)
    _, b = parse_numeric(right)
    width = max(len(a), len(b))
    a = a + (0,) * (width - len(a))
    b = b + (0,) * (width - len(b))
    return (a > b) - (a < b)


with open(cask_path, encoding="utf-8") as fh:
    cask = fh.read()

version_match = VERSION_RE.search(cask)
sha_match = SHA_RE.search(cask)
if not version_match or not sha_match:
    print("cask is missing version or sha256", file=sys.stderr)
    sys.exit(1)

cask_version = version_match.group(2)

with open(release_path, encoding="utf-8") as fh:
    release = json.load(fh)

if release.get("draft") or release.get("prerelease"):
    sys.exit(0)

tag = release.get("tag_name") or ""
if not NUMERIC_RE.fullmatch(strip_v(tag)):
    sys.exit(0)

release_version, _ = parse_numeric(tag)

try:
    newer = compare_numeric(release_version, cask_version) > 0
except ValueError as exc:
    print(str(exc), file=sys.stderr)
    sys.exit(1)

if not newer:
    sys.exit(0)

asset_name = f"sirchr-{release_version}.zip"
asset = None
for item in release.get("assets") or []:
    if item.get("name") == asset_name and item.get("state", "uploaded") == "uploaded":
        asset = item
        break

if asset is None:
    sys.exit(0)

digest = asset.get("digest")
if not digest:
    print(f"missing digest for {asset_name}", file=sys.stderr)
    sys.exit(1)

digest_match = DIGEST_RE.fullmatch(str(digest).strip())
if not digest_match:
    print(f"invalid digest for {asset_name}: {digest}", file=sys.stderr)
    sys.exit(1)

download_url = asset.get("browser_download_url") or ""
meta_path = os.path.join(workdir, "update.meta")
with open(meta_path, "w", encoding="utf-8") as fh:
    fh.write(f"version={release_version}\n")
    fh.write(f"asset_name={asset_name}\n")
    fh.write(f"download_url={download_url}\n")
    fh.write(f"digest={digest_match.group(1).lower()}\n")
PY

META="$WORKDIR/update.meta"
if [[ ! -f "$META" ]]; then
  exit 0
fi

version="$(sed -n 's/^version=//p' "$META")"
asset_name="$(sed -n 's/^asset_name=//p' "$META")"
download_url="$(sed -n 's/^download_url=//p' "$META")"
expected_digest="$(sed -n 's/^digest=//p' "$META")"

if [[ -z "$version" || -z "$asset_name" || -z "$expected_digest" ]]; then
  echo "incomplete update metadata" >&2
  exit 1
fi

ZIP_FILE="$WORKDIR/$asset_name"
if [[ -n "${SIRCHR_ZIP_PATH:-}" ]]; then
  if [[ ! -f "$SIRCHR_ZIP_PATH" ]]; then
    echo "SIRCHR_ZIP_PATH not found: $SIRCHR_ZIP_PATH" >&2
    exit 1
  fi
  cp "$SIRCHR_ZIP_PATH" "$ZIP_FILE"
else
  if [[ -z "${download_url:-}" ]]; then
    echo "missing download url for $asset_name" >&2
    exit 1
  fi
  curl -fsSL \
    --retry 3 \
    --retry-delay 2 \
    --max-time 300 \
    -H "User-Agent: hangs0908-homebrew-tap-sirchr-updater" \
    -o "$ZIP_FILE" \
    "$download_url"
fi

if command -v sha256sum >/dev/null 2>&1; then
  SHA256="$(sha256sum "$ZIP_FILE" | awk '{print $1}')"
else
  SHA256="$(shasum -a 256 "$ZIP_FILE" | awk '{print $1}')"
fi

if [[ ! "$SHA256" =~ ^[0-9a-f]{64}$ ]]; then
  echo "invalid sha256: $SHA256" >&2
  exit 1
fi

if [[ "$SHA256" != "$expected_digest" ]]; then
  echo "digest mismatch for $asset_name: computed $SHA256, release digest sha256:$expected_digest" >&2
  exit 1
fi

TMP_CASK="$(mktemp "$(dirname "$CASK")/.sirchr.rb.XXXXXX")"
cp -p "$CASK" "$TMP_CASK"

python3 - "$TMP_CASK" "$version" "$SHA256" <<'PY'
import re
import sys

cask_path, version, sha256 = sys.argv[1], sys.argv[2], sys.argv[3]
VERSION_RE = re.compile(r'^(\s*version\s+")([^"]+)(".*)$', re.M)
SHA_RE = re.compile(r'^(\s*sha256\s+")([^"]+)(".*)$', re.M)

with open(cask_path, encoding="utf-8") as fh:
    original = fh.read()

updated, n_ver = VERSION_RE.subn(rf'\g<1>{version}\g<3>', original, count=1)
updated, n_sha = SHA_RE.subn(rf'\g<1>{sha256}\g<3>', updated, count=1)
if n_ver != 1 or n_sha != 1:
    print("failed to rewrite version/sha256", file=sys.stderr)
    sys.exit(1)

if updated == original:
    sys.exit(0)

with open(cask_path, "w", encoding="utf-8") as fh:
    fh.write(updated)

print(f"sirchr {version}")
PY

mv "$TMP_CASK" "$CASK"
TMP_CASK=""
