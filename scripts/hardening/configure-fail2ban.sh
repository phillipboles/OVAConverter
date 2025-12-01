#!/bin/bash
# ========================================================================================
# Configure Fail2Ban for SSH and System Protection
# ========================================================================================
# CIS Benchmark Compliance: Provides intrusion detection and prevention
#
# This script:
#   - Installs fail2ban if not present
#   - Configures SSH jail with aggressive settings
#   - Enables protection against brute-force attacks
#   - Sets up email notifications (optional)
#   - Configures ban persistence across reboots
#
# ========================================================================================

set -euo pipefail

# Configuration
BAN_TIME="${BAN_TIME:-86400}"          # 24 hours (in seconds)
FIND_TIME="${FIND_TIME:-600}"          # 10 minutes
MAX_RETRY="${MAX_RETRY:-3}"            # 3 failed attempts
IGNORE_IPS="${IGNORE_IPS:-127.0.0.1/8 ::1}"  # Whitelist

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"
}

log "Starting Fail2Ban configuration..."

# Detect package manager
if command -v apt-get &>/dev/null; then
    PKG_MANAGER="apt"
elif command -v dnf &>/dev/null; then
    PKG_MANAGER="dnf"
elif command -v yum &>/dev/null; then
    PKG_MANAGER="yum"
else
    log "ERROR: Unsupported package manager"
    exit 1
fi

# Install fail2ban
log "Installing fail2ban..."
case $PKG_MANAGER in
    apt)
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y -qq fail2ban
        ;;
    dnf|yum)
        $PKG_MANAGER install -y -q epel-release 2>/dev/null || true
        $PKG_MANAGER install -y -q fail2ban fail2ban-systemd
        ;;
esac

# Create local configuration (overrides defaults without modifying package files)
log "Creating fail2ban local configuration..."

cat > /etc/fail2ban/jail.local << 'EOF'
# ========================================================================================
# Fail2Ban Local Configuration
# ========================================================================================
# This file overrides /etc/fail2ban/jail.conf
# Do not modify jail.conf directly - it will be overwritten on updates
# ========================================================================================

[DEFAULT]
# Ban duration (24 hours)
bantime = 86400

# Time window for counting failures (10 minutes)
findtime = 600

# Number of failures before ban
maxretry = 3

# Whitelist - never ban these IPs
ignoreip = 127.0.0.1/8 ::1

# Use systemd backend for log reading (modern systems)
backend = auto

# Ban action - use iptables multiport for efficiency
banaction = iptables-multiport
banaction_allports = iptables-allports

# Enable persistent bans across restarts
# Bans are stored in /var/lib/fail2ban/fail2ban.sqlite3
dbpurgeage = 86400

# ========================================================================================
# SSH Protection - Primary Jail
# ========================================================================================
[sshd]
enabled = true
port = ssh
filter = sshd
logpath = %(sshd_log)s
maxretry = 3
findtime = 600
bantime = 86400

# Aggressive mode - also catches pre-auth failures
mode = aggressive

# ========================================================================================
# SSH with DDoS Protection
# ========================================================================================
[sshd-ddos]
enabled = true
port = ssh
filter = sshd-ddos
logpath = %(sshd_log)s
maxretry = 6
findtime = 60
bantime = 3600

# ========================================================================================
# Recidive - Repeat Offenders
# ========================================================================================
# Ban repeat offenders for much longer
[recidive]
enabled = true
filter = recidive
logpath = /var/log/fail2ban.log
banaction = iptables-allports
bantime = 604800
findtime = 86400
maxretry = 3

# ========================================================================================
# PAM Generic Authentication Failures
# ========================================================================================
[pam-generic]
enabled = true
filter = pam-generic
logpath = %(syslog_authpriv)s
maxretry = 5
findtime = 600
bantime = 3600
EOF

# Update with environment variables if provided
if [ -n "${BAN_TIME:-}" ]; then
    sed -i "s/bantime = 86400/bantime = $BAN_TIME/" /etc/fail2ban/jail.local
fi

if [ -n "${FIND_TIME:-}" ]; then
    sed -i "s/findtime = 600/findtime = $FIND_TIME/" /etc/fail2ban/jail.local
fi

if [ -n "${MAX_RETRY:-}" ]; then
    sed -i "s/maxretry = 3/maxretry = $MAX_RETRY/" /etc/fail2ban/jail.local
fi

if [ -n "${IGNORE_IPS:-}" ]; then
    sed -i "s|ignoreip = 127.0.0.1/8 ::1|ignoreip = $IGNORE_IPS|" /etc/fail2ban/jail.local
fi

# Create custom filter for aggressive SSH detection
log "Creating custom SSH filter..."
cat > /etc/fail2ban/filter.d/sshd-aggressive.local << 'EOF'
# Aggressive SSH filter - catches more attack patterns
[Definition]
# Include the standard sshd filter
_daemon = sshd

# Additional failure patterns
failregex = ^%(__prefix_line)s[iI](?:llegal|nvalid) user .* from <HOST>.*$
            ^%(__prefix_line)sFailed \S+ for .* from <HOST>.*$
            ^%(__prefix_line)sConnection closed by <HOST>.*\[preauth\]$
            ^%(__prefix_line)sDisconnected from <HOST>.*\[preauth\]$
            ^%(__prefix_line)sReceived disconnect from <HOST>.*$
            ^%(__prefix_line)sUser .+ from <HOST> not allowed because.*$
            ^%(__prefix_line)sDid not receive identification string from <HOST>.*$
            ^%(__prefix_line)sBad protocol version identification.*from <HOST>.*$
            ^%(__prefix_line)sSSH: Server;Ltype: .+;Remote: <HOST>-\d+;.*$
            ^%(__prefix_line)sConnection reset by <HOST>.*\[preauth\]$

ignoreregex =
EOF

# Create DDoS filter if not exists
if [ ! -f /etc/fail2ban/filter.d/sshd-ddos.conf ]; then
    log "Creating SSH DDoS filter..."
    cat > /etc/fail2ban/filter.d/sshd-ddos.conf << 'EOF'
# Fail2Ban filter for SSH DDoS attacks
[Definition]
_daemon = sshd

failregex = ^%(__prefix_line)sDid not receive identification string from <HOST>.*$
            ^%(__prefix_line)sConnection reset by <HOST>.*$
            ^%(__prefix_line)sConnection closed by <HOST>.*$
            ^%(__prefix_line)sBad protocol version identification.*from <HOST>.*$

ignoreregex =
EOF
fi

# Ensure fail2ban log directory exists
mkdir -p /var/log
touch /var/log/fail2ban.log
chmod 640 /var/log/fail2ban.log

# Configure logrotate for fail2ban
log "Configuring log rotation..."
cat > /etc/logrotate.d/fail2ban << 'EOF'
/var/log/fail2ban.log {
    weekly
    rotate 4
    compress
    delaycompress
    missingok
    notifempty
    postrotate
        fail2ban-client flushlogs >/dev/null 2>&1 || true
    endscript
}
EOF

# Enable and start fail2ban
log "Enabling fail2ban service..."
systemctl enable fail2ban
systemctl restart fail2ban

# Wait for service to start
sleep 2

# Verify configuration
log "Verifying fail2ban configuration..."
if fail2ban-client status &>/dev/null; then
    log "Fail2ban is running"
    fail2ban-client status
    echo ""
    log "Active jails:"
    fail2ban-client status | grep "Jail list" || true
else
    log "WARNING: Fail2ban may not be running properly"
    systemctl status fail2ban --no-pager || true
fi

log "Fail2ban configuration complete!"
log ""
log "Configuration summary:"
log "  - Ban time: ${BAN_TIME}s ($(( BAN_TIME / 3600 )) hours)"
log "  - Find time: ${FIND_TIME}s"
log "  - Max retries: ${MAX_RETRY}"
log "  - Whitelisted: ${IGNORE_IPS}"
log ""
log "Useful commands:"
log "  - Check status:     fail2ban-client status"
log "  - Check SSH jail:   fail2ban-client status sshd"
log "  - Unban an IP:      fail2ban-client set sshd unbanip <IP>"
log "  - View banned IPs:  fail2ban-client get sshd banip"
