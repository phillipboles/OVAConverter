"""Configuration management using Pydantic."""

from pathlib import Path
from typing import Optional
from pydantic import BaseModel, Field, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict
import os


class OCIConfig(BaseSettings):
    """OCI configuration from environment or config file."""

    model_config = SettingsConfigDict(
        env_prefix="OCI_",
        env_file=".env",
        extra="ignore"
    )

    # Required OCI settings
    tenancy_ocid: str = Field(..., description="OCI Tenancy OCID")
    user_ocid: Optional[str] = Field(None, description="OCI User OCID")
    fingerprint: Optional[str] = Field(None, description="API key fingerprint")
    key_file: Optional[Path] = Field(None, description="Path to private key file")
    region: str = Field("us-ashburn-1", description="OCI Region")

    # Optional profile-based auth
    cli_profile: str = Field("DEFAULT", description="OCI CLI profile name")

    # Compartment settings
    compartment_ocid: Optional[str] = Field(None, description="Target compartment OCID")

    # Network settings (optional - will create isolated network if not set)
    subnet_ocid: Optional[str] = Field(None, description="Pre-existing subnet OCID")
    availability_domain: Optional[str] = Field(None, description="Availability domain")

    @field_validator("tenancy_ocid", "compartment_ocid", "user_ocid", "subnet_ocid", mode="before")
    @classmethod
    def validate_ocid(cls, v: Optional[str]) -> Optional[str]:
        if v and not v.startswith("ocid1."):
            raise ValueError(f"Invalid OCID format: {v}")
        return v

    @model_validator(mode="before")
    @classmethod
    def load_from_profile(cls, data: dict) -> dict:
        """Load missing values from OCI config file profile."""
        # Check if we should load from profile
        profile = data.get("cli_profile") or os.environ.get("OCI_CLI_PROFILE", "DEFAULT")
        config_file = Path.home() / ".oci" / "config"

        if config_file.exists() and not data.get("tenancy_ocid"):
            try:
                import oci
                config = oci.config.from_file(profile_name=profile)

                # Fill in missing values from profile
                if not data.get("tenancy_ocid"):
                    data["tenancy_ocid"] = config.get("tenancy")
                if not data.get("user_ocid"):
                    data["user_ocid"] = config.get("user")
                if not data.get("fingerprint"):
                    data["fingerprint"] = config.get("fingerprint")
                if not data.get("key_file"):
                    data["key_file"] = config.get("key_file")
                if not data.get("region"):
                    data["region"] = config.get("region", "us-ashburn-1")
            except FileNotFoundError:
                pass  # OCI config file doesn't exist - will use env vars
            except Exception as e:
                import warnings
                warnings.warn(f"Failed to load OCI config from profile '{profile}': {e}")

        return data


class ImageConfig(BaseModel):
    """Image configuration options."""

    name: str = Field(..., description="Image display name")
    os_type: str = Field("Debian GNU/Linux", description="Operating system type")
    os_version: str = Field("12", description="OS version")
    launch_mode: str = Field("PARAVIRTUALIZED", description="Launch mode")

    # Naming options
    add_timestamp: bool = Field(True, description="Add timestamp to image name")

    # Tags
    tags: dict = Field(default_factory=dict, description="Freeform tags")


class SSHConfig(BaseModel):
    """SSH configuration for instance access."""

    user: str = Field("root", description="SSH username")
    password: str = Field("packer", description="SSH password")
    port: int = Field(22, description="SSH port")
    timeout: int = Field(300, description="SSH connection timeout in seconds")


class HardeningConfig(BaseModel):
    """CIS hardening configuration."""

    level: str = Field("level-1", description="CIS hardening level")
    skip: bool = Field(False, description="Skip hardening")
    script_path: Optional[Path] = Field(None, description="Custom hardening script")


class ConversionConfig(BaseModel):
    """Full conversion configuration."""

    oci: OCIConfig
    image: ImageConfig
    ssh: SSHConfig = Field(default_factory=SSHConfig)
    hardening: HardeningConfig = Field(default_factory=HardeningConfig)

    # Processing options
    work_dir: Path = Field(Path("/tmp"), description="Working directory")
    cleanup: bool = Field(True, description="Cleanup temporary resources")
    verify_ssh: bool = Field(False, description="Verify SSH before Packer")
    fix_ssh: bool = Field(False, description="Use cloud-init to fix SSH")

    # Instance configuration
    shape: str = Field("VM.Standard.E4.Flex", description="Compute shape")
    ocpus: int = Field(1, description="Number of OCPUs")
    memory_gb: int = Field(4, description="Memory in GB")


def load_config(
    ova_path: Path,
    name: str,
    **kwargs
) -> ConversionConfig:
    """Load configuration from environment and CLI arguments."""

    # Load OCI config from environment
    oci_config = OCIConfig()

    # Build image config
    image_config = ImageConfig(
        name=name,
        os_type=kwargs.get("os_type", "Debian GNU/Linux"),
        os_version=kwargs.get("os_version", "12"),
        add_timestamp=not kwargs.get("no_timestamp", False),
    )

    # Build SSH config
    ssh_config = SSHConfig(
        user=kwargs.get("ssh_user", "root"),
        password=kwargs.get("ssh_password", "packer"),
    )

    # Build hardening config
    hardening_config = HardeningConfig(
        level=kwargs.get("hardening_level", "level-1"),
        skip=kwargs.get("skip_hardening", False),
    )

    return ConversionConfig(
        oci=oci_config,
        image=image_config,
        ssh=ssh_config,
        hardening=hardening_config,
        verify_ssh=kwargs.get("verify_ssh", False),
        fix_ssh=kwargs.get("fix_ssh", False),
        cleanup=kwargs.get("cleanup", True),
        shape=kwargs.get("shape", "VM.Standard.E4.Flex"),
    )
