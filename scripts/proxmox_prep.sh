#!/bin/bash
set -e

echo "[+] Starting Debian hardening..."

########################################
# System Update
########################################
echo "[+] Updating system packages..."
apt-get update -y
apt-get upgrade -y

########################################
# Install security + required packages
########################################
echo "[+] Installing security tools and cloud-init..."
apt-get install -y \
    unattended-upgrades \
    fail2ban \
    auditd \
    ufw \
    cloud-init \
    vim \
    curl \
    wget \
    openssh-server

systemctl enable ssh
systemctl start ssh

########################################
# Enable automatic security updates
########################################
echo "[+] Enabling unattended security upgrades..."
cat <<EOF >/etc/apt/apt.conf.d/20auto-upgrades
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

########################################
# SSH Hardening + Armor Banner
########################################
echo "[+] Hardening SSH and installing Armor banner..."

# SSH banner file
cat <<'EOF' >/etc/issue.net
************************************************************
*                  NOTICE FROM ARMOR, INC                 *
************************************************************
This computer system is the property of Armor, Inc.

Unauthorized access is strictly prohibited. All activity
is monitored and logged. Use of this system indicates
consent to security monitoring and review.

If you are not an authorized user, disconnect immediately.
************************************************************
EOF

# Enable banner
sed -i 's/^#\?Banner.*/Banner \/etc\/issue.net/' /etc/ssh/sshd_config

# Allow root SSH login
sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config

# Disable password login (key-based only)
sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config

# Disable unused / insecure SSH features
sed -i 's/^#\?X11Forwarding.*/X11Forwarding no/' /etc/ssh/sshd_config
sed -i 's/^#\?UseDNS.*/UseDNS no/' /etc/ssh/sshd_config

systemctl restart ssh

########################################
# Disable GUI / Force CLI Login Only
########################################
echo "[+] Disabling GUI and forcing CLI-only login..."

systemctl disable --now gdm3 2>/dev/null || true
systemctl disable --now lightdm 2>/dev/null || true
systemctl disable --now sddm 2>/dev/null || true
systemctl disable --now lxdm 2>/dev/null || true

systemctl set-default multi-user.target

########################################
# Firewall
########################################
echo "[+] Configuring UFW firewall..."
ufw default deny incoming
ufw default allow outgoing
ufw allow ssh
ufw --force enable

########################################
# Sysctl Hardening
########################################
echo "[+] Applying sysctl kernel protections..."
cat <<EOF >/etc/sysctl.d/99-security.conf
kernel.kptr_restrict = 2
kernel.randomize_va_space = 2
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv6.conf.all.send_redirects = 0
EOF

sysctl --system

########################################
# Fail2ban
########################################
echo "[+] Configuring Fail2ban..."
cat <<EOF >/etc/fail2ban/jail.local
[sshd]
enabled = true
port = ssh
logpath = /var/log/auth.log
maxretry = 5
EOF

systemctl restart fail2ban

########################################
# Auditd
########################################
echo "[+] Ensuring auditd is enabled..."
systemctl enable auditd
systemctl start auditd

########################################
# Permissions
########################################
echo "[+] Locking down permissions..."
chmod 700 /root
chmod 600 /etc/ssh/sshd_config

echo "[+] Debian hardening complete!"
