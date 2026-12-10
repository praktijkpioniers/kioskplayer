#!/bin/sh
# fons-lab: make a fresh Debian 12 VM look like a museum player (user fons, X11 + openbox,
# kioskplayer started at login from ~/kioskplayer/run.sh). Runs as root inside the VM.
# The VM (borg, VirtualBox 7.2): Debian 12.15 netinst, unattended install as user fons, 2 cpu,
# 2 GB, 20 GB, NAT (ssh 127.0.0.1:2223, web 127.0.0.1:8090 on borg only), audio to null,
# 3D acceleration ON (without it mpv gets llvmpipe, refuses it, falls back to KMS: black screen).
# Its config.json needs "mpv_profile": "" (Debian 12 has mpv 0.35; the "fast" profile is 0.36+).
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends \
    xserver-xorg xinit openbox lightdm lightdm-gtk-greeter x11-xserver-utils \
    mpv python3 python3-pil git alsa-utils fonts-dejavu-core sudo openssh-server ca-certificates curl
usermod -aG input,sudo,video,audio fons          # input: USB tag readers (as on the fons players)

# log in as fons straight into openbox, as the museum players do
groupadd -f autologin
usermod -aG autologin fons
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/50-fons-autologin.conf <<'EOF'
[Seat:*]
autologin-user=fons
autologin-session=openbox
xserver-command=X -s 0 -dpms
EOF
systemctl set-default graphical.target
# VirtualBox's unattended template installs a desktop with gdm3: lightdm is the login manager here
echo /usr/sbin/lightdm > /etc/X11/default-display-manager
echo "lightdm shared/default-x-display-manager select lightdm" | debconf-set-selections
if systemctl list-unit-files gdm3.service >/dev/null 2>&1; then systemctl disable gdm3 2>/dev/null || true; fi
systemctl enable lightdm 2>/dev/null || ln -sf /lib/systemd/system/lightdm.service /etc/systemd/system/display-manager.service

# openbox autostart: the player (output in the journal, as on the players: journalctl -t kioskplayer)
install -d -o fons -g fons /home/fons/.config /home/fons/.config/openbox /home/fons/Videos
cat > /home/fons/.config/openbox/autostart <<'EOF'
xset s off -dpms
[ -x /home/fons/kioskplayer/run.sh ] && (cd /home/fons/kioskplayer && ./run.sh 2>&1 | systemd-cat -t kioskplayer) &
EOF
chown fons:fons /home/fons/.config/openbox/autostart

# the code: GitHub (public), the branch the museum runs; test branches get pushed in over ssh
if [ ! -d /home/fons/kioskplayer/.git ]; then
    sudo -u fons git clone -q -b season-theming https://github.com/praktijkpioniers/kioskplayer.git /home/fons/kioskplayer
fi
sudo -u fons git -C /home/fons/kioskplayer config receive.denyCurrentBranch updateInstead
echo "fons-lab setup done"
