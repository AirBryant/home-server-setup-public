# Installing Ubuntu from scratch

Do this before running any script. The goal is Ubuntu on the small OS drive, with the RAID drives untouched.

## Hardware in this box

| Drive | Size | Use |
| --- | --- | --- |
| WD Blue SN570 NVMe | 500 GB | **Ubuntu goes here** |
| Seagate IronWolf ST16000VN001 ×2 | 16 TB each | RAID 1 data array. **Never select these in the installer** |
| Samsung 990 NVMe ×2 | 1 TB each | Spare, not used yet (see todo.md) |
| Card reader | shows as a 0-byte `sdX` | Ignore |

## Steps

1. **Back up first if the array has data.** Reinstalling Ubuntu doesn't touch the RAID drives if you follow step 4. But if anything on the array is irreplaceable, copy it somewhere else first.
2. **Make a USB installer.** Download Ubuntu 26.04 LTS from ubuntu.com and write it to a USB stick with balenaEtcher or Rufus.
   - Ubuntu Server is lighter and has no GUI.
   - Ubuntu Desktop (what this box first ran) gives you a GUI for the Plex setup in a local browser.
   - The scripts work on either.
3. **Physically pull the two 16 TB drives out of their bays** (they're hot-swap) before booting the installer. That way the installer can't erase them, whatever gets clicked. The two 990s can be pulled too.
4. **Boot from USB** (press the boot-menu key shown at power-on; common ones are F7, F11, F12 or Del). Install to the **500 GB WD SN570**, using the whole disk and the default layout.
5. During install:
   - Set the **hostname** and **username** to match `SERVER_NAME` and `ADMIN_USER` in `config.env`.
   - Ubuntu Server: tick **Install OpenSSH server**.
   - Leave disk encryption and LVM at their defaults (off) unless you want them. The scripts don't depend on either.
6. **After the first boot:** shut down, put the 16 TB drives back in, boot again.
7. **Update everything:**
   ```
   sudo apt update && sudo apt full-upgrade -y && sudo reboot
   ```
8. **Give the server a fixed IP:** in your router, set a DHCP reservation for its MAC address (`ip link show`). Then the address stays the same and the firewall's LAN range stays right.
9. **Optional BIOS setting:** if your BIOS has a "restore on AC power loss" option, set it to *Power On* so the server comes back after a power cut.
10. Check that Ubuntu sees the array drives: `lsblk` should show both 16 TB disks. Then go back to the README and run `scripts/00-audit.sh`.

## Ubuntu Desktop extras

Ubuntu Desktop also runs GNOME Remote Desktop and Rygel media sharing. The firewall blocks both from the network. Turn them off in Settings (System → Remote Desktop; Sharing → Media Sharing) if you don't use them.
