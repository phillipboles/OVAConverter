"""OCI Object Storage management."""

import os
from pathlib import Path
from typing import Callable, Optional

import oci
from oci.object_storage import models as os_models
from oci.object_storage import UploadManager

from .client import OCIClient


class StorageManager:
    """Manages OCI Object Storage operations."""

    # Multipart threshold: 100 MB
    MULTIPART_THRESHOLD = 100 * 1024 * 1024

    # Part size: 128 MB
    PART_SIZE = 128 * 1024 * 1024

    def __init__(self, client: OCIClient):
        self.client = client
        self._namespace = None

    @property
    def namespace(self) -> str:
        """Get Object Storage namespace."""
        if self._namespace is None:
            self._namespace = self.client.get_namespace()
        return self._namespace

    def create_bucket(
        self,
        bucket_name: str,
        compartment_id: str,
        public_access: str = "NoPublicAccess",
    ) -> oci.object_storage.models.Bucket:
        """Create an Object Storage bucket."""
        os_client = self.client.object_storage

        bucket = os_client.create_bucket(
            self.namespace,
            os_models.CreateBucketDetails(
                name=bucket_name,
                compartment_id=compartment_id,
                public_access_type=public_access,
            ),
        )
        return bucket.data

    def delete_bucket(self, bucket_name: str, force: bool = True) -> None:
        """Delete a bucket and optionally all objects in it."""
        os_client = self.client.object_storage

        if force:
            # Delete all objects first
            self.delete_all_objects(bucket_name)

        os_client.delete_bucket(self.namespace, bucket_name)

    def delete_all_objects(self, bucket_name: str) -> None:
        """Delete all objects in a bucket."""
        os_client = self.client.object_storage

        # List and delete all objects
        objects = os_client.list_objects(self.namespace, bucket_name).data.objects
        for obj in objects:
            os_client.delete_object(self.namespace, bucket_name, obj.name)

    def upload_file(
        self,
        bucket_name: str,
        object_name: str,
        file_path: Path,
        progress_callback: Optional[Callable[[int, int], None]] = None,
    ) -> str:
        """Upload a file to Object Storage with multipart support."""
        os_client = self.client.object_storage
        file_size = file_path.stat().st_size

        if file_size > self.MULTIPART_THRESHOLD:
            return self._upload_multipart(
                bucket_name, object_name, file_path, progress_callback
            )
        else:
            return self._upload_simple(
                bucket_name, object_name, file_path, progress_callback
            )

    def _upload_simple(
        self,
        bucket_name: str,
        object_name: str,
        file_path: Path,
        progress_callback: Optional[Callable[[int, int], None]] = None,
    ) -> str:
        """Simple upload for small files."""
        os_client = self.client.object_storage
        file_size = file_path.stat().st_size

        with open(file_path, "rb") as f:
            response = os_client.put_object(
                self.namespace,
                bucket_name,
                object_name,
                f,
                content_length=file_size,
            )

        if progress_callback:
            progress_callback(file_size, file_size)

        return response.headers.get("etag", "")

    def _upload_multipart(
        self,
        bucket_name: str,
        object_name: str,
        file_path: Path,
        progress_callback: Optional[Callable[[int, int], None]] = None,
    ) -> str:
        """Multipart upload for large files."""
        os_client = self.client.object_storage
        file_size = file_path.stat().st_size

        # Progress tracking wrapper
        bytes_uploaded = [0]

        def progress_hook(bytes_written):
            bytes_uploaded[0] += bytes_written
            if progress_callback:
                progress_callback(bytes_uploaded[0], file_size)

        # Use UploadManager for multipart
        upload_manager = UploadManager(
            os_client,
            allow_parallel_uploads=True,
            parallel_process_count=4,
        )

        response = upload_manager.upload_file(
            self.namespace,
            bucket_name,
            object_name,
            str(file_path),
            part_size=self.PART_SIZE,
            progress_callback=progress_hook,
        )

        return response.data.etag if response.data else ""

    def get_object_url(self, bucket_name: str, object_name: str) -> str:
        """Get the URL for an object."""
        return f"https://objectstorage.{self.client.oci_config.region}.oraclecloud.com/n/{self.namespace}/b/{bucket_name}/o/{object_name}"

    def object_exists(self, bucket_name: str, object_name: str) -> bool:
        """Check if an object exists."""
        try:
            self.client.object_storage.head_object(
                self.namespace, bucket_name, object_name
            )
            return True
        except oci.exceptions.ServiceError as e:
            if e.status == 404:
                return False
            raise
