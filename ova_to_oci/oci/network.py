"""OCI Network management for isolated build environments."""

from dataclasses import dataclass
from typing import Optional

import oci
from oci.core import models as core_models

from .client import OCIClient


@dataclass
class IsolatedNetwork:
    """Represents an isolated network environment for builds."""

    compartment_id: str
    vcn_id: str
    subnet_id: str
    internet_gateway_id: str
    route_table_id: str
    security_list_id: str
    availability_domain: str


class NetworkManager:
    """Manages OCI network resources for isolated builds."""

    def __init__(self, client: OCIClient):
        self.client = client

    def create_isolated_environment(
        self,
        compartment_id: str,
        build_id: str,
        cidr_block: str = "10.0.0.0/16",
    ) -> IsolatedNetwork:
        """Create an isolated VCN with internet access for builds."""

        vcn_name = f"vcn-{build_id}"
        vn_client = self.client.virtual_network

        # Create VCN
        vcn_response = vn_client.create_vcn(
            core_models.CreateVcnDetails(
                compartment_id=compartment_id,
                display_name=vcn_name,
                cidr_block=cidr_block,
                dns_label=f"vcn{build_id[:8]}".replace("-", "").replace("_", "")[:15],
            )
        )
        vcn = vcn_response.data

        # Wait for VCN to be available
        vcn = oci.wait_until(
            vn_client,
            vn_client.get_vcn(vcn.id),
            "lifecycle_state",
            "AVAILABLE",
        ).data

        # Create Internet Gateway
        ig_response = vn_client.create_internet_gateway(
            core_models.CreateInternetGatewayDetails(
                compartment_id=compartment_id,
                vcn_id=vcn.id,
                display_name=f"ig-{build_id}",
                is_enabled=True,
            )
        )
        ig = ig_response.data

        # Wait for IG
        ig = oci.wait_until(
            vn_client,
            vn_client.get_internet_gateway(ig.id),
            "lifecycle_state",
            "AVAILABLE",
        ).data

        # Update route table with internet gateway
        route_table_id = vcn.default_route_table_id
        vn_client.update_route_table(
            route_table_id,
            core_models.UpdateRouteTableDetails(
                route_rules=[
                    core_models.RouteRule(
                        network_entity_id=ig.id,
                        destination="0.0.0.0/0",
                        destination_type="CIDR_BLOCK",
                    )
                ]
            ),
        )

        # Update security list to allow SSH and all egress
        security_list_id = vcn.default_security_list_id
        vn_client.update_security_list(
            security_list_id,
            core_models.UpdateSecurityListDetails(
                ingress_security_rules=[
                    # SSH
                    core_models.IngressSecurityRule(
                        source="0.0.0.0/0",
                        source_type="CIDR_BLOCK",
                        protocol="6",  # TCP
                        tcp_options=core_models.TcpOptions(
                            destination_port_range=core_models.PortRange(
                                min=22, max=22
                            )
                        ),
                    ),
                    # ICMP
                    core_models.IngressSecurityRule(
                        source="0.0.0.0/0",
                        source_type="CIDR_BLOCK",
                        protocol="1",  # ICMP
                        icmp_options=core_models.IcmpOptions(type=3, code=4),
                    ),
                ],
                egress_security_rules=[
                    core_models.EgressSecurityRule(
                        destination="0.0.0.0/0",
                        destination_type="CIDR_BLOCK",
                        protocol="all",
                    )
                ],
            ),
        )

        # Get availability domain
        ads = self.client.get_availability_domains(compartment_id)
        ad = ads[0].name if ads else None

        # Create subnet
        subnet_response = vn_client.create_subnet(
            core_models.CreateSubnetDetails(
                compartment_id=compartment_id,
                vcn_id=vcn.id,
                display_name=f"subnet-{build_id}",
                cidr_block="10.0.1.0/24",
                availability_domain=ad,
                route_table_id=route_table_id,
                security_list_ids=[security_list_id],
                dns_label=f"sub{build_id[:8]}".replace("-", "").replace("_", "")[:15],
            )
        )
        subnet = subnet_response.data

        # Wait for subnet
        subnet = oci.wait_until(
            vn_client,
            vn_client.get_subnet(subnet.id),
            "lifecycle_state",
            "AVAILABLE",
        ).data

        return IsolatedNetwork(
            compartment_id=compartment_id,
            vcn_id=vcn.id,
            subnet_id=subnet.id,
            internet_gateway_id=ig.id,
            route_table_id=route_table_id,
            security_list_id=security_list_id,
            availability_domain=ad,
        )

    def delete_isolated_environment(self, network: IsolatedNetwork) -> None:
        """Delete all resources in an isolated network environment."""
        vn_client = self.client.virtual_network

        try:
            # Delete subnet
            vn_client.delete_subnet(network.subnet_id)
            oci.wait_until(
                vn_client,
                vn_client.get_subnet(network.subnet_id),
                "lifecycle_state",
                "TERMINATED",
                succeed_on_not_found=True,
            )
        except oci.exceptions.ServiceError:
            pass

        try:
            # Delete internet gateway
            vn_client.delete_internet_gateway(network.internet_gateway_id)
            oci.wait_until(
                vn_client,
                vn_client.get_internet_gateway(network.internet_gateway_id),
                "lifecycle_state",
                "TERMINATED",
                succeed_on_not_found=True,
            )
        except oci.exceptions.ServiceError:
            pass

        try:
            # Delete VCN
            vn_client.delete_vcn(network.vcn_id)
            oci.wait_until(
                vn_client,
                vn_client.get_vcn(network.vcn_id),
                "lifecycle_state",
                "TERMINATED",
                succeed_on_not_found=True,
            )
        except oci.exceptions.ServiceError:
            pass
