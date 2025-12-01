#!/bin/bash
# ========================================================================================
# Share OCI Custom Image with Subtenant Compartment
# ========================================================================================
# Creates IAM policies to share a custom image with another compartment
#
# Usage:
#   ./share-image.sh <image-name> <target-compartment-ocid> <source-compartment-ocid> <region>
#
# ========================================================================================

set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[SHARE]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[SHARE]${NC} $1"; }
log_error() { echo -e "${RED}[SHARE]${NC} $1"; }
log_step() { echo -e "${BLUE}[SHARE]${NC} $1"; }

# Arguments
IMAGE_NAME="${1:-}"
TARGET_COMPARTMENT="${2:-}"
SOURCE_COMPARTMENT="${3:-}"
REGION="${4:-us-ashburn-1}"

if [ -z "$IMAGE_NAME" ] || [ -z "$TARGET_COMPARTMENT" ] || [ -z "$SOURCE_COMPARTMENT" ]; then
    log_error "Usage: $0 <image-name> <target-compartment-ocid> <source-compartment-ocid> [region]"
    exit 1
fi

log_step "Sharing image '$IMAGE_NAME' with compartment"
log_info "Target compartment: $TARGET_COMPARTMENT"
log_info "Source compartment: $SOURCE_COMPARTMENT"
log_info "Region: $REGION"

# ========================================================================================
# Find the image OCID
# ========================================================================================

log_step "Looking up image OCID..."

IMAGE_OCID=$(oci compute image list \
    --compartment-id "$SOURCE_COMPARTMENT" \
    --display-name "$IMAGE_NAME" \
    --region "$REGION" \
    --query 'data[0].id' \
    --raw-output 2>/dev/null)

if [ -z "$IMAGE_OCID" ] || [ "$IMAGE_OCID" = "null" ]; then
    log_error "Image not found: $IMAGE_NAME"
    log_error "Searching in compartment: $SOURCE_COMPARTMENT"
    exit 1
fi

log_info "Found image OCID: $IMAGE_OCID"

# ========================================================================================
# Get image details
# ========================================================================================

log_step "Retrieving image details..."

IMAGE_DETAILS=$(oci compute image get \
    --image-id "$IMAGE_OCID" \
    --region "$REGION")

IMAGE_STATE=$(echo "$IMAGE_DETAILS" | jq -r '.data."lifecycle-state"')
IMAGE_SIZE=$(echo "$IMAGE_DETAILS" | jq -r '.data."size-in-mbs"')

log_info "Image state: $IMAGE_STATE"
log_info "Image size: ${IMAGE_SIZE}MB"

if [ "$IMAGE_STATE" != "AVAILABLE" ]; then
    log_error "Image is not in AVAILABLE state. Current state: $IMAGE_STATE"
    exit 1
fi

# ========================================================================================
# Get compartment details
# ========================================================================================

log_step "Looking up compartment details..."

# Get source compartment name
SOURCE_COMPARTMENT_NAME=$(oci iam compartment get \
    --compartment-id "$SOURCE_COMPARTMENT" \
    --query 'data.name' \
    --raw-output 2>/dev/null || echo "unknown")

# Get target compartment name
TARGET_COMPARTMENT_NAME=$(oci iam compartment get \
    --compartment-id "$TARGET_COMPARTMENT" \
    --query 'data.name' \
    --raw-output 2>/dev/null || echo "unknown")

log_info "Source compartment: $SOURCE_COMPARTMENT_NAME"
log_info "Target compartment: $TARGET_COMPARTMENT_NAME"

# ========================================================================================
# Generate IAM Policy Statements
# ========================================================================================

log_step "Generating IAM policy statements..."

POLICY_STATEMENTS=$(cat <<EOF
# ========================================================================================
# IAM Policy for Image Sharing
# ========================================================================================
# Add these policy statements to allow the target compartment to use the shared image
#
# Image: $IMAGE_NAME
# Image OCID: $IMAGE_OCID
# Source Compartment: $SOURCE_COMPARTMENT_NAME ($SOURCE_COMPARTMENT)
# Target Compartment: $TARGET_COMPARTMENT_NAME ($TARGET_COMPARTMENT)
# ========================================================================================

# Option 1: Allow specific group to use the image
Allow group <target-group-name> to read compute-images in compartment $SOURCE_COMPARTMENT_NAME where target.resource.id = '$IMAGE_OCID'
Allow group <target-group-name> to use compute-images in compartment $SOURCE_COMPARTMENT_NAME where target.resource.id = '$IMAGE_OCID'

# Option 2: Allow any user in target compartment to use the image
Allow any-user to read compute-images in compartment $SOURCE_COMPARTMENT_NAME where all {target.resource.id = '$IMAGE_OCID', request.principal.compartment.id = '$TARGET_COMPARTMENT'}
Allow any-user to use compute-images in compartment $SOURCE_COMPARTMENT_NAME where all {target.resource.id = '$IMAGE_OCID', request.principal.compartment.id = '$TARGET_COMPARTMENT'}

# Option 3: Allow dynamic group (for compute instances in target compartment)
Allow dynamic-group <target-dynamic-group> to read compute-images in compartment $SOURCE_COMPARTMENT_NAME where target.resource.id = '$IMAGE_OCID'
Allow dynamic-group <target-dynamic-group> to use compute-images in compartment $SOURCE_COMPARTMENT_NAME where target.resource.id = '$IMAGE_OCID'

EOF
)

echo "$POLICY_STATEMENTS"

# ========================================================================================
# Save policy to file
# ========================================================================================

POLICY_FILE="/tmp/image-share-policy-$(date +%s).txt"
echo "$POLICY_STATEMENTS" > "$POLICY_FILE"

log_info "Policy statements saved to: $POLICY_FILE"

# ========================================================================================
# Attempt to create policy (requires appropriate permissions)
# ========================================================================================

log_step "Attempting to create IAM policy..."

# Get tenancy OCID
TENANCY_OCID=$(oci iam compartment list \
    --query 'data[?"compartment-id"==null].id | [0]' \
    --raw-output 2>/dev/null || echo "")

if [ -z "$TENANCY_OCID" ]; then
    log_warn "Could not determine tenancy OCID - skipping automatic policy creation"
    log_warn "Please manually create the policy using the statements above"
else
    POLICY_NAME="image-share-$(echo "$IMAGE_OCID" | tail -c 12)"

    # Check if policy already exists
    EXISTING_POLICY=$(oci iam policy list \
        --compartment-id "$TENANCY_OCID" \
        --name "$POLICY_NAME" \
        --query 'data[0].id' \
        --raw-output 2>/dev/null || echo "")

    if [ -n "$EXISTING_POLICY" ] && [ "$EXISTING_POLICY" != "null" ]; then
        log_info "Policy already exists: $POLICY_NAME"
        log_info "Policy OCID: $EXISTING_POLICY"
    else
        # Try to create policy
        log_info "Creating policy: $POLICY_NAME"

        POLICY_CREATE_RESULT=$(oci iam policy create \
            --compartment-id "$TENANCY_OCID" \
            --name "$POLICY_NAME" \
            --description "Allow access to shared image: $IMAGE_NAME" \
            --statements "[\"Allow any-user to read compute-images in compartment id $SOURCE_COMPARTMENT where all {target.resource.id = '$IMAGE_OCID', request.principal.compartment.id = '$TARGET_COMPARTMENT'}\", \"Allow any-user to use compute-images in compartment id $SOURCE_COMPARTMENT where all {target.resource.id = '$IMAGE_OCID', request.principal.compartment.id = '$TARGET_COMPARTMENT'}\"]" \
            2>&1) || true

        if echo "$POLICY_CREATE_RESULT" | grep -q '"id"'; then
            POLICY_OCID=$(echo "$POLICY_CREATE_RESULT" | jq -r '.data.id')
            log_info "Policy created successfully!"
            log_info "Policy OCID: $POLICY_OCID"
        else
            log_warn "Could not create policy automatically"
            log_warn "This may require administrator privileges"
            log_warn "Please create the policy manually using the statements above"
            log_warn ""
            log_warn "Error: $POLICY_CREATE_RESULT"
        fi
    fi
fi

# ========================================================================================
# Output summary
# ========================================================================================

log_info ""
log_info "=========================================="
log_info "Image Sharing Configuration Complete"
log_info "=========================================="
log_info ""
log_info "Image Name: $IMAGE_NAME"
log_info "Image OCID: $IMAGE_OCID"
log_info ""
log_info "To launch an instance using this image from the target compartment:"
log_info ""
log_info "oci compute instance launch \\"
log_info "  --compartment-id $TARGET_COMPARTMENT \\"
log_info "  --image-id $IMAGE_OCID \\"
log_info "  --shape VM.Standard.E4.Flex \\"
log_info "  --shape-config '{\"ocpus\":2,\"memoryInGBs\":8}' \\"
log_info "  --availability-domain <AD-name> \\"
log_info "  --subnet-id <subnet-ocid> \\"
log_info "  --display-name 'instance-from-shared-image'"
log_info ""

exit 0
