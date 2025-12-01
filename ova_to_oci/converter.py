"""Main OVA to OCI converter orchestration."""

import time
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Optional

from .config import ConversionConfig, OCIConfig
from .oci.client import OCIClient
from .oci.compute import ComputeManager
from .oci.network import NetworkManager, IsolatedNetwork
from .oci.storage import StorageManager
from .packer.builder import PackerBuilder
from .utils.console import Console
from .utils.disk import DiskConverter
from .utils.ssh import SSHVerifier


@dataclass
class ConversionResult:
    """Result of OVA to OCI conversion."""

    success: bool
    image_id: Optional[str] = None
    image_name: Optional[str] = None
    duration_seconds: float = 0
    error: Optional[str] = None


class OVAConverter:
    """Orchestrates OVA to OCI custom image conversion."""

    def __init__(
        self,
        ova_path: Path,
        config: ConversionConfig,
        scripts_dir: Optional[Path] = None,
    ):
        self.ova_path = ova_path
        self.config = config
        self.scripts_dir = scripts_dir or Path(__file__).parent.parent / "scripts"
        self.console = Console()

        # Build ID for resource naming
        self.build_id = f"ova_build_{datetime.now().strftime('%Y%m%d_%H%M%S')}"

        # Initialize OCI clients
        self.oci_client = OCIClient(config.oci)
        self.storage = StorageManager(self.oci_client)
        self.compute = ComputeManager(self.oci_client, self.storage)
        self.network = NetworkManager(self.oci_client)

        # Track resources for cleanup
        self._isolated_network: Optional[IsolatedNetwork] = None
        self._bucket_name: Optional[str] = None
        self._base_image_id: Optional[str] = None
        self._test_instance_id: Optional[str] = None

    def convert(self) -> ConversionResult:
        """Run the full conversion process."""
        start_time = time.time()
        result = ConversionResult(success=False)

        try:
            # Display banner
            self.console.banner(
                "OVA to OCI Custom Image Converter",
                "with CIS Benchmark Hardening",
            )
            self.console.build_summary(
                build_id=self.build_id,
                ova_file=str(self.ova_path),
                image_name=self.config.image.name,
                region=self.config.oci.region,
                tenancy=self.config.oci.tenancy_ocid,
            )

            # Step 1: Create isolated environment
            compartment_id = self._step_create_environment()

            # Step 2: Pre-flight checks
            self._step_preflight_checks()

            # Step 3: Configuration summary
            self._step_config_summary()

            # Step 4: Extract OVA
            disk_converter = self._step_extract_ova()

            # Step 5: Convert to QCOW2
            qcow2_path = self._step_convert_disk(disk_converter)

            # Step 6: Upload to Object Storage
            self._step_upload_image(qcow2_path, compartment_id)

            # Step 7: Import as custom image
            base_image = self._step_import_image(compartment_id)

            # Step 8: CIS Hardening with Packer
            final_image = self._step_apply_hardening(
                base_image.id,
                compartment_id,
            )

            # Step 9: Finalize
            self._step_finalize(final_image.id)

            result.success = True
            result.image_id = final_image.id
            result.image_name = final_image.name

        except Exception as e:
            result.error = str(e)
            self.console.error(f"Conversion failed: {e}")

        finally:
            # Cleanup
            if self.config.cleanup:
                self._cleanup_resources()

            result.duration_seconds = time.time() - start_time

            # Final summary
            duration_str = self._format_duration(result.duration_seconds)
            self.console.final_summary(
                success=result.success,
                image_id=result.image_id,
                image_name=result.image_name,
                duration=duration_str,
                error=result.error,
            )

        return result

    def _step_create_environment(self) -> str:
        """Step 1: Create isolated build environment."""
        self.console.step("Creating Isolated Build Environment")

        self.console.info(f"Creating compartment: {self.build_id}")

        # For now, use tenancy as compartment (can be extended to create isolated compartment)
        compartment_id = self.config.oci.compartment_ocid or self.config.oci.tenancy_ocid

        # Create isolated network
        self.console.info("Creating VCN...")
        self._isolated_network = self.network.create_isolated_environment(
            compartment_id=compartment_id,
            build_id=self.build_id,
        )
        self.console.success("VCN created")
        self.console.success("Internet gateway created")
        self.console.success("Subnet created")

        self.console.step_complete()
        return compartment_id

    def _step_preflight_checks(self) -> None:
        """Step 2: Pre-flight checks."""
        self.console.step("Pre-flight Checks")

        self.console.info("Checking required tools...")

        # Check qemu-img
        found, version = DiskConverter.check_qemu_img()
        if found:
            self.console.success(f"qemu-img found: {version}")
        else:
            raise RuntimeError(f"qemu-img not found: {version}")

        # Check Packer
        found, version = PackerBuilder.check_packer()
        if found:
            self.console.success(f"Packer found: {version}")
        else:
            raise RuntimeError(f"Packer not found: {version}")

        # Verify OCI connectivity
        self.console.info("Validating OCI configuration...")
        namespace = self.oci_client.get_namespace()
        self.console.success(f"OCI connectivity verified (namespace: {namespace})")

        self.console.step_complete()

    def _step_config_summary(self) -> None:
        """Step 3: Configuration summary."""
        self.console.step("Configuration Summary")

        self.console.info("Source")
        self.console.detail(f"OVA File:     {self.ova_path}")
        self.console.detail(f"OVA Size:     {DiskConverter.format_size(self.ova_path.stat().st_size)}")

        self.console.info("Target")
        self.console.detail(f"Image Name:   {self.config.image.name}")
        self.console.detail(f"Region:       {self.config.oci.region}")

        self.console.info("Configuration")
        self.console.detail(f"OS:           {self.config.image.os_type} {self.config.image.os_version}")
        self.console.detail(f"SSH User:     {self.config.ssh.user}")
        self.console.detail(f"Hardening:    CIS {self.config.hardening.level}")

        self.console.step_complete()

    def _step_extract_ova(self) -> DiskConverter:
        """Step 4: Extract OVA archive."""
        self.console.step("Extracting OVA Archive")

        disk_converter = DiskConverter()
        self.console.info(f"Working directory: {disk_converter.work_dir}")

        self.console.info("Extracting OVA contents...")
        extracted = disk_converter.extract_ova(
            self.ova_path,
            progress_callback=lambda msg: self.console.detail(msg),
        )

        self.console.success("Extraction completed")

        if not extracted.vmdk_file:
            raise RuntimeError("No VMDK file found in OVA archive")

        if not extracted.vmdk_file.exists():
            raise RuntimeError(f"VMDK file not found: {extracted.vmdk_file}")

        self.console.info(f"Found VMDK: {extracted.vmdk_file.name}")
        self.console.detail(
            f"VMDK Size: {DiskConverter.format_size(extracted.vmdk_file.stat().st_size)}"
        )

        self.console.step_complete()
        return disk_converter

    def _step_convert_disk(self, disk_converter: DiskConverter) -> Path:
        """Step 5: Convert VMDK to QCOW2."""
        self.console.step("Converting VMDK to QCOW2")

        # Find VMDK file
        vmdk_files = list(disk_converter.work_dir.glob("*.vmdk"))
        if not vmdk_files:
            raise RuntimeError("No VMDK file found in OVA")

        vmdk_path = vmdk_files[0]

        self.console.info("Converting disk image...")
        self.console.wait("This may take several minutes for large images...")

        with self.console.progress_bar() as progress:
            task = progress.add_task("Converting...", total=100)

            def update_progress(percent):
                progress.update(task, completed=percent)

            converted = disk_converter.convert_vmdk_to_qcow2(
                vmdk_path,
                progress_callback=update_progress,
            )

        self.console.success("Conversion completed")
        self.console.detail(f"QCOW2 Size: {DiskConverter.format_size(converted.size_bytes)}")

        # Cleanup VMDK
        self.console.info("Cleaning up VMDK to save disk space...")
        disk_converter.cleanup_vmdk(vmdk_path)
        self.console.success("VMDK removed")

        self.console.step_complete()
        return converted.qcow2_file

    def _step_upload_image(self, qcow2_path: Path, compartment_id: str) -> None:
        """Step 6: Upload to Object Storage."""
        self.console.step("Uploading to OCI Object Storage")

        # Create bucket
        self._bucket_name = f"ova-import-{datetime.now().strftime('%Y%m%d_%H%M%S')}"
        self.console.info("Creating temporary bucket...")
        self.console.detail(f"Bucket:     {self._bucket_name}")

        self.storage.create_bucket(
            self._bucket_name,
            compartment_id=self.config.oci.tenancy_ocid,  # Use tenancy for stable IAM
        )
        self.console.success("Bucket created")

        # Upload QCOW2
        object_name = f"{self.ova_path.stem}-{datetime.now().strftime('%Y%m%d_%H%M%S')}.qcow2"
        file_size = qcow2_path.stat().st_size

        self.console.info("Uploading QCOW2 file...")
        self.console.detail(f"Object:     {object_name}")
        self.console.detail(f"Size:       {DiskConverter.format_size(file_size)}")

        with self.console.download_progress() as progress:
            task = progress.add_task("Uploading...", total=file_size)

            def update_progress(uploaded, total):
                progress.update(task, completed=uploaded)

            self.storage.upload_file(
                self._bucket_name,
                object_name,
                qcow2_path,
                progress_callback=update_progress,
            )

        self.console.success("Upload completed")

        # Store object name for import
        self._object_name = object_name

        self.console.step_complete()

    def _step_import_image(self, compartment_id: str):
        """Step 7: Import as OCI custom image."""
        self.console.step("Importing as OCI Custom Image")

        base_image_name = f"{self.config.image.name}-base"

        self.console.info("Creating custom image...")
        self.console.detail(f"Name:         {base_image_name}")
        self.console.detail(f"OS:           {self.config.image.os_type}")
        self.console.detail(f"Version:      {self.config.image.os_version}")
        self.console.detail(f"Launch Mode:  {self.config.image.launch_mode}")

        # Build tags
        tags = {
            "source": "ova-converter",
            "source_file": self.ova_path.name,
            "import_date": datetime.now().strftime("%Y-%m-%d"),
            "cis_hardening": self.config.hardening.level,
        }

        image = self.compute.import_image_from_object(
            compartment_id=compartment_id,
            bucket_name=self._bucket_name,
            object_name=self._object_name,
            image_name=base_image_name,
            os_type=self.config.image.os_type,
            os_version=self.config.image.os_version,
            launch_mode=self.config.image.launch_mode,
            tags=tags,
        )
        self._base_image_id = image.id

        self.console.success("Image import initiated")
        self.console.detail(f"Image OCID: {image.id}")

        # Wait for image
        self.console.info("Waiting for image to become available...")
        self.console.wait("This typically takes 10-15 minutes...")

        image = self.compute.wait_for_image(image.id)
        self.console.success(f"Image available")

        self.console.step_complete()
        return image

    def _step_apply_hardening(self, base_image_id: str, compartment_id: str):
        """Step 8: Apply CIS hardening with Packer."""
        self.console.step("Applying CIS Benchmark Hardening")

        # Verify SSH if requested
        if self.config.verify_ssh:
            self._verify_ssh_connectivity(base_image_id, compartment_id)

        # Skip hardening if requested
        if self.config.hardening.skip:
            self.console.warning("Hardening skipped by user request")
            self.console.step_complete()
            # Return base image info
            return type("Image", (), {"id": base_image_id, "name": self.config.image.name})()

        # Run Packer
        final_image_name = self.config.image.name
        if self.config.image.add_timestamp:
            final_image_name += f"-{datetime.now().strftime('%Y%m%d%H%M%S')}"

        self.console.info("Running Packer build...")

        # Determine user_data file for SSH fix
        user_data_file = None
        if self.config.fix_ssh:
            user_data_file = self.scripts_dir / "cloud-init" / "fix-ssh-boot.yaml"

        packer = PackerBuilder(self.config, self.scripts_dir)
        packer_result = packer.build(
            base_image_id=base_image_id,
            subnet_id=self._isolated_network.subnet_id,
            availability_domain=self._isolated_network.availability_domain,
            image_name=final_image_name,
            compartment_id=compartment_id,
            user_data_file=user_data_file,
            output_callback=lambda line: self.console.detail(line),
        )

        if not packer_result.success:
            raise RuntimeError(f"Packer build failed: {packer_result.error}")

        self.console.success("Packer build completed")
        self.console.detail(f"Final Image OCID: {packer_result.image_id}")

        self.console.step_complete()

        return type("Image", (), {
            "id": packer_result.image_id,
            "name": final_image_name,
        })()

    def _verify_ssh_connectivity(self, image_id: str, compartment_id: str) -> None:
        """Verify SSH connectivity to base image."""
        self.console.info("Verifying SSH connectivity before Packer build...")

        # Launch test instance
        self.console.info("Launching test instance for SSH verification...")

        # Determine user_data for cloud-init SSH fix
        user_data_file = None
        if self.config.fix_ssh:
            user_data_file = self.scripts_dir / "cloud-init" / "fix-ssh-boot.yaml"
            self.console.detail("Injecting cloud-init SSH fix into test instance")

        instance = self.compute.launch_instance(
            compartment_id=compartment_id,
            availability_domain=self._isolated_network.availability_domain,
            subnet_id=self._isolated_network.subnet_id,
            image_id=image_id,
            instance_name=f"ssh-verify-{self.build_id}",
            shape=self.config.shape,
            user_data_file=user_data_file,
        )
        self._test_instance_id = instance.id

        # Wait for instance
        instance = self.compute.wait_for_instance(instance.id)
        self.console.detail(f"Test instance IP: {instance.public_ip}")
        self.console.detail("Waiting 30s for instance to boot...")
        time.sleep(30)

        # Verify SSH
        self.console.info("Checking if SSH port 22 is listening...")
        verifier = SSHVerifier(
            host=instance.public_ip,
            username=self.config.ssh.user,
            password=self.config.ssh.password,
        )

        def port_callback(attempt, max_attempts):
            self.console.detail(f"Port check attempt {attempt}/{max_attempts} - not listening yet...")

        port_open, attempts = verifier.wait_for_port(
            max_attempts=12,
            delay_seconds=10,
            callback=port_callback,
        )

        # Terminate test instance
        self.console.info("Terminating test instance...")
        self.compute.terminate_instance(instance.id)
        self._test_instance_id = None

        if not port_open:
            raise RuntimeError(
                f"SSH port 22 is NOT listening after {attempts} attempts. "
                "The image may need SSH enabled. Try using --fix-ssh flag or "
                "manually fix the image before import."
            )

        self.console.success("SSH port 22 is listening")

    def _step_finalize(self, final_image_id: str) -> None:
        """Step 9: Finalize and cleanup."""
        self.console.step("Finalizing")

        self.console.info("Build complete!")
        self.console.detail(f"Final Image OCID: {final_image_id}")

        self.console.step_complete()

    def _cleanup_resources(self) -> None:
        """Clean up temporary resources."""
        self.console.info("Cleaning up temporary resources...")
        cleanup_errors = []

        # Terminate test instance if still running
        if self._test_instance_id:
            try:
                self.compute.terminate_instance(self._test_instance_id)
            except Exception as e:
                cleanup_errors.append(f"Failed to terminate test instance: {e}")

        # Delete base image (keep only final hardened image)
        if self._base_image_id:
            try:
                self.compute.delete_image(self._base_image_id)
            except Exception as e:
                cleanup_errors.append(f"Failed to delete base image: {e}")

        # Delete bucket and objects
        if self._bucket_name:
            try:
                self.storage.delete_bucket(self._bucket_name, force=True)
            except Exception as e:
                cleanup_errors.append(f"Failed to delete bucket: {e}")

        # Delete isolated network
        if self._isolated_network:
            try:
                self.network.delete_isolated_environment(self._isolated_network)
            except Exception as e:
                cleanup_errors.append(f"Failed to delete network: {e}")

        # Report cleanup errors as warnings (don't fail the build)
        for error in cleanup_errors:
            self.console.warning(error)

    @staticmethod
    def _format_duration(seconds: float) -> str:
        """Format duration in human readable format."""
        if seconds < 60:
            return f"{seconds:.0f}s"
        elif seconds < 3600:
            minutes = int(seconds // 60)
            secs = int(seconds % 60)
            return f"{minutes}m {secs}s"
        else:
            hours = int(seconds // 3600)
            minutes = int((seconds % 3600) // 60)
            return f"{hours}h {minutes}m"
