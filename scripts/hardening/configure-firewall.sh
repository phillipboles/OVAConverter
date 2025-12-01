#!/bin/bash
# ========================================================================================
# UFW Firewall Configuration Script
# ========================================================================================
# Configures UFW with secure defaults per CIS Benchmark
#
# ========================================================================================

set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[FIREWALL]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[FIREWALL]${NC} $1"; }

log_info "Configuring UFW firewall..."

# Install UFW if not present
apt-get install -y ufw

# Reset UFW to defaults
ufw --force reset

# Set default policies - deny all incoming, allow outgoing
log_info "Setting default policies..."
ufw default deny incoming
ufw default allow outgoing
ufw default deny routed

# Allow SSH (essential for cloud instances)
log_info "Allowing SSH (port 22)..."
ufw allow 22/tcp comment 'SSH'

# Allow HTTP/HTTPS if needed (commonly required)
# Uncomment if web server is running:
# ufw allow 80/tcp comment 'HTTP'
# ufw allow 443/tcp comment 'HTTPS'

# Rate limiting for SSH to prevent brute force
log_info "Enabling rate limiting for SSH..."
ufw limit ssh comment 'SSH rate limit'

# Enable logging
log_info "Enabling firewall logging..."
ufw logging on
ufw logging medium

# Configure IPv6
log_info "Configuring IPv6..."
sed -i 's/IPV6=.*/IPV6=yes/' /etc/default/ufw

# Enable UFW
log_info "Enabling UFW..."
ufw --force enable

# Show status
log_info "Firewall configuration complete:"
ufw status verbose

# Additional iptables hardening via UFW
log_info "Applying additional iptables rules..."

# Create before.rules additions for additional hardening
cat >> /etc/ufw/before.rules <<'EOF'

# CIS Additional Hardening Rules
# Block null packets
-A ufw-before-input -p tcp --tcp-flags ALL NONE -j DROP

# Block syn-flood attacks
-A ufw-before-input -p tcp ! --syn -m state --state NEW -j DROP

# Block XMAS packets
-A ufw-before-input -p tcp --tcp-flags ALL ALL -j DROP

# Block fragment packets
-A ufw-before-input -f -j DROP

EOF

# Reload UFW to apply before.rules changes
ufw reload

log_info "UFW firewall configuration complete"
log_info ""
log_info "Default rules applied:"
log_info "  - Default deny incoming"
log_info "  - Default allow outgoing"
log_info "  - SSH (22/tcp) allowed with rate limiting"
log_info "  - Logging enabled (medium level)"
log_info ""
log_warn "Add additional rules as needed:"
log_warn "  ufw allow <port>/tcp"
log_warn "  ufw allow from <ip> to any port <port>"
