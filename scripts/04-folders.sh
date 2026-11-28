#!/bin/bash
# Step 4: folder layout on the array. Safe to re-run: it only creates missing folders
# and fixes owners/permissions on the folders themselves (not on files inside them).
#
#   MOUNT_POINT/
#   ├── backups/            ADMIN_USER only
#   │   ├── windows/
#   │   └── mac/
#   ├── shared/             ADMIN_USER (others on the server: read-only)
#   └── media/              ADMIN_USER writes, group "plex" reads (setgid keeps new files in the group)
#       ├── movies/   ├── tv/   └── music/
source "$(dirname "$0")/lib.sh"
need_root
require_mounted_array
getent group plex >/dev/null || die "No 'plex' group yet. Run 03-plex.sh first."
id "$ADMIN_USER" >/dev/null || die "User $ADMIN_USER does not exist"

S="$MOUNT_POINT"
install -d -o "$ADMIN_USER" -g "$ADMIN_USER" -m 0750 "$S/backups"
install -d -o "$ADMIN_USER" -g "$ADMIN_USER" -m 0700 "$S/backups/windows" "$S/backups/mac"
install -d -o "$ADMIN_USER" -g "$ADMIN_USER" -m 0755 "$S/shared"
install -d -o "$ADMIN_USER" -g plex -m 2750 "$S/media" "$S/media/movies" "$S/media/tv" "$S/media/music"

say "Layout"
find "$S" -mindepth 1 -maxdepth 2 -not -path "$S/lost+found*" -printf '%M %u:%g %p\n' | sort -k3
sudo -u plex test -r "$S/media/movies" && echo "plex can read media: OK"
cat <<'MSG'

To copy existing media in (Plex-readable, Mac junk skipped):
  sudo rsync -a --chown=ADMIN:plex --chmod=D2750,F0640 --exclude='._*' --exclude='.DS_Store' SRC/ MOUNT/media/movies/
Plex naming: movies/Title (Year).ext   tv/Show Name/Season 01/Show - S01E01.ext
MSG
