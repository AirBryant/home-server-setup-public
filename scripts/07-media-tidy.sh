#!/bin/bash
# Step 7 (optional): nightly Plex cleanup of NEW media files (scripts/media-tidy.py).
# Runs at 01:00, before the 02:00 RAID check. Safe fixes only; never deletes. Anything it
# takes out of the library goes to $MOUNT_POINT/shared/media-tidy/holding/<date>/.
# Reports: $MOUNT_POINT/shared/media-tidy/LATEST-REPORT.txt
# On first install it marks the current library as already seen, so nothing existing is changed.
# Undo: sudo systemctl disable --now media-tidy.timer
#       sudo rm /etc/systemd/system/media-tidy.{service,timer} /usr/local/bin/media-tidy /etc/media-tidy.conf
#       sudo rm -r /var/lib/media-tidy
source "$(dirname "$0")/lib.sh"
need_root
require_mounted_array

say "Tools"
apt-get install -y python3-mutagen ffmpeg mkvtoolnix

say "Program and settings"
install -m 0755 "$REPO_DIR/scripts/media-tidy.py" /usr/local/bin/media-tidy
if [ -f /etc/media-tidy.conf ]; then
  echo "/etc/media-tidy.conf exists, left as is"
else
  render "$REPO_DIR/templates/media-tidy.conf.tmpl" > /etc/media-tidy.conf
  IFS=';' read -ra SHOWS <<< "${TV_DUB_LANGUAGES:-}"
  for s in "${SHOWS[@]}"; do
    [ -n "$s" ] && printf '%s = %s\n' "${s%%=*}" "${s#*=}" >> /etc/media-tidy.conf
  done
fi
install -d -o "$ADMIN_USER" -g "$ADMIN_USER" -m 0755 /var/lib/media-tidy

say "Nightly timer (01:00)"
cat > /etc/systemd/system/media-tidy.service <<EOF
[Unit]
Description=Plex cleanup of new media files
RequiresMountsFor=$MOUNT_POINT

[Service]
Type=oneshot
User=$ADMIN_USER
# 0027 + the setgid media folders: new folders get group "plex" and are readable by Plex only.
UMask=0027
Nice=10
IOSchedulingClass=idle
ExecStart=/usr/local/bin/media-tidy
TimeoutStartSec=50min
EOF
cat > /etc/systemd/system/media-tidy.timer <<'EOF'
[Unit]
Description=Nightly Plex cleanup of new media files

[Timer]
OnCalendar=*-*-* 01:00:00
Persistent=false

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload

if [ -s /var/lib/media-tidy/seen.tsv ]; then
  echo "Already has a baseline; existing files stay untouched."
else
  say "Baseline: marking the current library as already seen (changes nothing)"
  runuser -u "$ADMIN_USER" -- /usr/local/bin/media-tidy --baseline
fi
systemctl enable --now media-tidy.timer
systemctl list-timers media-tidy.timer --no-pager
cat <<MSG

Done. Preview tonight's run any time:   media-tidy --dry-run
Run it now instead of waiting:          sudo systemctl start media-tidy.service
Reports appear in $MOUNT_POINT/shared/media-tidy/ (LATEST-REPORT.txt), only on nights with changes.
MSG
