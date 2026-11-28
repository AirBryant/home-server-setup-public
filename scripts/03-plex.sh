#!/bin/bash
# Step 3: Plex Media Server from Plex's official apt repo, so it updates with the system.
# Runs before the folder step because that step gives the "plex" group read access to media.
# Verified 2026-11-28: the repo is signed by Plex's "v2" key below. The old PlexSign.key
# used by many guides does NOT match the current repo.
source "$(dirname "$0")/lib.sh"
need_root

KEY_URL="https://downloads.plex.tv/plex-keys/PlexSign.v2.key"
KEY_FPR="6EFFEB478A6559D75C7C4FE706C521790B9CFFDE"
KEYRING=/etc/apt/keyrings/plexmediaserver.v2.gpg
LIST=/etc/apt/sources.list.d/plexmediaserver.list

say "Downloading and verifying the Plex signing key"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
curl -fsSL "$KEY_URL" -o "$TMP/plex.key"
GOT=$(gpg --show-keys --with-colons "$TMP/plex.key" | awk -F: '/^fpr/{print $10; exit}')
[ "$GOT" = "$KEY_FPR" ] || die "Key fingerprint is $GOT, expected $KEY_FPR. Plex may have rotated keys; check their support site."
install -d -m 0755 /etc/apt/keyrings
gpg --dearmor < "$TMP/plex.key" > "$KEYRING"; chmod 0644 "$KEYRING"
echo "deb [arch=amd64 signed-by=$KEYRING] https://repo.plex.tv/deb/ public main" > "$LIST"

say "Installing Plex"
apt-get update
apt-get install -y plexmediaserver
# Hardware transcoding (Plex Pass) needs GPU access.
usermod -aG video,render plex
systemctl enable --now plexmediaserver
dpkg-query -W plexmediaserver; systemctl is-active plexmediaserver
cat <<MSG

Next: run 04-folders.sh. Then, on the server itself, open http://localhost:32400/web
(localhost avoids Plex's remote-setup restriction), sign in, and add libraries:
  Movies   -> $MOUNT_POINT/media/movies
  TV Shows -> $MOUNT_POINT/media/tv
  Music    -> $MOUNT_POINT/media/music
MSG
