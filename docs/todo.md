# To do

Optional or deferred tasks. Nothing here is required for the server to work.

## Do first

- [ ] **Keep the system updated:** `sudo apt update && sudo apt full-upgrade`, then reboot.
- [ ] **Email alerts for drive failures.** `MAILADDR` is already set in `mdadm.conf`, but the server can't send mail yet. You need an account to send from: a spare Gmail with an app password (needs 2-step verification), or a free relay such as SMTP2GO or Brevo. Proton allows sending from outside its apps only on paid plans (an SMTP token for custom-domain addresses, or Proton Bridge).
   1. `sudo apt install --no-install-recommends msmtp msmtp-mta smartmontools`. Install msmtp first, so smartmontools doesn't pull in postfix.
   2. Configure `/etc/msmtprc` with the relay's server, port 587, TLS, the username, and a `passwordeval` or root-only password file. Don't commit the password to git.
   3. Test: `sudo mdadm --monitor --scan --test --oneshot`. An email should arrive.
   4. In `/etc/smartd.conf`, use `DEVICESCAN -a -m <alert email> -n standby`, then `sudo systemctl enable --now smartd`.

## Storage

- [ ] **Decide on the two spare 1 TB Samsung 990 NVMe drives.** Options: a RAID 1 mirror (about 930 GB usable) for Time Machine, for Plex metadata and transcoding, or split between them. Setting them up erases both drives, so check they're blank with `sudo wipefs -n` first.
- [ ] **Time Machine.** A ready-made share block is commented out at the end of `templates/smb.conf.tmpl`. Uncomment it, create the folder, set the size cap (about 1.5 to 2 times the Mac's used space), and re-run `05-samba.sh`.
- [ ] **Off-site copy.** RAID 1 protects against a dead drive, not against deleting something, ransomware, fire or theft. Back up anything irreplaceable somewhere else.
- [ ] **Optional:** an array created before these scripts reserves 5% (about 745 GB) for root. `sudo tune2fs -m 1 /dev/md0` cuts that to 1%. It's safe while mounted. New arrays from `01-raid.sh` already use `RESERVED_PCT`.

The RAID checks itself monthly (`mdcheck_start.timer`, first Sunday of the month).

## Plex

- [ ] **Remote Access** (streaming away from home): `sudo ufw allow 32400/tcp`, plus a router port forward or Plex's UPnP option (Settings → Remote Access).
- [ ] **Hardware transcoding** (needs Plex Pass): Settings → Transcoder → "Use hardware acceleration when available". The `plex` user is already in the `video` and `render` groups.
- [ ] **DLNA** for TVs without a Plex app: firewall rules for 1900/udp and 32469/tcp from the LAN.

## Desktop extras (Ubuntu Desktop only)

- [ ] **GNOME Remote Desktop:** to use it from the LAN, run `sudo ufw allow from <LAN subnet> to any port 3389 proto tcp`. Otherwise turn it off (Settings → System → Remote Desktop).
- [ ] **Rygel media sharing** duplicates Plex. Turn it off under Settings → Sharing → Media Sharing.
