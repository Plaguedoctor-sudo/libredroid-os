#!/usr/bin/env bash
# sign-release.sh — sign/verify release artifacts with pinned GPG keys.
# PRODUCTION_TODO step 24. Usage:
#   sign-release.sh sign   [release_dir]
#   sign-release.sh verify [release_dir]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ACTION="${1:-sign}"
RELEASE_DIR="${2:-${REPO_ROOT}/dist-release}"
export GNUPGHOME="${GNUPGHOME:-${REPO_ROOT}/keys/gnupg}"
RELEASE_KEY="${RELEASE_KEY:-54485FD232136704BB27AAF48A56867E194EE01A}"

artifacts=(
    "release-manifest.json"
    "SHA256SUMS.txt"
    "verity-table.json"
    "build-manifest.json"
)
for f in "$RELEASE_DIR"/*.tar.xz "$RELEASE_DIR"/*.img; do
    [ -f "$f" ] && artifacts+=("$(basename "$f")")
done

case "$ACTION" in
    sign)
        for name in "${artifacts[@]}"; do
            file="$RELEASE_DIR/$name"
            [ -f "$file" ] || continue
            gpg --batch --yes --pinentry-mode loopback --passphrase '' \
                --local-user "$RELEASE_KEY" --armor --detach-sign \
                --output "$file.sig" "$file"
            echo "signed $name"
        done
        ;;
    verify)
        fail=0
        for name in "${artifacts[@]}"; do
            file="$RELEASE_DIR/$name"
            [ -f "$file" ] || continue
            if gpg --verify "$file.sig" "$file" >/dev/null 2>&1; then
                echo "OK $name"
            else
                echo "BAD SIGNATURE: $name" >&2
                fail=1
            fi
        done
        exit "$fail"
        ;;
    *)
        echo "Usage: sign-release.sh <sign|verify> [release_dir]" >&2
        exit 2
        ;;
esac
