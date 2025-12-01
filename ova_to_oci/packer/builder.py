"""Packer integration for CIS hardening."""

import json
import subprocess
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional

from ..config import ConversionConfig


@dataclass
class PackerResult:
    """Result of a Packer build."""

    success: bool
    image_id: Optional[str] = None
    error: Optional[str] = None
    logs: List[str] = field(default_factory=list)


class PackerBuilder:
    """Manages Packer builds for CIS hardening."""

    def __init__(
        self,
        config: ConversionConfig,
        scripts_dir: Path,
    ):
        self.config = config
        self.scripts_dir = scripts_dir

    def generate_template(
        self,
        base_image_id: str,
        subnet_id: str,
        availability_domain: str,
        image_name: str,
        compartment_id: str,
        user_data_file: Optional[Path] = None,
    ) -> dict:
        """Generate Packer HCL2 template as JSON (for compatibility)."""
        template = {
            "variables": {
                "oci_tenancy_ocid": self.config.oci.tenancy_ocid,
                "oci_compartment_ocid": compartment_id,
                "oci_base_image_ocid": base_image_id,
                "oci_subnet_ocid": subnet_id,
                "oci_availability_domain": availability_domain,
                "image_name": image_name,
                "ssh_username": self.config.ssh.user,
                "ssh_password": self.config.ssh.password,
            },
            "builders": [
                {
                    "type": "oracle-oci",
                    "availability_domain": "{{user `oci_availability_domain`}}",
                    "base_image_ocid": "{{user `oci_base_image_ocid`}}",
                    "compartment_ocid": "{{user `oci_compartment_ocid`}}",
                    "image_name": "{{user `image_name`}}",
                    "shape": self.config.shape,
                    "shape_config": {
                        "ocpus": self.config.ocpus,
                        "memory_in_gbs": self.config.memory_gb,
                    },
                    "subnet_ocid": "{{user `oci_subnet_ocid`}}",
                    "ssh_username": "{{user `ssh_username`}}",
                    "ssh_password": "{{user `ssh_password`}}",
                    "ssh_timeout": f"{self.config.ssh.timeout}s",
                    "use_private_ip": False,
                }
            ],
            "provisioners": self._build_provisioners(),
        }

        # Add user_data if provided (for cloud-init SSH fix)
        if user_data_file and user_data_file.exists():
            with open(user_data_file, "r") as f:
                user_data = f.read()
            template["builders"][0]["user_data"] = user_data

        return template

    def _build_provisioners(self) -> List[Dict]:
        """Build provisioner configuration for CIS hardening."""
        provisioners = []

        # Wait for cloud-init to complete
        provisioners.append({
            "type": "shell",
            "inline": [
                "echo 'Waiting for cloud-init to complete...'",
                "cloud-init status --wait || true",
                "sleep 5",
            ],
        })

        # Determine hardening script based on OS
        hardening_script = self.scripts_dir / "hardening" / "cis-debian-hardening.sh"
        if hardening_script.exists() and not self.config.hardening.skip:
            provisioners.append({
                "type": "shell",
                "script": str(hardening_script),
                "execute_command": "chmod +x {{ .Path }}; sudo -S sh -c '{{ .Vars }} {{ .Path }}'",
            })

        # Firewall configuration
        firewall_script = self.scripts_dir / "hardening" / "configure-firewall.sh"
        if firewall_script.exists():
            provisioners.append({
                "type": "shell",
                "script": str(firewall_script),
                "execute_command": "chmod +x {{ .Path }}; sudo -S sh -c '{{ .Vars }} {{ .Path }}'",
            })

        # Auditd configuration
        auditd_script = self.scripts_dir / "hardening" / "configure-auditd.sh"
        if auditd_script.exists():
            provisioners.append({
                "type": "shell",
                "script": str(auditd_script),
                "execute_command": "chmod +x {{ .Path }}; sudo -S sh -c '{{ .Vars }} {{ .Path }}'",
            })

        # Fail2ban configuration
        fail2ban_script = self.scripts_dir / "hardening" / "configure-fail2ban.sh"
        if fail2ban_script.exists():
            provisioners.append({
                "type": "shell",
                "script": str(fail2ban_script),
                "execute_command": "chmod +x {{ .Path }}; sudo -S sh -c '{{ .Vars }} {{ .Path }}'",
            })

        # Clean up and prepare for imaging
        provisioners.append({
            "type": "shell",
            "inline": [
                "echo 'Cleaning up for imaging...'",
                "sudo rm -rf /var/cache/apt/archives/*",
                "sudo rm -rf /tmp/*",
                "sudo rm -f /var/log/*.gz /var/log/*.[0-9]",
                "sudo truncate -s 0 /var/log/syslog || true",
                "sudo truncate -s 0 /var/log/messages || true",
                "sudo rm -f /root/.bash_history",
                "history -c",
            ],
        })

        return provisioners

    def build(
        self,
        base_image_id: str,
        subnet_id: str,
        availability_domain: str,
        image_name: str,
        compartment_id: str,
        user_data_file: Optional[Path] = None,
        output_callback=None,
    ) -> PackerResult:
        """Run Packer build."""
        result = PackerResult(success=False)

        # Generate template
        template = self.generate_template(
            base_image_id=base_image_id,
            subnet_id=subnet_id,
            availability_domain=availability_domain,
            image_name=image_name,
            compartment_id=compartment_id,
            user_data_file=user_data_file,
        )

        # Write template to temp file
        with tempfile.NamedTemporaryFile(
            mode="w",
            suffix=".json",
            delete=False,
        ) as f:
            json.dump(template, f, indent=2)
            template_path = Path(f.name)

        try:
            # Install Oracle OCI plugin if needed (packer init only works with HCL2)
            # For JSON templates, use packer plugins install
            plugin_cmd = [
                "packer", "plugins", "install",
                "github.com/hashicorp/oracle"
            ]
            plugin_result = subprocess.run(
                plugin_cmd,
                capture_output=True,
                text=True
            )
            # Ignore errors - plugin may already be installed

            # Build
            build_cmd = [
                "packer",
                "build",
                "-machine-readable",
                str(template_path),
            ]

            process = subprocess.Popen(
                build_cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                universal_newlines=True,
            )

            for line in process.stdout:
                result.logs.append(line.strip())
                if output_callback:
                    output_callback(line.strip())

                # Parse machine-readable output for image ID
                if ",artifact," in line and ",id," in line:
                    parts = line.strip().split(",")
                    for i, part in enumerate(parts):
                        if part == "id" and i + 1 < len(parts):
                            result.image_id = parts[i + 1]

            process.wait()
            result.success = process.returncode == 0

            if not result.success:
                result.error = "Packer build failed"

        except subprocess.CalledProcessError as e:
            result.error = f"Packer command failed: {e}"
        except Exception as e:
            result.error = f"Unexpected error: {e}"
        finally:
            template_path.unlink(missing_ok=True)

        return result

    @staticmethod
    def check_packer() -> tuple[bool, str]:
        """Check if Packer is installed and return version."""
        try:
            result = subprocess.run(
                ["packer", "version"],
                capture_output=True,
                text=True,
            )
            if result.returncode == 0:
                version = result.stdout.strip().split("\n")[0]
                return True, version
            return False, "Packer not working"
        except FileNotFoundError:
            return False, "Packer not found"
