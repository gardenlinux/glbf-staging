#!/bin/sh
set -xe
# stop NetworkManager, to start with a common state
if [ "$(systemctl is-active NetworkManager.service)" = active ]; then
    systemctl stop NetworkManager.service
fi

# Make sure the system is ready before starting our tests
systemctl daemon-reload

# only relevant inside Debian/LXC
dpkg-vendor --is Debian || exit 0
if [ -d /dev/incus ] || [ -d /dev/lxd ]; then
    exit 0  # Tests work without quirks inside incus-lxc/LXD
fi

# disable ifupdown
rm -f /etc/network/interfaces
# enable systemd-networkd
systemctl unmask systemd-networkd.service
systemctl unmask systemd-networkd.socket
systemctl unmask systemd-networkd-wait-online.service
systemctl enable systemd-networkd.service
systemctl start systemd-networkd.service
# enable systemd-resolved
systemctl unmask systemd-resolved.service || true
systemctl enable systemd-resolved.service || true
systemctl restart systemd-resolved.service || echo "WARNING: Cannot restart systemd-resolved.service"
# enable systemd-udevd
mount -o remount,rw /sys
systemctl unmask systemd-udevd.service
systemctl start systemd-udevd.service
