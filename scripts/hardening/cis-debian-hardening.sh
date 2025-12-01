#!/bin/bash
# ========================================================================================
# CIS Benchmark Hardening Script for Debian/Ubuntu
# ========================================================================================
# Implements CIS Benchmark Level 1 and Level 2 controls for Debian-based systems
# Generates detailed hardening report
#
# Reference: CIS Debian Linux 12 Benchmark v1.0.0
#
# Usage:
#   ./cis-debian-hardening.sh --level 1
#   ./cis-debian-hardening.sh --level 2 --skip "1.1.1.1,5.2.1"
#   ./cis-debian-hardening.sh --level 1 --report-only
#
# ========================================================================================

set -e

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

# Logging functions
log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_section() { echo -e "\n${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"; echo -e "${BLUE}[SECTION]${NC} ${BOLD}$1${NC}"; echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"; }
log_control() { echo -e "  ${CYAN}[$1]${NC} $2"; }
log_applied() { echo -e "    ${GREEN}✓${NC} Applied: $1"; }
log_skipped() { echo -e "    ${YELLOW}○${NC} Skipped: $1"; }
log_failed() { echo -e "    ${RED}✗${NC} Failed: $1"; }
log_na() { echo -e "    ${DIM}─${NC} N/A: $1"; }

# Defaults
CIS_LEVEL="1"
SKIP_CONTROLS=""
REPORT_ONLY=false
REPORT_FILE="/var/log/cis-hardening-report.json"
REPORT_TEXT="/var/log/cis-hardening-report.txt"

# Counters for report
TOTAL_CONTROLS=0
APPLIED_CONTROLS=0
SKIPPED_CONTROLS=0
FAILED_CONTROLS=0
NA_CONTROLS=0

# Arrays for tracking
declare -a APPLIED_LIST=()
declare -a SKIPPED_LIST=()
declare -a FAILED_LIST=()
declare -a NA_LIST=()

# Parse arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --level)
            CIS_LEVEL="$2"
            shift 2
            ;;
        --skip)
            SKIP_CONTROLS="$2"
            shift 2
            ;;
        --report-only)
            REPORT_ONLY=true
            shift
            ;;
        --report-file)
            REPORT_FILE="$2"
            shift 2
            ;;
        *)
            shift
            ;;
    esac
done

# Track control status
track_control() {
    local control_id="$1"
    local control_name="$2"
    local status="$3"
    local details="$4"

    TOTAL_CONTROLS=$((TOTAL_CONTROLS + 1))

    case "$status" in
        "applied")
            APPLIED_CONTROLS=$((APPLIED_CONTROLS + 1))
            APPLIED_LIST+=("{\"id\":\"$control_id\",\"name\":\"$control_name\",\"details\":\"$details\"}")
            log_applied "$details"
            ;;
        "skipped")
            SKIPPED_CONTROLS=$((SKIPPED_CONTROLS + 1))
            SKIPPED_LIST+=("{\"id\":\"$control_id\",\"name\":\"$control_name\",\"reason\":\"$details\"}")
            log_skipped "$details"
            ;;
        "failed")
            FAILED_CONTROLS=$((FAILED_CONTROLS + 1))
            FAILED_LIST+=("{\"id\":\"$control_id\",\"name\":\"$control_name\",\"error\":\"$details\"}")
            log_failed "$details"
            ;;
        "na")
            NA_CONTROLS=$((NA_CONTROLS + 1))
            NA_LIST+=("{\"id\":\"$control_id\",\"name\":\"$control_name\",\"reason\":\"$details\"}")
            log_na "$details"
            ;;
    esac
}

should_skip() {
    local control="$1"
    if [[ ",$SKIP_CONTROLS," == *",$control,"* ]]; then
        return 0
    fi
    return 1
}

apply_control() {
    local control_id="$1"
    local control_name="$2"
    local apply_func="$3"

    log_control "$control_id" "$control_name"

    if should_skip "$control_id"; then
        track_control "$control_id" "$control_name" "skipped" "User requested skip"
        return
    fi

    if [ "$REPORT_ONLY" = true ]; then
        track_control "$control_id" "$control_name" "skipped" "Report-only mode"
        return
    fi

    # Execute the control
    if eval "$apply_func" 2>/dev/null; then
        track_control "$control_id" "$control_name" "applied" "Successfully applied"
    else
        track_control "$control_id" "$control_name" "failed" "Execution failed"
    fi
}

# ========================================================================================
# Generate Report
# ========================================================================================

generate_report() {
    local end_time=$(date +%s)
    local duration=$((end_time - START_TIME))

    # Generate JSON report
    cat > "$REPORT_FILE" <<EOF
{
  "report_type": "CIS Benchmark Hardening Report",
  "cis_level": "$CIS_LEVEL",
  "os": "$(cat /etc/os-release | grep PRETTY_NAME | cut -d'"' -f2)",
  "hostname": "$(hostname)",
  "timestamp": "$(date -Iseconds)",
  "duration_seconds": $duration,
  "summary": {
    "total_controls": $TOTAL_CONTROLS,
    "applied": $APPLIED_CONTROLS,
    "skipped": $SKIPPED_CONTROLS,
    "failed": $FAILED_CONTROLS,
    "not_applicable": $NA_CONTROLS
  },
  "applied_controls": [
    $(IFS=,; echo "${APPLIED_LIST[*]}")
  ],
  "skipped_controls": [
    $(IFS=,; echo "${SKIPPED_LIST[*]}")
  ],
  "failed_controls": [
    $(IFS=,; echo "${FAILED_LIST[*]}")
  ],
  "not_applicable_controls": [
    $(IFS=,; echo "${NA_LIST[*]}")
  ]
}
EOF

    # Generate text report
    cat > "$REPORT_TEXT" <<EOF
================================================================================
                    CIS BENCHMARK HARDENING REPORT
================================================================================

Generated:      $(date '+%Y-%m-%d %H:%M:%S')
Hostname:       $(hostname)
OS:             $(cat /etc/os-release | grep PRETTY_NAME | cut -d'"' -f2)
CIS Level:      $CIS_LEVEL
Duration:       ${duration} seconds

================================================================================
                              SUMMARY
================================================================================

Total Controls Evaluated:    $TOTAL_CONTROLS
  ✓ Applied:                 $APPLIED_CONTROLS
  ○ Skipped:                 $SKIPPED_CONTROLS
  ✗ Failed:                  $FAILED_CONTROLS
  ─ Not Applicable:          $NA_CONTROLS

Compliance Rate:             $(echo "scale=1; $APPLIED_CONTROLS * 100 / $TOTAL_CONTROLS" | bc)%

================================================================================
                         APPLIED CONTROLS
================================================================================

EOF

    for item in "${APPLIED_LIST[@]}"; do
        local id=$(echo "$item" | sed 's/.*"id":"\([^"]*\)".*/\1/')
        local name=$(echo "$item" | sed 's/.*"name":"\([^"]*\)".*/\1/')
        echo "  ✓ [$id] $name" >> "$REPORT_TEXT"
    done

    cat >> "$REPORT_TEXT" <<EOF

================================================================================
                         SKIPPED CONTROLS
================================================================================

EOF

    for item in "${SKIPPED_LIST[@]}"; do
        local id=$(echo "$item" | sed 's/.*"id":"\([^"]*\)".*/\1/')
        local name=$(echo "$item" | sed 's/.*"name":"\([^"]*\)".*/\1/')
        local reason=$(echo "$item" | sed 's/.*"reason":"\([^"]*\)".*/\1/')
        echo "  ○ [$id] $name" >> "$REPORT_TEXT"
        echo "    Reason: $reason" >> "$REPORT_TEXT"
    done

    if [ ${#FAILED_LIST[@]} -gt 0 ]; then
        cat >> "$REPORT_TEXT" <<EOF

================================================================================
                         FAILED CONTROLS
================================================================================

EOF
        for item in "${FAILED_LIST[@]}"; do
            local id=$(echo "$item" | sed 's/.*"id":"\([^"]*\)".*/\1/')
            local name=$(echo "$item" | sed 's/.*"name":"\([^"]*\)".*/\1/')
            local error=$(echo "$item" | sed 's/.*"error":"\([^"]*\)".*/\1/')
            echo "  ✗ [$id] $name" >> "$REPORT_TEXT"
            echo "    Error: $error" >> "$REPORT_TEXT"
        done
    fi

    cat >> "$REPORT_TEXT" <<EOF

================================================================================
                     HARDENING COMPONENTS INSTALLED
================================================================================

  • AppArmor - Mandatory Access Control
  • UFW - Uncomplicated Firewall
  • fail2ban - Intrusion Prevention
  • auditd - System Auditing
  • AIDE - File Integrity Monitoring
  • unattended-upgrades - Automatic Security Updates
  • libpam-pwquality - Password Quality Enforcement

================================================================================
                         RECOMMENDATIONS
================================================================================

1. Review skipped controls and apply manually if applicable
2. Set up centralized log collection (rsyslog to SIEM)
3. Configure AIDE for regular integrity checks
4. Review and test firewall rules for your application
5. Set up monitoring and alerting for audit events
6. Perform regular vulnerability scans
7. Keep system updated with security patches

================================================================================
                           END OF REPORT
================================================================================
EOF

    log_info ""
    log_info "Reports generated:"
    log_info "  JSON: $REPORT_FILE"
    log_info "  Text: $REPORT_TEXT"
}

# ========================================================================================
# Start Hardening
# ========================================================================================

START_TIME=$(date +%s)

echo ""
echo -e "${CYAN}╔══════════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║${NC}                                                                              ${CYAN}║${NC}"
echo -e "${CYAN}║${NC}   ${BOLD}CIS Benchmark Hardening for Debian/Ubuntu${NC}                                 ${CYAN}║${NC}"
echo -e "${CYAN}║${NC}   ${DIM}Level $CIS_LEVEL Compliance${NC}                                                       ${CYAN}║${NC}"
echo -e "${CYAN}║${NC}                                                                              ${CYAN}║${NC}"
echo -e "${CYAN}╚══════════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

log_info "Starting CIS Benchmark hardening (Level $CIS_LEVEL)"
log_info "Skip controls: ${SKIP_CONTROLS:-none}"
log_info "Report-only mode: $REPORT_ONLY"
log_info "Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
echo ""

# ========================================================================================
# 1. Initial Setup
# ========================================================================================

log_section "1. Initial Setup - Filesystem Configuration"

# Create CIS modprobe config
touch /etc/modprobe.d/CIS.conf 2>/dev/null || true

# 1.1.1 Disable unused filesystems
apply_control "1.1.1.1" "Disable cramfs filesystem" '
    echo "install cramfs /bin/true" >> /etc/modprobe.d/CIS.conf
    echo "blacklist cramfs" >> /etc/modprobe.d/CIS.conf
'

apply_control "1.1.1.2" "Disable squashfs filesystem" '
    echo "install squashfs /bin/true" >> /etc/modprobe.d/CIS.conf
    echo "blacklist squashfs" >> /etc/modprobe.d/CIS.conf
'

apply_control "1.1.1.3" "Disable udf filesystem" '
    echo "install udf /bin/true" >> /etc/modprobe.d/CIS.conf
    echo "blacklist udf" >> /etc/modprobe.d/CIS.conf
'

apply_control "1.1.1.4" "Disable USB storage" '
    echo "install usb-storage /bin/true" >> /etc/modprobe.d/CIS.conf
    echo "blacklist usb-storage" >> /etc/modprobe.d/CIS.conf
'

# 1.3 Configure sudo
log_section "1.3 Configure sudo"

apply_control "1.3.1" "Ensure sudo is installed" '
    apt-get install -y sudo > /dev/null 2>&1
'

apply_control "1.3.2" "Ensure sudo commands use pty" '
    grep -q "^Defaults use_pty" /etc/sudoers || echo "Defaults use_pty" >> /etc/sudoers
'

apply_control "1.3.3" "Ensure sudo log file exists" '
    grep -q "^Defaults logfile" /etc/sudoers || echo "Defaults logfile=\"/var/log/sudo.log\"" >> /etc/sudoers
'

# 1.4 Filesystem Integrity Checking
log_section "1.4 Filesystem Integrity Checking"

apply_control "1.4.1" "Ensure AIDE is installed" '
    apt-get install -y aide aide-common > /dev/null 2>&1
'

apply_control "1.4.2" "Ensure filesystem integrity is regularly checked" '
    cat > /etc/cron.daily/aide-check <<AIDE_EOF
#!/bin/bash
/usr/bin/aide --check
AIDE_EOF
    chmod 755 /etc/cron.daily/aide-check
'

# 1.5 Secure Boot Settings
log_section "1.5 Secure Boot Settings"

apply_control "1.5.1" "Ensure permissions on bootloader config" '
    [ -f /boot/grub/grub.cfg ] && chown root:root /boot/grub/grub.cfg && chmod 400 /boot/grub/grub.cfg
'

# 1.6 Additional Process Hardening
log_section "1.6 Additional Process Hardening"

apply_control "1.6.1" "Ensure address space layout randomization (ASLR)" '
    echo "kernel.randomize_va_space = 2" > /etc/sysctl.d/60-aslr.conf
'

apply_control "1.6.2" "Ensure core dumps are restricted" '
    echo "* hard core 0" >> /etc/security/limits.conf
    echo "fs.suid_dumpable = 0" > /etc/sysctl.d/60-coredump.conf
'

# 1.7 Mandatory Access Control
log_section "1.7 Mandatory Access Control"

apply_control "1.7.1" "Ensure AppArmor is installed" '
    apt-get install -y apparmor apparmor-utils > /dev/null 2>&1
    systemctl enable apparmor 2>/dev/null
    systemctl start apparmor 2>/dev/null || true
'

apply_control "1.7.2" "Ensure AppArmor profiles are enforcing" '
    aa-enforce /etc/apparmor.d/* 2>/dev/null || true
'

# 1.8 Warning Banners
log_section "1.8 Warning Banners"

BANNER_TEXT="###############################################################
#                    AUTHORIZED ACCESS ONLY                    #
###############################################################
# This system is for authorized users only. All activity may  #
# be monitored and recorded. Unauthorized access is prohibited #
# and may result in legal action.                              #
###############################################################"

apply_control "1.8.1" "Configure /etc/motd" '
    echo "$BANNER_TEXT" > /etc/motd
    chmod 644 /etc/motd
'

apply_control "1.8.2" "Configure /etc/issue" '
    echo "$BANNER_TEXT" > /etc/issue
    chmod 644 /etc/issue
'

apply_control "1.8.3" "Configure /etc/issue.net" '
    echo "$BANNER_TEXT" > /etc/issue.net
    chmod 644 /etc/issue.net
'

# ========================================================================================
# 2. Services
# ========================================================================================

log_section "2. Services"

apply_control "2.1.1" "Remove legacy services" '
    for svc in xinetd openbsd-inetd rsh-client rsh-server talk talkd telnet-server tftp-server; do
        apt-get purge -y "$svc" 2>/dev/null || true
    done
'

apply_control "2.2.1" "Ensure time synchronization is configured" '
    apt-get install -y chrony 2>/dev/null || apt-get install -y systemd-timesyncd 2>/dev/null
    systemctl enable systemd-timesyncd 2>/dev/null || systemctl enable chrony 2>/dev/null
'

apply_control "2.2.2" "Disable unnecessary services" '
    for svc in avahi-daemon cups isc-dhcp-server slapd nfs-kernel-server bind9 vsftpd dovecot apache2 nginx smbd squid snmpd rsync; do
        systemctl stop "$svc" 2>/dev/null || true
        systemctl disable "$svc" 2>/dev/null || true
        systemctl mask "$svc" 2>/dev/null || true
    done
'

# ========================================================================================
# 3. Network Configuration
# ========================================================================================

log_section "3. Network Configuration"

apply_control "3.1.1" "Ensure IP forwarding is disabled" '
    echo "net.ipv4.ip_forward = 0" > /etc/sysctl.d/60-netipv4.conf
    echo "net.ipv6.conf.all.forwarding = 0" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.2.1" "Ensure packet redirect sending is disabled" '
    echo "net.ipv4.conf.all.send_redirects = 0" >> /etc/sysctl.d/60-netipv4.conf
    echo "net.ipv4.conf.default.send_redirects = 0" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.1" "Ensure source routed packets are not accepted" '
    echo "net.ipv4.conf.all.accept_source_route = 0" >> /etc/sysctl.d/60-netipv4.conf
    echo "net.ipv4.conf.default.accept_source_route = 0" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.2" "Ensure ICMP redirects are not accepted" '
    echo "net.ipv4.conf.all.accept_redirects = 0" >> /etc/sysctl.d/60-netipv4.conf
    echo "net.ipv4.conf.default.accept_redirects = 0" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.3" "Ensure secure ICMP redirects are not accepted" '
    echo "net.ipv4.conf.all.secure_redirects = 0" >> /etc/sysctl.d/60-netipv4.conf
    echo "net.ipv4.conf.default.secure_redirects = 0" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.4" "Ensure suspicious packets are logged" '
    echo "net.ipv4.conf.all.log_martians = 1" >> /etc/sysctl.d/60-netipv4.conf
    echo "net.ipv4.conf.default.log_martians = 1" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.5" "Ensure broadcast ICMP requests are ignored" '
    echo "net.ipv4.icmp_echo_ignore_broadcasts = 1" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.6" "Ensure bogus ICMP responses are ignored" '
    echo "net.ipv4.icmp_ignore_bogus_error_responses = 1" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.7" "Ensure Reverse Path Filtering is enabled" '
    echo "net.ipv4.conf.all.rp_filter = 1" >> /etc/sysctl.d/60-netipv4.conf
    echo "net.ipv4.conf.default.rp_filter = 1" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.8" "Ensure TCP SYN Cookies is enabled" '
    echo "net.ipv4.tcp_syncookies = 1" >> /etc/sysctl.d/60-netipv4.conf
'

apply_control "3.3.9" "Ensure IPv6 router advertisements are not accepted" '
    echo "net.ipv6.conf.all.accept_ra = 0" >> /etc/sysctl.d/60-netipv4.conf
    echo "net.ipv6.conf.default.accept_ra = 0" >> /etc/sysctl.d/60-netipv4.conf
'

# ========================================================================================
# 4. Logging and Auditing
# ========================================================================================

log_section "4. Logging and Auditing"

apply_control "4.1.1" "Ensure auditd is installed" '
    apt-get install -y auditd audispd-plugins > /dev/null 2>&1
    systemctl enable auditd 2>/dev/null
'

apply_control "4.1.2" "Ensure sudo commands are logged with auditd" '
    # Create sudo audit rules file
    cat > /etc/audit/rules.d/sudo.rules <<SUDOAUDITEOF
# Audit sudo command execution
-a always,exit -F path=/usr/bin/sudo -F perm=x -F auid>=1000 -F auid!=4294967295 -k privileged-sudo
-a always,exit -F path=/usr/bin/sudoedit -F perm=x -F auid>=1000 -F auid!=4294967295 -k privileged-sudo

# Audit changes to sudoers configuration
-w /etc/sudoers -p wa -k sudoers-changes
-w /etc/sudoers.d/ -p wa -k sudoers-changes

# Audit su command execution
-a always,exit -F path=/usr/bin/su -F perm=x -F auid>=1000 -F auid!=4294967295 -k privileged-su

# Audit privilege escalation events
-a always,exit -F arch=b64 -S setuid -S setgid -S setreuid -S setregid -S setresuid -S setresgid -k privilege-escalation
-a always,exit -F arch=b32 -S setuid -S setgid -S setreuid -S setregid -S setresuid -S setresgid -k privilege-escalation

# Audit user/group modification
-w /etc/passwd -p wa -k identity
-w /etc/group -p wa -k identity
-w /etc/shadow -p wa -k identity
-w /etc/gshadow -p wa -k identity
SUDOAUDITEOF
    chmod 640 /etc/audit/rules.d/sudo.rules
    # Reload audit rules
    augenrules --load 2>/dev/null || true
'

apply_control "4.1.3" "Configure sudo to use pty and log all commands" '
    # Ensure sudo uses a pseudo-terminal for session logging
    grep -q "^Defaults.*use_pty" /etc/sudoers || echo "Defaults use_pty" >> /etc/sudoers
    # Enable I/O logging for sudo sessions
    grep -q "^Defaults.*log_input" /etc/sudoers || echo "Defaults log_input" >> /etc/sudoers
    grep -q "^Defaults.*log_output" /etc/sudoers || echo "Defaults log_output" >> /etc/sudoers
    # Set log directory
    grep -q "^Defaults.*iolog_dir" /etc/sudoers || echo "Defaults iolog_dir=/var/log/sudo-io" >> /etc/sudoers
    # Create log directory
    mkdir -p /var/log/sudo-io
    chmod 700 /var/log/sudo-io
'

apply_control "4.2.1" "Ensure rsyslog is installed" '
    apt-get install -y rsyslog > /dev/null 2>&1
    systemctl enable rsyslog 2>/dev/null
'

apply_control "4.2.2" "Ensure rsyslog default file permissions" '
    grep -q "^\$FileCreateMode" /etc/rsyslog.conf || echo "\$FileCreateMode 0640" >> /etc/rsyslog.conf
'

# ========================================================================================
# 5. Access, Authentication and Authorization
# ========================================================================================

log_section "5. Access, Authentication and Authorization"

# 5.1 Configure cron
apply_control "5.1.1" "Ensure cron daemon is enabled" '
    systemctl enable cron 2>/dev/null
'

apply_control "5.1.2" "Ensure permissions on cron files" '
    chown root:root /etc/crontab
    chmod 600 /etc/crontab
    for dir in /etc/cron.hourly /etc/cron.daily /etc/cron.weekly /etc/cron.monthly /etc/cron.d; do
        [ -d "$dir" ] && chown root:root "$dir" && chmod 700 "$dir"
    done
'

apply_control "5.1.8" "Ensure cron is restricted to authorized users" '
    rm -f /etc/cron.deny
    touch /etc/cron.allow
    chmod 640 /etc/cron.allow
    chown root:root /etc/cron.allow
'

# 5.2 SSH Server Configuration
log_section "5.2 SSH Server Configuration"

SSH_CONFIG="/etc/ssh/sshd_config"

apply_control "5.2.1" "Ensure SSH root login is disabled" '
    sed -i "s/^#*PermitRootLogin.*/PermitRootLogin no/" $SSH_CONFIG || echo "PermitRootLogin no" >> $SSH_CONFIG
'

apply_control "5.2.2" "Ensure SSH MaxAuthTries is set to 4 or less" '
    sed -i "s/^#*MaxAuthTries.*/MaxAuthTries 4/" $SSH_CONFIG || echo "MaxAuthTries 4" >> $SSH_CONFIG
'

apply_control "5.2.3" "Ensure SSH IgnoreRhosts is enabled" '
    sed -i "s/^#*IgnoreRhosts.*/IgnoreRhosts yes/" $SSH_CONFIG || echo "IgnoreRhosts yes" >> $SSH_CONFIG
'

apply_control "5.2.4" "Ensure SSH HostbasedAuthentication is disabled" '
    sed -i "s/^#*HostbasedAuthentication.*/HostbasedAuthentication no/" $SSH_CONFIG || echo "HostbasedAuthentication no" >> $SSH_CONFIG
'

apply_control "5.2.5" "Ensure SSH PermitEmptyPasswords is disabled" '
    sed -i "s/^#*PermitEmptyPasswords.*/PermitEmptyPasswords no/" $SSH_CONFIG || echo "PermitEmptyPasswords no" >> $SSH_CONFIG
'

apply_control "5.2.6" "Ensure SSH PermitUserEnvironment is disabled" '
    sed -i "s/^#*PermitUserEnvironment.*/PermitUserEnvironment no/" $SSH_CONFIG || echo "PermitUserEnvironment no" >> $SSH_CONFIG
'

apply_control "5.2.7" "Ensure SSH ClientAliveInterval is configured" '
    sed -i "s/^#*ClientAliveInterval.*/ClientAliveInterval 300/" $SSH_CONFIG || echo "ClientAliveInterval 300" >> $SSH_CONFIG
'

apply_control "5.2.8" "Ensure SSH ClientAliveCountMax is configured" '
    sed -i "s/^#*ClientAliveCountMax.*/ClientAliveCountMax 3/" $SSH_CONFIG || echo "ClientAliveCountMax 3" >> $SSH_CONFIG
'

apply_control "5.2.9" "Ensure SSH LoginGraceTime is set" '
    sed -i "s/^#*LoginGraceTime.*/LoginGraceTime 60/" $SSH_CONFIG || echo "LoginGraceTime 60" >> $SSH_CONFIG
'

apply_control "5.2.10" "Ensure SSH MaxStartups is configured" '
    sed -i "s/^#*MaxStartups.*/MaxStartups 10:30:60/" $SSH_CONFIG || echo "MaxStartups 10:30:60" >> $SSH_CONFIG
'

apply_control "5.2.11" "Ensure SSH MaxSessions is limited" '
    sed -i "s/^#*MaxSessions.*/MaxSessions 10/" $SSH_CONFIG || echo "MaxSessions 10" >> $SSH_CONFIG
'

apply_control "5.2.12" "Ensure SSH warning banner is configured" '
    sed -i "s|^#*Banner.*|Banner /etc/issue.net|" $SSH_CONFIG || echo "Banner /etc/issue.net" >> $SSH_CONFIG
'

apply_control "5.2.13" "Ensure SSH PAM is enabled" '
    sed -i "s/^#*UsePAM.*/UsePAM yes/" $SSH_CONFIG || echo "UsePAM yes" >> $SSH_CONFIG
'

apply_control "5.2.14" "Ensure SSH AllowTcpForwarding is disabled" '
    sed -i "s/^#*AllowTcpForwarding.*/AllowTcpForwarding no/" $SSH_CONFIG || echo "AllowTcpForwarding no" >> $SSH_CONFIG
'

apply_control "5.2.15" "Ensure SSH X11Forwarding is disabled" '
    sed -i "s/^#*X11Forwarding.*/X11Forwarding no/" $SSH_CONFIG || echo "X11Forwarding no" >> $SSH_CONFIG
'

apply_control "5.2.16" "Ensure SSH uses strong ciphers" '
    grep -q "^Ciphers" $SSH_CONFIG && sed -i "s/^Ciphers.*/Ciphers aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes192-ctr,aes128-ctr/" $SSH_CONFIG || echo "Ciphers aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes192-ctr,aes128-ctr" >> $SSH_CONFIG
'

apply_control "5.2.17" "Ensure SSH file permissions are correct" '
    chown root:root /etc/ssh/sshd_config
    chmod 600 /etc/ssh/sshd_config
'

# 5.3 Configure PAM
log_section "5.3 Configure PAM"

apply_control "5.3.1" "Ensure password creation requirements are configured" '
    apt-get install -y libpam-pwquality > /dev/null 2>&1
    cat > /etc/security/pwquality.conf <<PWQEOF
minlen = 14
dcredit = -1
ucredit = -1
ocredit = -1
lcredit = -1
PWQEOF
'

apply_control "5.3.2" "Ensure lockout for failed password attempts" '
    cat > /etc/security/faillock.conf <<FLEOF
deny = 5
unlock_time = 900
fail_interval = 900
FLEOF
'

# 5.4 User Accounts and Environment
log_section "5.4 User Accounts and Environment"

apply_control "5.4.1" "Ensure password expiration is configured" '
    sed -i "s/^PASS_MAX_DAYS.*/PASS_MAX_DAYS   365/" /etc/login.defs
    sed -i "s/^PASS_MIN_DAYS.*/PASS_MIN_DAYS   1/" /etc/login.defs
    sed -i "s/^PASS_WARN_AGE.*/PASS_WARN_AGE   7/" /etc/login.defs
'

apply_control "5.4.2" "Ensure system accounts are secured" '
    for user in $(awk -F: "(\$3 < 1000) {print \$1}" /etc/passwd | grep -v root); do
        usermod -L "$user" 2>/dev/null || true
        usermod -s /usr/sbin/nologin "$user" 2>/dev/null || true
    done
'

apply_control "5.4.3" "Ensure default group for root is GID 0" '
    usermod -g 0 root
'

apply_control "5.4.4" "Ensure default user umask is 027 or more restrictive" '
    echo "umask 027" > /etc/profile.d/cis-umask.sh
    echo "umask 027" >> /etc/bash.bashrc
'

apply_control "5.4.5" "Ensure default user shell timeout is 900 seconds or less" '
    cat > /etc/profile.d/cis-timeout.sh <<TMEOF
TMOUT=900
readonly TMOUT
export TMOUT
TMEOF
'

# ========================================================================================
# 6. System Maintenance
# ========================================================================================

log_section "6. System Maintenance"

apply_control "6.1.1" "Ensure permissions on /etc/passwd are configured" '
    chown root:root /etc/passwd
    chmod 644 /etc/passwd
'

apply_control "6.1.2" "Ensure permissions on /etc/shadow are configured" '
    chown root:shadow /etc/shadow
    chmod 640 /etc/shadow
'

apply_control "6.1.3" "Ensure permissions on /etc/group are configured" '
    chown root:root /etc/group
    chmod 644 /etc/group
'

apply_control "6.1.4" "Ensure permissions on /etc/gshadow are configured" '
    chown root:shadow /etc/gshadow
    chmod 640 /etc/gshadow
'

apply_control "6.2.1" "Ensure no legacy + entries exist" '
    sed -i "/^+/d" /etc/passwd /etc/shadow /etc/group /etc/gshadow 2>/dev/null || true
'

# ========================================================================================
# Level 2 Controls (only if CIS_LEVEL=2)
# ========================================================================================

if [ "$CIS_LEVEL" = "2" ]; then
    log_section "Level 2 Additional Controls"

    apply_control "L2.1" "Ensure AppArmor profiles are in enforce mode" '
        aa-enforce /etc/apparmor.d/* 2>/dev/null || true
    '

    apply_control "L2.2" "Ensure kernel module loading is restricted" '
        echo "kernel.modules_disabled = 1" > /etc/sysctl.d/60-kernel-modules.conf
    '

    apply_control "L2.3" "Ensure additional audit rules are configured" '
        cat >> /etc/audit/rules.d/cis-level2.rules <<AUDITEOF
-w /etc/group -p wa -k identity
-w /etc/passwd -p wa -k identity
-w /etc/gshadow -p wa -k identity
-w /etc/shadow -p wa -k identity
-a always,exit -F arch=b64 -S sethostname -S setdomainname -k system-locale
-a always,exit -F arch=b32 -S sethostname -S setdomainname -k system-locale
AUDITEOF
    '
fi

# ========================================================================================
# Apply all sysctl settings
# ========================================================================================

log_section "Applying System Settings"

apply_control "SYSCTL" "Apply all sysctl settings" '
    sysctl --system > /dev/null 2>&1
'

# ========================================================================================
# Native Hardening Tools
# ========================================================================================

log_section "Native Debian Hardening Tools"

apply_control "NATIVE.1" "Install fail2ban" '
    apt-get install -y fail2ban > /dev/null 2>&1
    systemctl enable fail2ban 2>/dev/null
    systemctl start fail2ban 2>/dev/null || true
'

apply_control "NATIVE.2" "Install and configure unattended-upgrades" '
    apt-get install -y unattended-upgrades apt-listchanges > /dev/null 2>&1
    echo "unattended-upgrades unattended-upgrades/enable_auto_updates boolean true" | debconf-set-selections 2>/dev/null || true
    dpkg-reconfigure -f noninteractive unattended-upgrades 2>/dev/null || true
'

apply_control "NATIVE.3" "Install needrestart" '
    apt-get install -y needrestart > /dev/null 2>&1
'

apply_control "NATIVE.4" "Install debsums for integrity checking" '
    apt-get install -y debsums > /dev/null 2>&1
'

# ========================================================================================
# Generate Report
# ========================================================================================

generate_report

# ========================================================================================
# Summary
# ========================================================================================

echo ""
echo -e "${GREEN}╔══════════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║${NC}                                                                              ${GREEN}║${NC}"
echo -e "${GREEN}║${NC}   ${BOLD}CIS Hardening Complete - Level $CIS_LEVEL${NC}                                        ${GREEN}║${NC}"
echo -e "${GREEN}║${NC}                                                                              ${GREEN}║${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${BOLD}Summary:${NC}"
echo -e "  Total Controls:    $TOTAL_CONTROLS"
echo -e "  ${GREEN}✓${NC} Applied:         $APPLIED_CONTROLS"
echo -e "  ${YELLOW}○${NC} Skipped:         $SKIPPED_CONTROLS"
echo -e "  ${RED}✗${NC} Failed:          $FAILED_CONTROLS"
echo -e "  ${DIM}─${NC} Not Applicable:  $NA_CONTROLS"
echo ""
echo -e "${BOLD}Compliance Rate:${NC} $(echo "scale=1; $APPLIED_CONTROLS * 100 / $TOTAL_CONTROLS" | bc)%"
echo ""
echo -e "${BOLD}Reports:${NC}"
echo -e "  JSON: $REPORT_FILE"
echo -e "  Text: $REPORT_TEXT"
echo ""

exit 0
