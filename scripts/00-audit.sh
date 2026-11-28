#!/bin/bash
# Step 0: READ-ONLY audit. Changes nothing. Run this first on any rebuild or repair
# to see what state the machine is in, then use the "where to start" table in README.md.
#   sudo bash scripts/00-audit.sh          (full audit; without sudo some checks are skipped)
source "$(dirname "$0")/lib.sh"
set +e +o pipefail   # an audit reports every check, even after one fails
OUT="$REPO_DIR/audit-$STAMP.txt"
ROOT=no; [ "$(id -u)" -eq 0 ] && ROOT=yes

{
say "System"; uname -r; . /etc/os-release; echo "$PRETTY_NAME"; systemctl get-default
say "Disks (look for: two 16T linux_raid_member disks, md0 with ext4)"
lsblk -o NAME,SIZE,TYPE,FSTYPE,UUID,MOUNTPOINTS -e 7
say "Configured RAID disks"
for d in $RAID_DISKS; do echo "$d -> $(readlink -f "$d" 2>/dev/null || echo MISSING)"; done
say "RAID status (want [UU], clean, idle, mismatch 0)"
cat /proc/mdstat
if [ -e /sys/block/md0/md ]; then for f in array_state sync_action mismatch_cnt degraded; do echo "$f: $(cat /sys/block/md0/md/$f)"; done; fi
say "Mount (want $RAID_DEV on $MOUNT_POINT)"; findmnt "$MOUNT_POINT" || warn "$MOUNT_POINT not mounted"
say "fstab"; grep -vE '^\s*(#|$)' /etc/fstab; findmnt --verify --tab-file /etc/fstab 2>&1 | tail -5
say "mdadm.conf (want ARRAY + MAILADDR lines)"; grep -vE '^\s*(#|$)' /etc/mdadm/mdadm.conf 2>/dev/null || warn "no mdadm.conf"
say "Failed units"; systemctl --failed --no-pager --no-legend
say "Packages"; dpkg -l mdadm samba wsdd avahi-daemon plexmediaserver ufw msmtp-mta smartmontools 2>/dev/null | awk '/^ii/{print $2, $3}'
say "Services"; for s in smbd nmbd wsdd avahi-daemon plexmediaserver ufw mdmonitor smartd; do printf '%-16s %s\n' "$s" "$(systemctl is-active "$s" 2>/dev/null)"; done
say "Samba config (non-comment lines)"; grep -vE '^\s*(#|;|$)' /etc/samba/smb.conf 2>/dev/null || echo "none"
say "Plex repo"; cat /etc/apt/sources.list.d/plexmediaserver.list 2>/dev/null || echo "no Plex repo configured"
say "Listening ports"; ss -tlnu | awk 'NR==1 || /LISTEN|UNCONN/' | grep -vE '127\.0\.0\.|::1\]|%lo' | head -40
say "Remote sessions (if any, be careful enabling the firewall)"; ss -tn state established '( sport = :22 or sport = :3389 )'
say "Stray folders in home (signs of an earlier attempt run with relative paths)"
ls -la "/home/$ADMIN_USER" | grep -E ' (mnt|etc|srv)$' || echo "none"

if [ "$ROOT" = yes ]; then
  say "mdadm detail"; mdadm --detail "$RAID_DEV" 2>&1 || true
  say "RAID superblocks on configured disks"; for d in $RAID_DISKS; do mdadm --examine "$d" 2>&1 | grep -E 'Array UUID|State|Events|Device Role' || echo "$d: no RAID superblock"; done
  say "Signatures on configured disks (read-only wipefs -n)"; for d in $RAID_DISKS; do wipefs -n "$d" 2>&1; done
  say "Filesystem on $RAID_DEV"; dumpe2fs -h "$RAID_DEV" 2>&1 | grep -Ei 'state|created|mount time|errors|reserved block' || true
  say "Top-level contents of the array (debugfs, no mount)"; debugfs -R 'ls -l /' "$RAID_DEV" 2>&1 || true
  say "Firewall"; ufw status verbose 2>&1
  say "Samba users"; pdbedit -L 2>&1
  say "Disk errors in kernel log"; dmesg | grep -Ei 'I/O error|md/raid.*(fail|degraded)|ata[0-9]+.*(error|failed)' | tail -20 || echo "none"
else
  warn "Not root: skipped mdadm detail, disk signatures, filesystem, firewall and Samba users. Re-run with sudo."
fi
} 2>&1 | tee "$OUT"
[ -n "${SUDO_USER:-}" ] && chown "$SUDO_USER": "$OUT"
echo; echo "Saved to $OUT"
