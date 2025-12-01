"""SSH connectivity verification utilities."""

import socket
import time
from dataclasses import dataclass
from typing import Optional

import paramiko


@dataclass
class SSHVerificationResult:
    """Result of SSH verification."""

    port_open: bool
    auth_success: bool
    error: Optional[str] = None
    attempts: int = 0


class SSHVerifier:
    """Verifies SSH connectivity to instances."""

    def __init__(
        self,
        host: str,
        port: int = 22,
        username: str = "root",
        password: Optional[str] = None,
        timeout: int = 10,
    ):
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.timeout = timeout

    def check_port(self) -> bool:
        """Check if SSH port is listening."""
        try:
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.settimeout(self.timeout)
            result = sock.connect_ex((self.host, self.port))
            sock.close()
            return result == 0
        except socket.error:
            return False

    def wait_for_port(
        self,
        max_attempts: int = 12,
        delay_seconds: int = 10,
        callback=None,
    ) -> tuple[bool, int]:
        """Wait for SSH port to become available."""
        for attempt in range(1, max_attempts + 1):
            if callback:
                callback(attempt, max_attempts)

            if self.check_port():
                return True, attempt

            if attempt < max_attempts:
                time.sleep(delay_seconds)

        return False, max_attempts

    def verify_auth(self) -> tuple[bool, Optional[str]]:
        """Verify SSH authentication works."""
        try:
            client = paramiko.SSHClient()
            client.set_missing_host_key_policy(paramiko.AutoAddPolicy())

            client.connect(
                hostname=self.host,
                port=self.port,
                username=self.username,
                password=self.password,
                timeout=self.timeout,
                look_for_keys=False,
                allow_agent=False,
            )

            # Try running a simple command
            stdin, stdout, stderr = client.exec_command("echo 'SSH OK'")
            output = stdout.read().decode().strip()
            client.close()

            return output == "SSH OK", None

        except paramiko.AuthenticationException as e:
            return False, f"Authentication failed: {e}"
        except paramiko.SSHException as e:
            return False, f"SSH error: {e}"
        except socket.error as e:
            return False, f"Connection error: {e}"
        except Exception as e:
            return False, f"Unexpected error: {e}"

    def full_verification(
        self,
        max_port_attempts: int = 12,
        port_delay: int = 10,
        progress_callback=None,
    ) -> SSHVerificationResult:
        """Perform full SSH verification (port + auth)."""
        result = SSHVerificationResult(
            port_open=False,
            auth_success=False,
        )

        # Wait for port
        port_open, attempts = self.wait_for_port(
            max_attempts=max_port_attempts,
            delay_seconds=port_delay,
            callback=progress_callback,
        )
        result.port_open = port_open
        result.attempts = attempts

        if not port_open:
            result.error = f"Port {self.port} did not become available after {attempts} attempts"
            return result

        # Verify authentication
        auth_success, error = self.verify_auth()
        result.auth_success = auth_success
        if not auth_success:
            result.error = error

        return result


def generate_ssh_keypair() -> tuple[str, str]:
    """Generate an SSH keypair for Packer."""
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    # Generate private key
    private_key = rsa.generate_private_key(
        public_exponent=65537,
        key_size=4096,
    )

    # Get private key PEM
    private_pem = private_key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.TraditionalOpenSSL,
        encryption_algorithm=serialization.NoEncryption(),
    ).decode()

    # Get public key OpenSSH format
    public_key = private_key.public_key()
    public_openssh = public_key.public_bytes(
        encoding=serialization.Encoding.OpenSSH,
        format=serialization.PublicFormat.OpenSSH,
    ).decode()

    return private_pem, public_openssh
