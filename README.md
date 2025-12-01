# OVA to OCI Custom Image Converter

Convert OVA virtual machine images to hardened Oracle Cloud Infrastructure (OCI) custom compute images with CIS Benchmark compliance.

## Features

| Feature | Description |
|---------|-------------|
| **OVA Conversion** | Automatically extracts VMDK from OVA and converts to OCI-compatible QCOW2 |
| **CIS Hardening** | Applies CIS Benchmark Level 1 security controls via Packer |
| **Security Tools** | Installs UFW firewall, fail2ban, auditd with comprehensive rules |
| **Isolated Builds** | Auto-creates temporary compartment/VCN/subnet, cleans up when done |
| **Progress Tracking** | Rich terminal output with progress bars and step-by-step status |
| **SSH Fixes** | Cloud-init injection to fix SSH connectivity issues in source OVAs |

---

## Prerequisites

### Required Tools

```bash
# macOS
brew install qemu uv
brew tap hashicorp/tap && brew install hashicorp/tap/packer

# Ubuntu/Debian
sudo apt update
sudo apt install -y qemu-utils
pip install uv
# Packer: https://developer.hashicorp.com/packer/downloads
```

### OCI Requirements

1. **OCI CLI configured** with valid credentials (`~/.oci/config`)
2. **Tenancy OCID** for isolated build mode

### Verify Installation

```bash
# Check tools
oci --version
packer version
qemu-img --version
uv --version

# Verify OCI authentication
oci iam region list
```

---

## Installation

```bash
git clone <repository-url>
cd OVAConverter

# Install Python dependencies
uv sync

# Verify installation
uv run ova-to-oci --help
```

---

## Configuration

Create a `.env` file in the project root:

```bash
# Required: OCI Tenancy OCID
OCI_TENANCY_OCID=ocid1.tenancy.oc1..your-tenancy-ocid

# Optional: OCI CLI profile (default: DEFAULT)
OCI_CLI_PROFILE=DEFAULT

# Optional: Suppress OCI CLI warnings
OCI_CLI_SUPPRESS_FILE_PERMISSIONS_WARNING=True
```

Or copy from the example:

```bash
cp .env.example .env
# Edit .env with your values
```

---

## Quick Start

### Check Environment

```bash
uv run ova-to-oci check
```

This verifies:
- OCI configuration and connectivity
- Required tools (qemu-img, Packer)
- Environment variables

### Convert an OVA

```bash
# Basic conversion with CIS hardening
uv run ova-to-oci convert ./myvm.ova --name "My-Hardened-Image"

# Without timestamp in name
uv run ova-to-oci convert ./myvm.ova --name "Production-Server" --no-timestamp

# With SSH fixes for OVAs that don't have SSH configured
uv run ova-to-oci convert ./myvm.ova --name "Fixed-Image" --fix-ssh --verify-ssh

# Skip CIS hardening
uv run ova-to-oci convert ./myvm.ova --name "Base-Image" --skip-hardening
```

---

## Commands

### `convert` - Convert OVA to OCI Image

```bash
uv run ova-to-oci convert <ova-file> [options]

Options:
  --name TEXT           Image display name (required)
  --no-timestamp        Don't append timestamp to image name
  --os-type TEXT        Operating system type (default: Debian GNU/Linux)
  --os-version TEXT     Operating system version (default: 12)
  --ssh-user TEXT       SSH username (default: root)
  --ssh-password TEXT   SSH password (default: packer)
  --verify-ssh          Verify SSH connectivity before Packer build
  --fix-ssh             Use cloud-init to fix SSH at boot
  --skip-hardening      Skip CIS hardening
  --no-cleanup          Keep temporary OCI resources after build
```

### `check` - Verify Environment

```bash
uv run ova-to-oci check

# Checks:
# - OCI configuration (tenancy, region)
# - OCI connectivity
# - Required tools (qemu-img, packer)
```

---

## How It Works

The conversion process follows these steps:

1. **Create Isolated Build Environment** - Temporary compartment, VCN, subnet
2. **Pre-flight Checks** - Verify tools and OCI connectivity
3. **Configuration Summary** - Display source OVA and target settings
4. **Extract OVA Archive** - Extract VMDK from OVA file
5. **Convert VMDK to QCOW2** - Convert disk format for OCI compatibility
6. **Upload to Object Storage** - Upload QCOW2 to temporary bucket
7. **Import as OCI Custom Image** - Create base image from QCOW2
8. **Apply CIS Hardening** - Run Packer with hardening scripts (optional)
9. **Cleanup** - Remove temporary resources (compartment, VCN, bucket)

---

## CIS Hardening

### Security Controls Applied

| Category | Controls |
|----------|----------|
| **Firewall** | UFW with SSH-only access, rate limiting |
| **Intrusion Prevention** | Fail2ban with aggressive SSH protection |
| **Audit Logging** | auditd with comprehensive rules |
| **SSH Hardening** | Strong ciphers, timeouts, key-based auth |
| **System Hardening** | Disable unused filesystems, secure permissions |

### Hardening Scripts

Located in `scripts/hardening/`:

- `cis-debian-hardening.sh` - Main CIS benchmark controls
- `configure-firewall.sh` - UFW firewall configuration
- `configure-auditd.sh` - Audit rules setup
- `configure-fail2ban.sh` - Intrusion prevention

---

## Troubleshooting

### SSH Connection Fails

If Packer can't connect via SSH:

```bash
# First, diagnose the issue
uv run ova-to-oci convert ./myvm.ova --name "Test" --verify-ssh

# If SSH is not working, use --fix-ssh
uv run ova-to-oci convert ./myvm.ova --name "Fixed" --fix-ssh --verify-ssh
```

The `--fix-ssh` flag injects cloud-init that:
- Enables DHCP on all network interfaces
- Installs and starts SSH server
- Enables root login and password authentication
- Opens port 22 through all common firewalls

### Image Import Takes Too Long

Large images (>10GB) can take 30+ minutes. This is normal for OCI. The tool shows progress updates throughout.

### Permission Denied Errors

1. Verify OCI CLI authentication: `oci iam region list`
2. Check the user has `manage compute-images` permission
3. Verify tenancy OCID is correct

---

## Project Structure

```
OVAConverter/
├── pyproject.toml                    # Python project configuration
├── .env                              # Environment configuration
├── .env.example                      # Example configuration
├── README.md                         # This documentation
├── ova/                              # Place OVA files here (gitignored)
├── ova_to_oci/                       # Python package
│   ├── __init__.py
│   ├── cli.py                        # CLI entry point
│   ├── config.py                     # Configuration management
│   ├── converter.py                  # Main conversion logic
│   ├── oci/                          # OCI SDK integrations
│   │   ├── client.py                 # OCI client wrapper
│   │   ├── compute.py                # Compute/image operations
│   │   ├── network.py                # VCN/subnet management
│   │   └── storage.py                # Object storage operations
│   └── packer/                       # Packer integration
│       └── builder.py                # Packer template generation
├── packer/                           # Packer templates
│   └── ova-to-oci.pkr.hcl
└── scripts/
    ├── hardening/
    │   ├── cis-debian-hardening.sh   # CIS benchmark hardening
    │   ├── configure-firewall.sh     # UFW firewall configuration
    │   ├── configure-auditd.sh       # Audit rules configuration
    │   └── configure-fail2ban.sh     # Fail2ban configuration
    ├── oci/
    │   ├── share-image.sh            # Share image with compartment
    │   └── share-image-all-subcompartments.sh
    └── proxmox_prep.sh               # Proxmox VM preparation
```

---

## Environment Variables

| Variable | Required | Description |
|----------|----------|-------------|
| `OCI_TENANCY_OCID` | Yes | Your OCI tenancy OCID |
| `OCI_CLI_PROFILE` | No | OCI CLI profile name (default: DEFAULT) |
| `OCI_COMPARTMENT_OCID` | No | Target compartment (auto-creates if not set) |
| `OCI_SUBNET_OCID` | No | Pre-existing subnet (auto-creates if not set) |
| `OCI_AVAILABILITY_DOMAIN` | No | Availability domain (auto-detected) |

---

## License

MIT

---

## Support

For issues and feature requests, please open an issue in the repository.
