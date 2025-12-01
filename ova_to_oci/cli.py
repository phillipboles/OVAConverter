"""CLI interface using Typer."""

import sys
from pathlib import Path
from typing import Optional

import typer
from rich.console import Console

from . import __version__
from .config import load_config, OCIConfig
from .converter import OVAConverter

app = typer.Typer(
    name="ova-to-oci",
    help="Convert OVA files to OCI Custom Images with CIS Benchmark Hardening",
    add_completion=False,
)

console = Console()


def version_callback(value: bool):
    if value:
        console.print(f"ova-to-oci version {__version__}")
        raise typer.Exit()


@app.command()
def convert(
    ova_file: Path = typer.Argument(
        ...,
        help="Path to OVA file to convert",
        exists=True,
        file_okay=True,
        dir_okay=False,
        readable=True,
    ),
    name: str = typer.Option(
        ...,
        "--name",
        "-n",
        help="Display name for the OCI custom image",
    ),
    os_type: str = typer.Option(
        "Debian GNU/Linux",
        "--os-type",
        help="Operating system type",
    ),
    os_version: str = typer.Option(
        "12",
        "--os-version",
        help="Operating system version",
    ),
    no_timestamp: bool = typer.Option(
        False,
        "--no-timestamp",
        help="Don't add timestamp to image name",
    ),
    verify_ssh: bool = typer.Option(
        False,
        "--verify-ssh",
        help="Verify SSH connectivity before Packer build",
    ),
    fix_ssh: bool = typer.Option(
        False,
        "--fix-ssh",
        help="Use cloud-init to fix SSH at boot (requires cloud-init in image)",
    ),
    skip_hardening: bool = typer.Option(
        False,
        "--skip-hardening",
        help="Skip CIS hardening step",
    ),
    hardening_level: str = typer.Option(
        "level-1",
        "--hardening-level",
        help="CIS hardening level (level-1 or level-2)",
    ),
    ssh_user: str = typer.Option(
        "root",
        "--ssh-user",
        help="SSH username for Packer",
    ),
    ssh_password: str = typer.Option(
        "packer",
        "--ssh-password",
        help="SSH password for Packer",
    ),
    shape: str = typer.Option(
        "VM.Standard.E4.Flex",
        "--shape",
        help="OCI compute shape for build instances",
    ),
    no_cleanup: bool = typer.Option(
        False,
        "--no-cleanup",
        help="Don't cleanup temporary resources after build",
    ),
    version: bool = typer.Option(
        False,
        "--version",
        "-v",
        callback=version_callback,
        is_eager=True,
        help="Show version and exit",
    ),
):
    """
    Convert an OVA file to an OCI Custom Image with CIS hardening.

    Example:
        ova-to-oci ./myimage.ova --name "My Custom Image"
    """
    try:
        # Load configuration
        config = load_config(
            ova_path=ova_file,
            name=name,
            os_type=os_type,
            os_version=os_version,
            no_timestamp=no_timestamp,
            verify_ssh=verify_ssh,
            fix_ssh=fix_ssh,
            skip_hardening=skip_hardening,
            hardening_level=hardening_level,
            ssh_user=ssh_user,
            ssh_password=ssh_password,
            shape=shape,
            cleanup=not no_cleanup,
        )

        # Run conversion
        converter = OVAConverter(ova_file, config)
        result = converter.convert()

        # Exit with appropriate code
        sys.exit(0 if result.success else 1)

    except Exception as e:
        console.print(f"[red]Error:[/red] {e}")
        sys.exit(1)


@app.command()
def check():
    """Check if all required tools are installed."""
    from .utils.disk import DiskConverter
    from .packer.builder import PackerBuilder

    console.print("[bold]Checking required tools...[/bold]\n")

    all_good = True

    # Check qemu-img
    found, version = DiskConverter.check_qemu_img()
    if found:
        console.print(f"[green]✓[/green] qemu-img: {version}")
    else:
        console.print(f"[red]✗[/red] qemu-img: {version}")
        all_good = False

    # Check Packer
    found, version = PackerBuilder.check_packer()
    if found:
        console.print(f"[green]✓[/green] Packer: {version}")
    else:
        console.print(f"[red]✗[/red] Packer: {version}")
        all_good = False

    # Check OCI CLI / SDK
    try:
        import oci
        console.print(f"[green]✓[/green] OCI SDK: {oci.__version__}")
    except ImportError:
        console.print("[red]✗[/red] OCI SDK: Not installed")
        all_good = False

    # Check OCI config
    try:
        config = OCIConfig()
        console.print(f"[green]✓[/green] OCI Config: Tenancy found")
    except Exception as e:
        console.print(f"[yellow]![/yellow] OCI Config: {e}")

    console.print()
    if all_good:
        console.print("[green]All required tools are installed![/green]")
    else:
        console.print("[red]Some required tools are missing.[/red]")
        sys.exit(1)


@app.command()
def cleanup(
    build_id: str = typer.Argument(
        ...,
        help="Build ID to cleanup (e.g., ova_build_20231128_143052)",
    ),
):
    """Cleanup resources from a failed or incomplete build."""
    console.print(f"[bold]Cleaning up resources for build: {build_id}[/bold]\n")

    try:
        config = OCIConfig()
        from .oci.client import OCIClient
        from .oci.network import NetworkManager
        from .oci.storage import StorageManager

        client = OCIClient(config)
        network = NetworkManager(client)
        storage = StorageManager(client)

        # Find and delete bucket
        bucket_name = f"ova-import-{build_id.replace('ova_build_', '')}"
        try:
            storage.delete_bucket(bucket_name, force=True)
            console.print(f"[green]✓[/green] Deleted bucket: {bucket_name}")
        except Exception as e:
            console.print(f"[yellow]![/yellow] Bucket not found: {bucket_name}")

        console.print("\n[green]Cleanup complete![/green]")

    except Exception as e:
        console.print(f"[red]Error:[/red] {e}")
        sys.exit(1)


def main():
    """Main entry point."""
    app()


if __name__ == "__main__":
    main()
