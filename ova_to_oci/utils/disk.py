"""Disk image extraction and conversion utilities."""

import subprocess
import tarfile
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Optional


@dataclass
class ExtractedOVA:
    """Represents an extracted OVA archive."""

    work_dir: Path
    vmdk_file: Optional[Path] = None
    ovf_file: Optional[Path] = None
    manifest_file: Optional[Path] = None
    nvram_file: Optional[Path] = None
    iso_files: list = None

    def __post_init__(self):
        if self.iso_files is None:
            self.iso_files = []


@dataclass
class ConvertedDisk:
    """Represents a converted disk image."""

    qcow2_file: Path
    size_bytes: int


class DiskConverter:
    """Handles OVA extraction and disk image conversion."""

    def __init__(self, work_dir: Optional[Path] = None):
        self.work_dir = work_dir or Path(tempfile.mkdtemp(prefix="ova-convert-"))
        self.work_dir.mkdir(parents=True, exist_ok=True)

    def extract_ova(
        self,
        ova_path: Path,
        progress_callback: Optional[Callable[[str], None]] = None,
    ) -> ExtractedOVA:
        """Extract OVA archive to work directory.

        Security: Validates archive members to prevent path traversal attacks.
        """
        if not ova_path.exists():
            raise FileNotFoundError(f"OVA file not found: {ova_path}")

        if ova_path.stat().st_size == 0:
            raise ValueError(f"OVA file is empty: {ova_path}")

        extracted = ExtractedOVA(work_dir=self.work_dir)

        with tarfile.open(ova_path, "r") as tar:
            for member in tar.getmembers():
                # Security: Prevent path traversal attacks
                member_path = Path(member.name)
                if member_path.is_absolute() or ".." in member_path.parts:
                    raise ValueError(f"Invalid archive member path: {member.name}")

                # Security: Ensure extraction stays within work_dir
                target_path = (self.work_dir / member.name).resolve()
                if not str(target_path).startswith(str(self.work_dir.resolve())):
                    raise ValueError(f"Path traversal detected: {member.name}")

                if progress_callback:
                    progress_callback(f"Extracting: {member.name}")

                tar.extract(member, self.work_dir)
                extracted_path = self.work_dir / member.name

                # Categorize extracted files
                if member.name.endswith(".vmdk"):
                    extracted.vmdk_file = extracted_path
                elif member.name.endswith(".ovf"):
                    extracted.ovf_file = extracted_path
                elif member.name.endswith(".mf"):
                    extracted.manifest_file = extracted_path
                elif member.name.endswith(".nvram"):
                    extracted.nvram_file = extracted_path
                elif member.name.endswith(".iso"):
                    extracted.iso_files.append(extracted_path)

        return extracted

    def validate_vmdk(self, vmdk_path: Path) -> tuple[bool, str]:
        """Validate VMDK file format using qemu-img info.

        Returns (is_valid, message) tuple.
        """
        if not vmdk_path.exists():
            return False, f"VMDK file not found: {vmdk_path}"

        if vmdk_path.stat().st_size == 0:
            return False, f"VMDK file is empty: {vmdk_path}"

        try:
            result = subprocess.run(
                ["qemu-img", "info", str(vmdk_path)],
                capture_output=True,
                text=True,
                timeout=30,
            )
            if result.returncode != 0:
                return False, f"Invalid VMDK format: {result.stderr.strip()}"

            # Check that format is vmdk
            if "format: vmdk" not in result.stdout.lower():
                return False, f"File is not VMDK format: {vmdk_path}"

            return True, "VMDK file is valid"
        except subprocess.TimeoutExpired:
            return False, "VMDK validation timed out"
        except FileNotFoundError:
            return False, "qemu-img not found - cannot validate VMDK"

    def convert_vmdk_to_qcow2(
        self,
        vmdk_path: Path,
        progress_callback: Optional[Callable[[float], None]] = None,
    ) -> ConvertedDisk:
        """Convert VMDK to QCOW2 format using qemu-img."""
        # Validate VMDK before conversion
        is_valid, message = self.validate_vmdk(vmdk_path)
        if not is_valid:
            raise ValueError(message)

        qcow2_path = vmdk_path.with_suffix(".qcow2")

        # Build qemu-img command
        cmd = [
            "qemu-img",
            "convert",
            "-f", "vmdk",
            "-O", "qcow2",
            "-p",  # Show progress
            str(vmdk_path),
            str(qcow2_path),
        ]

        # Run conversion with progress parsing
        process = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            universal_newlines=True,
        )

        for line in process.stdout:
            line = line.strip()
            # Parse progress output like "(50.00/100%)"
            if "/" in line and "%" in line:
                try:
                    # Extract percentage
                    progress_str = line.replace("(", "").replace(")", "")
                    current = float(progress_str.split("/")[0])
                    if progress_callback:
                        progress_callback(current)
                except ValueError:
                    pass

        process.wait()

        if process.returncode != 0:
            raise RuntimeError(f"qemu-img conversion failed with code {process.returncode}")

        return ConvertedDisk(
            qcow2_file=qcow2_path,
            size_bytes=qcow2_path.stat().st_size,
        )

    def cleanup_vmdk(self, vmdk_path: Path) -> None:
        """Remove VMDK file to save disk space."""
        if vmdk_path.exists():
            vmdk_path.unlink()

    def cleanup_all(self) -> None:
        """Remove all files in work directory."""
        import shutil
        if self.work_dir.exists():
            shutil.rmtree(self.work_dir)

    @staticmethod
    def check_qemu_img() -> tuple[bool, str]:
        """Check if qemu-img is installed and return version."""
        try:
            result = subprocess.run(
                ["qemu-img", "--version"],
                capture_output=True,
                text=True,
            )
            if result.returncode == 0:
                version = result.stdout.split("\n")[0]
                return True, version
            return False, "qemu-img not working"
        except FileNotFoundError:
            return False, "qemu-img not found"

    @staticmethod
    def format_size(size_bytes: int) -> str:
        """Format file size in human readable format."""
        for unit in ["B", "KB", "MB", "GB", "TB"]:
            if size_bytes < 1024:
                return f"{size_bytes:.2f} {unit}"
            size_bytes /= 1024
        return f"{size_bytes:.2f} PB"
