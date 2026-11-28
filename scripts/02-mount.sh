#!/bin/bash
# Step 2: mount the array at MOUNT_POINT, now and at every boot. Does not write to the array's data.
# (The first attempt failed here: fstab said "etx4" instead of "ext4", so the array never mounted.)
source "$(dirname "$0")/lib.sh"
need_root

FS_UUID=$(blkid -o value -s UUID "$RAID_DEV") || die "$RAID_DEV has no filesystem. Run 01-raid.sh first."
FS_TYPE=$(blkid -o value -s TYPE "$RAID_DEV")
[ "$FS_TYPE" = ext4 ] || die "$RAID_DEV is $FS_TYPE, expected ext4"
LINE="UUID=$FS_UUID $MOUNT_POINT ext4 defaults,nofail,x-gvfs-show 0 2"

say "Updating /etc/fstab"
backup /etc/fstab
# Drop any old line for this mount point or this filesystem (typos included), then add the correct one.
grep -vE "^[^#]*[[:space:]]$MOUNT_POINT[[:space:]]|^UUID=$FS_UUID[[:space:]]|^$RAID_DEV[[:space:]]" /etc/fstab > /etc/fstab.new || true
echo "$LINE" >> /etc/fstab.new
findmnt --verify --tab-file /etc/fstab.new || { rm -f /etc/fstab.new; die "new fstab failed verification"; }
mv /etc/fstab.new /etc/fstab
diff "/etc/fstab.bak-$STAMP" /etc/fstab || true

say "Mounting"
install -d -m 0755 "$MOUNT_POINT"
systemctl daemon-reload
systemctl reset-failed "$(systemd-escape -p --suffix=mount "$MOUNT_POINT")" 2>/dev/null || true
findmnt "$MOUNT_POINT" >/dev/null || mount "$MOUNT_POINT"
findmnt "$MOUNT_POINT"; df -h "$MOUNT_POINT"
echo "Note: a NEW filesystem keeps the disks busy for hours (ext4lazyinit) after the first mount. That's normal."
