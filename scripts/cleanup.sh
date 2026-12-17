#!/usr/bin/env bash
# Last step inside the build server, as root. Removes everything that must be
# unique per server, or must not ship in an image. Every server started from
# the image then gets its own SSH host keys and machine ID on first boot.
set -euo pipefail

echo "==> Removing unused packages and the apt cache"
apt-get -y autoremove --purge
apt-get clean
rm -rf /var/lib/apt/lists/*

echo "==> Resetting cloud-init, so it treats the next boot as a new server"
cloud-init clean --logs

echo "==> Removing SSH host keys (cloud-init creates new ones on first boot)"
rm -f /etc/ssh/ssh_host_*

echo "==> Removing the build's SSH key (cloud-init adds the server's own key)"
rm -f /root/.ssh/authorized_keys
find /home -path '*/.ssh/authorized_keys' -delete

echo "==> Resetting the machine ID (systemd creates a new one on first boot)"
truncate -s 0 /etc/machine-id
rm -f /var/lib/dbus/machine-id
ln -s /etc/machine-id /var/lib/dbus/machine-id

echo "==> Clearing logs and shell history"
journalctl --rotate
journalctl --vacuum-time=1s
find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
find /var/log -type f -exec truncate -s 0 {} +
rm -f /root/.bash_history /home/*/.bash_history

echo "==> Removing build tools and temporary files"
rm -rf /tmp/* /var/tmp/*

sync
