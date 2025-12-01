"""OCI Compute management for image import and instances."""

import base64
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Optional

import oci
from oci.core import models as core_models

from .client import OCIClient
from .storage import StorageManager


@dataclass
class ImportedImage:
    """Represents an imported custom image."""

    id: str
    name: str
    compartment_id: str
    state: str
    size_in_mbs: Optional[int] = None


@dataclass
class LaunchedInstance:
    """Represents a launched compute instance."""

    id: str
    name: str
    compartment_id: str
    availability_domain: str
    public_ip: Optional[str] = None
    private_ip: Optional[str] = None
    state: str = "PROVISIONING"


class ComputeManager:
    """Manages OCI Compute operations."""

    def __init__(self, client: OCIClient, storage: StorageManager):
        self.client = client
        self.storage = storage

    def import_image_from_object(
        self,
        compartment_id: str,
        bucket_name: str,
        object_name: str,
        image_name: str,
        os_type: str = "Debian GNU/Linux",
        os_version: str = "12",
        launch_mode: str = "PARAVIRTUALIZED",
        source_type: str = "QCOW2",
        tags: Optional[Dict[str, str]] = None,
    ) -> ImportedImage:
        """Import a custom image from Object Storage."""
        compute = self.client.compute
        namespace = self.storage.namespace

        # Build image source details
        image_source = core_models.ImageSourceViaObjectStorageTupleDetails(
            source_type="objectStorageTuple",
            namespace_name=namespace,
            bucket_name=bucket_name,
            object_name=object_name,
            source_image_type=source_type,
        )

        # Create image
        # Note: operating_system and operating_system_version are read-only
        # properties that are inferred from the source image
        create_details = core_models.CreateImageDetails(
            compartment_id=compartment_id,
            display_name=image_name,
            image_source_details=image_source,
            launch_mode=launch_mode,
            freeform_tags=tags or {},
        )

        response = compute.create_image(create_details)
        image = response.data

        return ImportedImage(
            id=image.id,
            name=image.display_name,
            compartment_id=image.compartment_id,
            state=image.lifecycle_state,
        )

    def wait_for_image(
        self,
        image_id: str,
        target_state: str = "AVAILABLE",
        max_wait_seconds: int = 1800,
    ) -> ImportedImage:
        """Wait for image to reach target state."""
        compute = self.client.compute

        response = oci.wait_until(
            compute,
            compute.get_image(image_id),
            "lifecycle_state",
            target_state,
            max_wait_seconds=max_wait_seconds,
        )
        image = response.data

        return ImportedImage(
            id=image.id,
            name=image.display_name,
            compartment_id=image.compartment_id,
            state=image.lifecycle_state,
            size_in_mbs=image.size_in_mbs,
        )

    def delete_image(self, image_id: str) -> None:
        """Delete a custom image."""
        self.client.compute.delete_image(image_id)

    def launch_instance(
        self,
        compartment_id: str,
        availability_domain: str,
        subnet_id: str,
        image_id: str,
        instance_name: str,
        shape: str = "VM.Standard.E4.Flex",
        ocpus: int = 1,
        memory_gb: int = 4,
        ssh_public_key: Optional[str] = None,
        user_data: Optional[str] = None,
        user_data_file: Optional[Path] = None,
    ) -> LaunchedInstance:
        """Launch a compute instance."""
        compute = self.client.compute

        # Build shape config for flex shapes
        shape_config = None
        if "Flex" in shape:
            shape_config = core_models.LaunchInstanceShapeConfigDetails(
                ocpus=float(ocpus),
                memory_in_gbs=float(memory_gb),
            )

        # Build metadata
        metadata = {}
        if ssh_public_key:
            metadata["ssh_authorized_keys"] = ssh_public_key

        # Handle user data (cloud-init)
        if user_data_file and user_data_file.exists():
            with open(user_data_file, "r") as f:
                user_data = f.read()

        if user_data:
            metadata["user_data"] = base64.b64encode(user_data.encode()).decode()

        # Create instance
        launch_details = core_models.LaunchInstanceDetails(
            compartment_id=compartment_id,
            availability_domain=availability_domain,
            display_name=instance_name,
            shape=shape,
            shape_config=shape_config,
            source_details=core_models.InstanceSourceViaImageDetails(
                source_type="image",
                image_id=image_id,
            ),
            create_vnic_details=core_models.CreateVnicDetails(
                subnet_id=subnet_id,
                assign_public_ip=True,
            ),
            metadata=metadata,
        )

        response = compute.launch_instance(launch_details)
        instance = response.data

        return LaunchedInstance(
            id=instance.id,
            name=instance.display_name,
            compartment_id=instance.compartment_id,
            availability_domain=instance.availability_domain,
            state=instance.lifecycle_state,
        )

    def wait_for_instance(
        self,
        instance_id: str,
        target_state: str = "RUNNING",
        max_wait_seconds: int = 600,
    ) -> LaunchedInstance:
        """Wait for instance to reach target state."""
        compute = self.client.compute

        response = oci.wait_until(
            compute,
            compute.get_instance(instance_id),
            "lifecycle_state",
            target_state,
            max_wait_seconds=max_wait_seconds,
        )
        instance = response.data

        # Get VNIC attachments to find IP
        public_ip = None
        private_ip = None

        vnic_attachments = compute.list_vnic_attachments(
            compartment_id=instance.compartment_id,
            instance_id=instance_id,
        ).data

        if vnic_attachments:
            vnic_id = vnic_attachments[0].vnic_id
            vnic = self.client.virtual_network.get_vnic(vnic_id).data
            public_ip = vnic.public_ip
            private_ip = vnic.private_ip

        return LaunchedInstance(
            id=instance.id,
            name=instance.display_name,
            compartment_id=instance.compartment_id,
            availability_domain=instance.availability_domain,
            public_ip=public_ip,
            private_ip=private_ip,
            state=instance.lifecycle_state,
        )

    def terminate_instance(
        self,
        instance_id: str,
        preserve_boot_volume: bool = False,
    ) -> None:
        """Terminate a compute instance."""
        self.client.compute.terminate_instance(
            instance_id,
            preserve_boot_volume=preserve_boot_volume,
        )

    def get_instance_console_connection(
        self,
        compartment_id: str,
        instance_id: str,
    ) -> str:
        """Create a console connection for an instance."""
        compute = self.client.compute

        # This is useful for debugging boot issues
        response = compute.create_instance_console_connection(
            core_models.CreateInstanceConsoleConnectionDetails(
                instance_id=instance_id,
            )
        )
        return response.data.connection_string
