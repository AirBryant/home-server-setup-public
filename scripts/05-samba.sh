#!/bin/bash
# Step 5: Samba file shares + network discovery (wsdd for Windows, Avahi for Mac).
# Replaces /etc/samba/smb.conf with templates/smb.conf.tmpl (old one is backed up). No files on the array are touched.
source "$(dirname "$0")/lib.sh"
need_root
require_mounted_array

say "Installing Samba, wsdd, Avahi"
apt-get install -y samba wsdd avahi-daemon

say "Writing smb.conf"
render "$REPO_DIR/templates/smb.conf.tmpl" > /tmp/smb.conf.new
testparm -s /tmp/smb.conf.new >/dev/null || die "rendered smb.conf has errors"
backup /etc/samba/smb.conf
install -o root -g root -m 0644 /tmp/smb.conf.new /etc/samba/smb.conf; rm -f /tmp/smb.conf.new

say "Samba login for $ADMIN_USER"
if pdbedit -L 2>/dev/null | grep -q "^$ADMIN_USER:"; then
  echo "$ADMIN_USER already has a Samba password (change it with: sudo smbpasswd $ADMIN_USER)"
else
  echo "Set the password Windows/Mac will use to log in to the shares:"
  smbpasswd -a "$ADMIN_USER"
fi

systemctl enable smbd; systemctl restart smbd
systemctl disable --now nmbd 2>/dev/null || true   # NetBIOS; not needed (disabled in smb.conf)

say "Windows discovery (wsdd); the Ubuntu package ships no service file, so we add one"
render "$REPO_DIR/templates/wsdd.service.tmpl" > /etc/systemd/system/wsdd.service
systemctl daemon-reload
systemctl enable --now wsdd avahi-daemon

say "Result"; systemctl is-active smbd wsdd avahi-daemon
testparm -s 2>/dev/null | grep '^\['
cat <<MSG

Test:  Windows -> File Explorer address bar: \\\\$SERVER_NAME
       Mac     -> Finder, Cmd-K: smb://$SERVER_NAME.local
Log in as $ADMIN_USER with the Samba password.
MSG
