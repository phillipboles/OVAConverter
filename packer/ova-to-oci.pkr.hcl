# ========================================================================================
# OVA to OCI Custom Image Converter with CIS Hardening
# ========================================================================================
# Converts OVA files to hardened OCI custom images using Packer
#
# Prerequisites:
#   - Packer 1.9+ with oracle-oci plugin
#   - qemu-img (for OVA conversion)
#   - OCI CLI configured or credentials provided
#
# Usage:
#   ./convert-ova.sh <path-to-ova> [options]
#
# ========================================================================================

packer {
  required_version = ">= 1.9.0"

  required_plugins {
    oracle = {
      source  = "github.com/hashicorp/oracle"
      version = ">= 1.0.0"
    }
  }
}

# ========================================================================================
# Variables
# ========================================================================================

# OCI Authentication - Config File
variable "oci_config_file" {
  type        = string
  default     = "~/.oci/config"
  description = "Path to OCI config file"
}

variable "oci_profile" {
  type        = string
  default     = "DEFAULT"
  description = "OCI config profile name"
}

# OCI Authentication - Direct Credentials (override config file)
variable "oci_tenancy_ocid" {
  type        = string
  default     = ""
  description = "OCI tenancy OCID (overrides config file)"
}

variable "oci_user_ocid" {
  type        = string
  default     = ""
  description = "OCI user OCID (overrides config file)"
}

variable "oci_fingerprint" {
  type        = string
  default     = ""
  description = "OCI API key fingerprint (overrides config file)"
}

variable "oci_key_file" {
  type        = string
  default     = ""
  description = "Path to OCI API private key (overrides config file)"
}

# OCI Target Configuration
variable "oci_region" {
  type        = string
  description = "OCI region for the image"
}

variable "oci_compartment_ocid" {
  type        = string
  description = "Compartment OCID for the image"
}

variable "oci_subnet_ocid" {
  type        = string
  description = "Subnet OCID for temporary build instance"
}

variable "oci_availability_domain" {
  type        = string
  description = "Availability domain for build instance"
}

# Subtenant Sharing
variable "share_with_compartment_ocid" {
  type        = string
  default     = ""
  description = "Compartment OCID to share the image with (subtenant)"
}

# Image Configuration
variable "image_display_name" {
  type        = string
  default     = "Hardened-OVA-Import"
  description = "Display name for the OCI image"
}

variable "image_os_name" {
  type        = string
  default     = "Debian"
  description = "Operating system name"
}

variable "image_os_version" {
  type        = string
  default     = "12"
  description = "Operating system version"
}

variable "image_tags" {
  type = map(string)
  default = {
    "Hardening" = "CIS-L1"
    "Source"    = "OVA-Import"
  }
  description = "Freeform tags for the image"
}

# Image Metadata Variables
variable "image_version" {
  type        = string
  default     = ""
  description = "Software/image version (e.g., 2.1.0)"
}

variable "no_timestamp" {
  type        = bool
  default     = false
  description = "When true, do not append timestamp to image name. Use display_name (and version if provided) as-is."
}

variable "image_vendor" {
  type        = string
  default     = ""
  description = "Vendor/publisher name"
}

variable "image_purpose" {
  type        = string
  default     = ""
  description = "Image purpose (e.g., webserver, database)"
}

variable "image_description" {
  type        = string
  default     = ""
  description = "Image description (max 255 chars)"
}

variable "reports_dir" {
  type        = string
  default     = ""
  description = "Local directory to save hardening reports"
}

# Build Configuration
variable "build_shape" {
  type        = string
  default     = "VM.Standard.E4.Flex"
  description = "Shape for temporary build instance"
}

variable "build_ocpus" {
  type        = number
  default     = 2
  description = "OCPUs for flex shape"
}

variable "build_memory_gb" {
  type        = number
  default     = 8
  description = "Memory in GB for flex shape"
}

variable "ssh_username" {
  type        = string
  default     = "root"
  description = "SSH username for the source image"
}

variable "ssh_password" {
  type        = string
  default     = ""
  sensitive   = true
  description = "SSH password (if applicable)"
}

variable "ssh_private_key_file" {
  type        = string
  default     = ""
  description = "Path to SSH private key"
}

# Cloud-init user data for fixing SSH at boot
variable "user_data_file" {
  type        = string
  default     = ""
  description = "Path to cloud-init user-data file (for --fix-ssh option)"
}

# SSH Authorized Keys Configuration
variable "ssh_authorized_keys" {
  type        = list(string)
  default     = []
  description = "List of SSH public keys to add to authorized_keys for key-based authentication"
}

variable "ssh_authorized_keys_users" {
  type        = list(string)
  default     = ["root"]
  description = "List of users to configure SSH authorized keys for"
}

variable "ssh_create_users" {
  type        = bool
  default     = true
  description = "Create user accounts if they don't exist (non-root users only)"
}

# Source Image (set by wrapper script after OVA extraction)
variable "source_image_path" {
  type        = string
  description = "Path to the converted QCOW2 image from OVA"
}

# Hardening Configuration
variable "cis_level" {
  type        = string
  default     = "1"
  description = "CIS hardening level (1 or 2)"

  validation {
    condition     = contains(["1", "2"], var.cis_level)
    error_message = "CIS level must be '1' or '2'."
  }
}

variable "cis_skip_controls" {
  type        = string
  default     = ""
  description = "Comma-separated CIS controls to skip"
}

variable "packages_to_remove" {
  type        = string
  default     = ""
  description = "Comma-separated packages to remove"
}

variable "packages_to_install" {
  type        = string
  default     = ""
  description = "Comma-separated packages to install"
}

# ========================================================================================
# Locals
# ========================================================================================

locals {
  timestamp = formatdate("YYYYMMDD-hhmmss", timestamp())

  # Determine if using config file or direct credentials
  use_config_file = var.oci_tenancy_ocid == ""

  # Build final image name: base_name + version (if provided) + timestamp (unless no_timestamp)
  # Examples:
  #   image_display_name="MyApp", image_version="2.1.0", no_timestamp=false => "MyApp-2.1.0-20241127-123456"
  #   image_display_name="MyApp", image_version="", no_timestamp=false => "MyApp-20241127-123456"
  #   image_display_name="Armor Proxmox 9.1", image_version="", no_timestamp=true => "Armor Proxmox 9.1"
  final_image_name = (
    var.no_timestamp ? (
      var.image_version != "" ? "${var.image_display_name}-${var.image_version}" : var.image_display_name
    ) : (
      var.image_version != "" ? "${var.image_display_name}-${var.image_version}-${local.timestamp}" : "${var.image_display_name}-${local.timestamp}"
    )
  )

  # Build merged tags including metadata
  base_tags = merge(var.image_tags, {
    "Hardening"   = "CIS-L${var.cis_level}"
    "Source"      = "OVA-Import"
    "build_time"  = local.timestamp
  })

  # Add metadata tags if provided
  metadata_tags = merge(
    var.image_version != "" ? { "version" = var.image_version } : {},
    var.image_vendor != "" ? { "vendor" = var.image_vendor } : {},
    var.image_purpose != "" ? { "purpose" = var.image_purpose } : {},
    var.image_description != "" ? { "description" = var.image_description } : {}
  )

  # Final merged tags
  final_tags = merge(local.base_tags, local.metadata_tags)
}

# ========================================================================================
# Source: OCI Custom Image from QCOW2
# ========================================================================================

source "oracle-oci" "ova_import" {
  # Authentication - prefer config file, fall back to direct credentials
  access_cfg_file      = local.use_config_file ? var.oci_config_file : null
  access_cfg_file_account = local.use_config_file ? var.oci_profile : null

  tenancy_ocid = local.use_config_file ? null : var.oci_tenancy_ocid
  user_ocid    = local.use_config_file ? null : var.oci_user_ocid
  fingerprint  = local.use_config_file ? null : var.oci_fingerprint
  key_file     = local.use_config_file ? null : var.oci_key_file

  # Target configuration
  region              = var.oci_region
  compartment_ocid    = var.oci_compartment_ocid
  availability_domain = var.oci_availability_domain
  subnet_ocid         = var.oci_subnet_ocid

  # Build instance configuration
  shape = var.build_shape
  shape_config {
    ocpus         = var.build_ocpus
    memory_in_gbs = var.build_memory_gb
  }

  # Use the pre-uploaded base image OCID (set by wrapper script)
  base_image_ocid = var.source_image_path

  # Image output configuration
  image_name = local.final_image_name
  image_compartment_ocid = var.oci_compartment_ocid

  # SSH configuration
  ssh_username         = var.ssh_username
  ssh_password         = var.ssh_password != "" ? var.ssh_password : null
  ssh_private_key_file = var.ssh_private_key_file != "" ? var.ssh_private_key_file : null
  ssh_timeout          = "20m"

  # Cloud-init user data for SSH fix (if provided)
  user_data_file = var.user_data_file != "" ? var.user_data_file : null

  # Instance configuration
  instance_name = "packer-ova-hardening-${local.timestamp}"

  # Tags (includes metadata)
  tags = local.final_tags
}

# ========================================================================================
# Build
# ========================================================================================

build {
  name    = "ova-to-oci-hardened"
  sources = ["source.oracle-oci.ova_import"]

  # ==================================================================================
  # Pre-hardening: System Updates
  # ==================================================================================

  provisioner "shell" {
    inline = [
      "echo '=========================================='",
      "echo 'Phase 1: System Updates'",
      "echo '=========================================='",
      "export DEBIAN_FRONTEND=noninteractive",

      # Wait for cloud-init to complete
      "cloud-init status --wait || true",

      # Update package lists
      "apt-get update -y",

      # Upgrade all packages
      "apt-get upgrade -y",

      # Install prerequisites
      "apt-get install -y curl wget gnupg2 software-properties-common"
    ]
    pause_before = "30s"
  }

  # ==================================================================================
  # Native Debian Hardening Tools
  # ==================================================================================

  provisioner "shell" {
    inline = [
      "echo '=========================================='",
      "echo 'Phase 2: Native Debian Hardening'",
      "echo '=========================================='",
      "export DEBIAN_FRONTEND=noninteractive",

      # Install native hardening packages
      "apt-get install -y \\",
      "  ufw \\",
      "  fail2ban \\",
      "  unattended-upgrades \\",
      "  apt-listchanges \\",
      "  needrestart \\",
      "  debsums \\",
      "  aide \\",
      "  auditd \\",
      "  audispd-plugins \\",
      "  libpam-pwquality \\",
      "  libpam-tmpdir \\",
      "  apparmor \\",
      "  apparmor-utils \\",
      "  apparmor-profiles \\",
      "  apparmor-profiles-extra || true"
    ]
  }

  # ==================================================================================
  # CIS Hardening Script
  # ==================================================================================

  provisioner "file" {
    source      = "${path.root}/../scripts/hardening/cis-debian-hardening.sh"
    destination = "/tmp/cis-debian-hardening.sh"
  }

  provisioner "shell" {
    inline = [
      "echo '=========================================='",
      "echo 'Phase 3: CIS Benchmark Hardening (Level ${var.cis_level})'",
      "echo '=========================================='",
      "chmod +x /tmp/cis-debian-hardening.sh",
      "/tmp/cis-debian-hardening.sh --level ${var.cis_level} ${var.cis_skip_controls != "" ? "--skip ${var.cis_skip_controls}" : ""}",
      "rm -f /tmp/cis-debian-hardening.sh"
    ]
  }

  # ==================================================================================
  # Additional Hardening Configuration
  # ==================================================================================

  provisioner "file" {
    source      = "${path.root}/../scripts/hardening/configure-firewall.sh"
    destination = "/tmp/configure-firewall.sh"
  }

  provisioner "file" {
    source      = "${path.root}/../scripts/hardening/configure-auditd.sh"
    destination = "/tmp/configure-auditd.sh"
  }

  provisioner "shell" {
    inline = [
      "echo '=========================================='",
      "echo 'Phase 4: Firewall & Audit Configuration'",
      "echo '=========================================='",
      "chmod +x /tmp/configure-firewall.sh /tmp/configure-auditd.sh",
      "/tmp/configure-firewall.sh",
      "/tmp/configure-auditd.sh",
      "rm -f /tmp/configure-firewall.sh /tmp/configure-auditd.sh"
    ]
  }

  # ==================================================================================
  # Download Hardening Reports (if reports_dir specified)
  # ==================================================================================

  provisioner "shell-local" {
    inline = [
      "echo '=========================================='",
      "echo 'Phase 4.5: Preparing Report Download'",
      "echo '=========================================='",
      var.reports_dir != "" ? "mkdir -p '${var.reports_dir}'" : "echo 'Skipping report download - no reports_dir specified'"
    ]
  }

  provisioner "file" {
    source      = "/var/log/cis-hardening-report.json"
    destination = var.reports_dir != "" ? "${var.reports_dir}/${var.image_display_name}-cis-report.json" : "/dev/null"
    direction   = "download"
  }

  provisioner "file" {
    source      = "/var/log/cis-hardening-report.txt"
    destination = var.reports_dir != "" ? "${var.reports_dir}/${var.image_display_name}-cis-report.txt" : "/dev/null"
    direction   = "download"
  }

  # ==================================================================================
  # Package Management
  # ==================================================================================

  provisioner "shell" {
    inline = [
      "echo '=========================================='",
      "echo 'Phase 5: Package Management'",
      "echo '=========================================='",
      "export DEBIAN_FRONTEND=noninteractive",

      # Remove unnecessary packages
      var.packages_to_remove != "" ? "apt-get purge -y ${replace(var.packages_to_remove, ",", " ")} || true" : "echo 'No packages to remove'",

      # Install additional packages
      var.packages_to_install != "" ? "apt-get install -y ${replace(var.packages_to_install, ",", " ")} || true" : "echo 'No additional packages to install'",

      # Clean up
      "apt-get autoremove -y",
      "apt-get autoclean -y"
    ]
  }

  # ==================================================================================
  # SSH Authorized Keys Configuration
  # ==================================================================================

  provisioner "shell" {
    inline = length(var.ssh_authorized_keys) > 0 ? [
      "echo '=========================================='",
      "echo 'Phase 5.5: SSH Authorized Keys Setup'",
      "echo '=========================================='",

      # Create the script to install SSH keys for each user
      "cat > /tmp/install-ssh-keys.sh << 'SSHKEYSEOF'",
      "#!/bin/bash",
      "set -e",
      "",
      "# SSH public keys to install",
      "KEYS='${join("\\n", var.ssh_authorized_keys)}'",
      "",
      "# Users to configure",
      "USERS='${join(" ", var.ssh_authorized_keys_users)}'",
      "",
      "# Whether to create users if they don't exist",
      "CREATE_USERS='${var.ssh_create_users}'",
      "",
      "for user in $USERS; do",
      "  echo \"Configuring SSH keys for user: $user\"",
      "  ",
      "  # Check if user exists, create if needed (non-root only)",
      "  if ! id \"$user\" &>/dev/null; then",
      "    if [ \"$user\" != \"root\" ] && [ \"$CREATE_USERS\" = \"true\" ]; then",
      "      echo \"  Creating user account: $user\"",
      "      useradd -m -s /bin/bash \"$user\"",
      "      echo \"  User $user created with home directory /home/$user\"",
      "      ",
      "      # Add user to sudo group for administrative access",
      "      if getent group sudo &>/dev/null; then",
      "        usermod -aG sudo \"$user\"",
      "        echo \"  Added $user to sudo group\"",
      "      elif getent group wheel &>/dev/null; then",
      "        usermod -aG wheel \"$user\"",
      "        echo \"  Added $user to wheel group\"",
      "      fi",
      "    else",
      "      echo \"  WARNING: User $user does not exist and CREATE_USERS is disabled, skipping\"",
      "      continue",
      "    fi",
      "  else",
      "    echo \"  User $user already exists\"",
      "  fi",
      "  ",
      "  # Determine home directory",
      "  if [ \"$user\" = \"root\" ]; then",
      "    home_dir=\"/root\"",
      "  else",
      "    home_dir=\"/home/$user\"",
      "  fi",
      "  ",
      "  # Ensure home directory exists",
      "  if [ ! -d \"$home_dir\" ]; then",
      "    echo \"  Creating home directory: $home_dir\"",
      "    mkdir -p \"$home_dir\"",
      "    chown \"$user:$user\" \"$home_dir\" 2>/dev/null || chown \"$user\" \"$home_dir\"",
      "  fi",
      "  ",
      "  # Create .ssh directory if it doesn't exist",
      "  ssh_dir=\"$home_dir/.ssh\"",
      "  mkdir -p \"$ssh_dir\"",
      "  chmod 700 \"$ssh_dir\"",
      "  ",
      "  # Create or append to authorized_keys",
      "  auth_keys=\"$ssh_dir/authorized_keys\"",
      "  touch \"$auth_keys\"",
      "  chmod 600 \"$auth_keys\"",
      "  ",
      "  # Add keys (avoid duplicates)",
      "  echo \"$KEYS\" | while IFS= read -r key; do",
      "    if [ -n \"$key\" ] && ! grep -qF \"$key\" \"$auth_keys\" 2>/dev/null; then",
      "      echo \"$key\" >> \"$auth_keys\"",
      "      echo \"  Added key: ${key:0:50}...\"",
      "    fi",
      "  done",
      "  ",
      "  # Set ownership",
      "  chown -R \"$user:$user\" \"$ssh_dir\" 2>/dev/null || chown -R \"$user\" \"$ssh_dir\"",
      "  ",
      "  echo \"  Configured $(wc -l < \"$auth_keys\") authorized key(s) for $user\"",
      "done",
      "",
      "echo 'SSH authorized keys setup complete'",
      "SSHKEYSEOF",

      "chmod +x /tmp/install-ssh-keys.sh",
      "/tmp/install-ssh-keys.sh",
      "rm -f /tmp/install-ssh-keys.sh"
    ] : [
      "echo 'Skipping SSH authorized keys setup - no keys provided'"
    ]
  }

  # ==================================================================================
  # Final Cleanup & AIDE Database
  # ==================================================================================

  provisioner "shell" {
    inline = [
      "echo '=========================================='",
      "echo 'Phase 6: Final Cleanup'",
      "echo '=========================================='",

      # Initialize AIDE database
      "aideinit || aide --init || true",
      "mv /var/lib/aide/aide.db.new /var/lib/aide/aide.db 2>/dev/null || true",

      # Clear logs
      "truncate -s 0 /var/log/*.log 2>/dev/null || true",
      "truncate -s 0 /var/log/**/*.log 2>/dev/null || true",

      # Clear bash history
      "rm -f /root/.bash_history",
      "rm -f /home/*/.bash_history 2>/dev/null || true",

      # Clear temp files
      "rm -rf /tmp/* /var/tmp/*",

      # Clear machine-id for proper regeneration on first boot
      "truncate -s 0 /etc/machine-id",

      # Clear SSH host keys (regenerated on first boot)
      "rm -f /etc/ssh/ssh_host_*",

      # Sync filesystem
      "sync"
    ]
  }

  # ==================================================================================
  # Post-Processor: Share with Subtenant (if configured)
  # ==================================================================================

  post-processor "shell-local" {
    inline = [
      "echo '=========================================='",
      "echo 'Post-Build: Image Sharing'",
      "echo '=========================================='",
      var.share_with_compartment_ocid != "" ? "echo 'Sharing image with compartment: ${var.share_with_compartment_ocid}'" : "echo 'No subtenant sharing configured'",
      var.share_with_compartment_ocid != "" ? "${path.root}/../scripts/oci/share-image.sh '${local.final_image_name}' '${var.share_with_compartment_ocid}' '${var.oci_compartment_ocid}' '${var.oci_region}'" : "echo 'Skipping image sharing'"
    ]
  }

  # ==================================================================================
  # Manifest Output
  # ==================================================================================

  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
    custom_data = {
      image_name        = local.final_image_name
      cis_level         = var.cis_level
      os_name           = var.image_os_name
      os_version        = var.image_os_version
      build_time        = local.timestamp
      shared_with       = var.share_with_compartment_ocid
      image_version     = var.image_version
      image_vendor      = var.image_vendor
      image_purpose     = var.image_purpose
      image_description = var.image_description
    }
  }
}
