#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$ROOT_DIR/NYTPhotoViewer"
PATCH_FILE="$ROOT_DIR/patches/zoom-layout.patch"
REPO="exception7601/NYTPhotoViewer"
FRAMEWORK_NAME="NYTPhotoViewer"
FRAMEWORK_PATH="Products/Library/Frameworks/$FRAMEWORK_NAME.framework"
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/version")"
BUILD_COMMIT="$(git -C "$ROOT_DIR" rev-parse --short=16 HEAD)"
NAME="$FRAMEWORK_NAME.$BUILD_COMMIT.zip"
OUTPUT_PATH="$ROOT_DIR/$NAME"

if [[ "$(git -C "$ROOT_DIR" branch --show-current)" != "main" ]]; then
  printf 'Releases must be created from main.\n' >&2
  exit 1
fi
if ! git -C "$ROOT_DIR" diff --quiet --ignore-submodules=dirty ||
   ! git -C "$ROOT_DIR" diff --cached --quiet; then
  printf 'Commit tracked changes before creating a release.\n' >&2
  exit 1
fi
if [[ -e "$OUTPUT_PATH" ]] || git -C "$ROOT_DIR" show-ref --verify --quiet "refs/tags/$VERSION"; then
  printf 'The release archive or tag already exists: %s\n' "$VERSION" >&2
  exit 1
fi
if gh release view "$VERSION" --repo "$REPO" >/dev/null 2>&1; then
  printf 'The release already exists: %s\n' "$VERSION" >&2
  exit 1
fi

git -C "$ROOT_DIR" fetch origin main
git -C "$ROOT_DIR" merge-base --is-ancestor origin/main HEAD

if git -C "$SOURCE_DIR" apply --reverse --check "$PATCH_FILE" 2>/dev/null; then
  printf 'Zoom patch is already applied.\n'
elif git -C "$SOURCE_DIR" apply --check "$PATCH_FILE"; then
  git -C "$SOURCE_DIR" apply "$PATCH_FILE"
else
  printf 'Cannot apply the zoom patch to the current source.\n' >&2
  exit 1
fi
if ! git -C "$SOURCE_DIR" diff --cached --quiet ||
   ! git -C "$SOURCE_DIR" diff --binary | cmp -s "$PATCH_FILE" -; then
  printf 'The submodule contains changes beyond the release patch.\n' >&2
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nyt-photo-viewer-release.XXXXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

for PLATFORM in "iOS" "iOS Simulator" "macOS,variant=Mac Catalyst"; do
  xcodebuild archive \
    -project "$ROOT_DIR/$FRAMEWORK_NAME.xcodeproj" \
    -scheme "$FRAMEWORK_NAME" \
    -destination "generic/platform=$PLATFORM" \
    -archivePath "$WORK_DIR/$PLATFORM.xcarchive" \
    SKIP_INSTALL=NO \
    BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
    SUPPORTS_MACCATALYST=YES \
    TARGETED_DEVICE_FAMILY="1,2" \
    DEBUG_INFORMATION_FORMAT=DWARF \
    CODE_SIGNING_ALLOWED=NO
done

xcodebuild -create-xcframework \
  -framework "$WORK_DIR/iOS.xcarchive/$FRAMEWORK_PATH" \
  -framework "$WORK_DIR/iOS Simulator.xcarchive/$FRAMEWORK_PATH" \
  -framework "$WORK_DIR/macOS,variant=Mac Catalyst.xcarchive/$FRAMEWORK_PATH" \
  -output "$WORK_DIR/$FRAMEWORK_NAME.xcframework"

(cd "$WORK_DIR" && zip -rX "$OUTPUT_PATH" "$FRAMEWORK_NAME.xcframework/")
SUM="$(swift package compute-checksum "$OUTPUT_PATH")"
DOWNLOAD_URL="https://github.com/$REPO/releases/download/$VERSION/$NAME"
ATTRIBUTION='*Posted by Claude (Opus 4.6) on behalf of @exception7601 with approval.*'
FENCE="$(printf '\140\140\140')"
printf -v NOTES 'SPM binaryTarget\n\n%sswift\n.binaryTarget(\n    name: "NYTPhotoViewer",\n    url: "%s",\n    checksum: "%s"\n)\n%s\n\n%s' "$FENCE" "$DOWNLOAD_URL" "$SUM" "$FENCE" "$ATTRIBUTION"

git -C "$ROOT_DIR" tag -a "$VERSION" -m "v$VERSION" -m "$ATTRIBUTION"
git -C "$ROOT_DIR" push --atomic origin HEAD:refs/heads/main "refs/tags/$VERSION"
gh release create "$VERSION" "$OUTPUT_PATH" --repo "$REPO" --title "$VERSION" --notes "$NOTES" --verify-tag
printf '%s\n' "$NOTES"
