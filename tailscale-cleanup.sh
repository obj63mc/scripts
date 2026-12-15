#!/bin/bash
#
# tailscale-cleanup — run after `brew upgrade tailscale`: restart the daemon on the new
#                     version, bring tailscale back up with SSH, and delete old versions.
#
#   tailscale-cleanup
#
# The version kept is the one Homebrew links (/opt/homebrew/opt/tailscale). Every other
# directory under /opt/homebrew/Cellar/tailscale is removed with sudo.

set -euo pipefail

TAILSCALE=/opt/homebrew/bin/tailscale
BREW=/opt/homebrew/bin/brew
CELLAR=/opt/homebrew/Cellar/tailscale
OPT_LINK=/opt/homebrew/opt/tailscale

die() { echo "error: $*" >&2; exit 1; }

current=$(basename "$(readlink "$OPT_LINK")") || die "$OPT_LINK is not a symlink"
[ -d "$CELLAR/$current" ] || die "linked version $current not found in $CELLAR"
echo "Keeping tailscale $current"

"$TAILSCALE" down
sudo "$BREW" services stop tailscale
sudo "$BREW" services start tailscale
# shortcut: fixed wait for tailscaled to open its socket, poll for it if 2s ever proves too short
sleep 2
"$TAILSCALE" up --ssh

shopt -s nullglob
removed=0
for dir in "$CELLAR"/*/; do
    version=$(basename "$dir")
    [ "$version" = "$current" ] && continue
    echo "Removing old version $version"
    sudo rm -rf "${CELLAR:?}/$version"
    removed=$((removed + 1))
done
[ "$removed" -gt 0 ] || echo "No old versions to remove"
