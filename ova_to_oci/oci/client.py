"""OCI SDK client wrapper."""

import os
from pathlib import Path
from typing import Optional

import oci
from oci.config import from_file, validate_config

from ..config import OCIConfig


class OCIClient:
    """Wrapper for OCI SDK clients with profile-based authentication."""

    def __init__(self, config: OCIConfig):
        self.oci_config = config
        self._sdk_config = None
        self._identity_client = None
        self._compute_client = None
        self._object_storage_client = None
        self._virtual_network_client = None
        self._work_requests_client = None

    @property
    def sdk_config(self) -> dict:
        """Get or create OCI SDK config."""
        if self._sdk_config is None:
            self._sdk_config = self._load_config()
        return self._sdk_config

    def _load_config(self) -> dict:
        """Load OCI configuration from profile or direct settings."""
        # Try profile-based config first
        profile = self.oci_config.cli_profile or "DEFAULT"

        # Check for OCI config file
        config_file = os.path.expanduser("~/.oci/config")
        if os.path.exists(config_file):
            try:
                config = from_file(profile_name=profile)
                # Override with environment tenancy if set
                if self.oci_config.tenancy_ocid:
                    config["tenancy"] = self.oci_config.tenancy_ocid
                if self.oci_config.region:
                    config["region"] = self.oci_config.region
                validate_config(config)
                return config
            except Exception as e:
                pass

        # Build config from environment/settings
        config = {
            "tenancy": self.oci_config.tenancy_ocid,
            "region": self.oci_config.region,
        }

        if self.oci_config.user_ocid:
            config["user"] = self.oci_config.user_ocid
        if self.oci_config.fingerprint:
            config["fingerprint"] = self.oci_config.fingerprint
        if self.oci_config.key_file:
            config["key_file"] = str(self.oci_config.key_file)

        return config

    @property
    def identity(self) -> oci.identity.IdentityClient:
        """Get Identity client."""
        if self._identity_client is None:
            self._identity_client = oci.identity.IdentityClient(self.sdk_config)
        return self._identity_client

    @property
    def compute(self) -> oci.core.ComputeClient:
        """Get Compute client."""
        if self._compute_client is None:
            self._compute_client = oci.core.ComputeClient(self.sdk_config)
        return self._compute_client

    @property
    def object_storage(self) -> oci.object_storage.ObjectStorageClient:
        """Get Object Storage client."""
        if self._object_storage_client is None:
            self._object_storage_client = oci.object_storage.ObjectStorageClient(
                self.sdk_config
            )
        return self._object_storage_client

    @property
    def virtual_network(self) -> oci.core.VirtualNetworkClient:
        """Get Virtual Network client."""
        if self._virtual_network_client is None:
            self._virtual_network_client = oci.core.VirtualNetworkClient(
                self.sdk_config
            )
        return self._virtual_network_client

    @property
    def work_requests(self) -> oci.work_requests.WorkRequestClient:
        """Get Work Requests client."""
        if self._work_requests_client is None:
            self._work_requests_client = oci.work_requests.WorkRequestClient(
                self.sdk_config
            )
        return self._work_requests_client

    def get_namespace(self) -> str:
        """Get Object Storage namespace."""
        return self.object_storage.get_namespace().data

    def get_tenancy(self) -> oci.identity.models.Tenancy:
        """Get tenancy details."""
        return self.identity.get_tenancy(self.sdk_config["tenancy"]).data

    def get_availability_domains(
        self, compartment_id: Optional[str] = None
    ) -> list:
        """Get availability domains for compartment."""
        comp_id = compartment_id or self.sdk_config["tenancy"]
        return self.identity.list_availability_domains(comp_id).data

    def wait_for_state(
        self,
        client,
        resource_id: str,
        target_state: str,
        evaluate_response=None,
        max_wait_seconds: int = 1800,
    ):
        """Wait for a resource to reach a target state."""
        return oci.wait_until(
            client,
            client.get(resource_id),
            target_state,
            evaluate_response=evaluate_response,
            max_wait_seconds=max_wait_seconds,
        )
