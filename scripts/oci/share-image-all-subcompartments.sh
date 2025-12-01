#!/bin/bash
# ========================================================================================
# Share OCI Custom Image with All Sub-Compartments (Multi-Region Support)
# ========================================================================================
# Shares a custom image with all sub-compartments under a given parent compartment.
# Supports sharing across all OCI regions in the tenancy.
#
# Usage:
#   ./share-image-all-subcompartments.sh <image-name> <parent-compartment-ocid> [options]
#
# Options:
#   --source-compartment=OCID    Compartment where the image resides (default: parent)
#   --region=REGION              OCI region (default: us-ashburn-1)
#   --all-regions                Share across all subscribed regions (copies image first)
#   --regions=REGION1,REGION2    Share in specific regions (comma-separated)
#   --recursive                  Include nested sub-compartments (default: direct only)
#   --dry-run                    Show what would be done without making changes
#   --parallel=N                 Run N shares in parallel (default: 1)
#   --skip-copy                  Skip image copy, only share where image already exists
#
# Examples:
#   ./share-image-all-subcompartments.sh "My-Image" ocid1.compartment.oc1..xxx --all-regions
#   ./share-image-all-subcompartments.sh "My-Image" ocid1.tenancy.oc1..xxx --recursive --all-regions
#   ./share-image-all-subcompartments.sh "My-Image" ocid1.compartment.oc1..xxx --regions=us-ashburn-1,us-phoenix-1
#
# ========================================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

# Logging functions
log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_step() { echo -e "\n${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"; echo -e "${BLUE}[STEP]${NC} ${BOLD}$1${NC}"; echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"; }
log_substep() { echo -e "  ${CYAN}→${NC} $1"; }
log_detail() { echo -e "    ${DIM}$1${NC}"; }
log_success() { echo -e "  ${GREEN}✓${NC} $1"; }
log_skip() { echo -e "  ${YELLOW}○${NC} $1"; }
log_fail() { echo -e "  ${RED}✗${NC} $1"; }
log_region() { echo -e "\n  ${MAGENTA}[REGION: $1]${NC}"; }

# Default values
IMAGE_NAME=""
PARENT_COMPARTMENT=""
SOURCE_COMPARTMENT=""
SOURCE_REGION="us-ashburn-1"
ALL_REGIONS=false
SPECIFIC_REGIONS=""
RECURSIVE=false
DRY_RUN=false
PARALLEL=1
SKIP_COPY=false

# Counters
TOTAL_REGIONS=0
TOTAL_COMPARTMENTS=0
TOTAL_SHARED=0
TOTAL_FAILED=0
TOTAL_COPIED=0

# ========================================================================================
# Usage
# ========================================================================================

usage() {
    cat <<EOF
${BOLD}Usage:${NC} $0 <image-name> <parent-compartment-ocid> [options]

Share an OCI custom image with all sub-compartments, optionally across all regions.

${BOLD}Required:${NC}
  <image-name>                    Display name of the image to share
  <parent-compartment-ocid>       Parent compartment OCID (or tenancy OCID for all)

${BOLD}Region Options:${NC}
  --region=REGION                 Source region where image exists (default: us-ashburn-1)
  --all-regions                   Share across ALL subscribed regions in tenancy
  --regions=REGION1,REGION2       Share in specific regions (comma-separated)
  --skip-copy                     Only share where image exists, don't copy to new regions

${BOLD}Sharing Options:${NC}
  --source-compartment=OCID       Compartment where the image resides
                                  (default: same as parent compartment)
  --recursive                     Include nested sub-compartments
  --parallel=N                    Run N shares in parallel (default: 1)

${BOLD}Other Options:${NC}
  --dry-run                       Show what would be done without making changes
  -h, --help                      Show this help message

${BOLD}Examples:${NC}

  # Share in single region (default behavior)
  $0 "My-Hardened-Image" ocid1.compartment.oc1..xxx

  # Share across ALL regions in the tenancy
  $0 "My-Hardened-Image" ocid1.compartment.oc1..xxx --all-regions

  # Share in specific regions only
  $0 "My-Hardened-Image" ocid1.compartment.oc1..xxx \\
    --regions=us-ashburn-1,us-phoenix-1,eu-frankfurt-1

  # Share recursively across all regions
  $0 "My-Hardened-Image" ocid1.tenancy.oc1..xxx --recursive --all-regions

  # Dry run to preview multi-region sharing
  $0 "My-Hardened-Image" ocid1.compartment.oc1..xxx --all-regions --dry-run

  # Only share in regions where image already exists (no copying)
  $0 "My-Hardened-Image" ocid1.compartment.oc1..xxx --all-regions --skip-copy

EOF
    exit 1
}

# ========================================================================================
# Parse Arguments
# ========================================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        --source-compartment=*)
            SOURCE_COMPARTMENT="${1#*=}"
            shift
            ;;
        --region=*)
            SOURCE_REGION="${1#*=}"
            shift
            ;;
        --all-regions)
            ALL_REGIONS=true
            shift
            ;;
        --regions=*)
            SPECIFIC_REGIONS="${1#*=}"
            shift
            ;;
        --recursive)
            RECURSIVE=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --parallel=*)
            PARALLEL="${1#*=}"
            shift
            ;;
        --skip-copy)
            SKIP_COPY=true
            shift
            ;;
        -h|--help)
            usage
            ;;
        -*)
            log_error "Unknown option: $1"
            usage
            ;;
        *)
            if [ -z "$IMAGE_NAME" ]; then
                IMAGE_NAME="$1"
            elif [ -z "$PARENT_COMPARTMENT" ]; then
                PARENT_COMPARTMENT="$1"
            else
                log_error "Unexpected argument: $1"
                usage
            fi
            shift
            ;;
    esac
done

# Validate required arguments
if [ -z "$IMAGE_NAME" ] || [ -z "$PARENT_COMPARTMENT" ]; then
    log_error "Missing required arguments"
    usage
fi

# Default source compartment to parent compartment
if [ -z "$SOURCE_COMPARTMENT" ]; then
    SOURCE_COMPARTMENT="$PARENT_COMPARTMENT"
fi

# ========================================================================================
# Banner
# ========================================================================================

echo ""
echo -e "${CYAN}╔══════════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║${NC}                                                                              ${CYAN}║${NC}"
echo -e "${CYAN}║${NC}   ${BOLD}Share Image with All Sub-Compartments${NC}                                     ${CYAN}║${NC}"
if [ "$ALL_REGIONS" = true ] || [ -n "$SPECIFIC_REGIONS" ]; then
    echo -e "${CYAN}║${NC}   ${DIM}Multi-Region Mode${NC}                                                         ${CYAN}║${NC}"
fi
echo -e "${CYAN}║${NC}                                                                              ${CYAN}║${NC}"
echo -e "${CYAN}╚══════════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

# ========================================================================================
# Pre-flight Checks
# ========================================================================================

log_step "Pre-flight Checks"

# Check OCI CLI
if ! command -v oci &> /dev/null; then
    log_error "OCI CLI not found"
    exit 1
fi
log_success "OCI CLI installed"

# Check jq
if ! command -v jq &> /dev/null; then
    log_error "jq not found"
    exit 1
fi
log_success "jq installed"

# Check share-image.sh exists
SHARE_SCRIPT="$SCRIPT_DIR/share-image.sh"
if [ ! -f "$SHARE_SCRIPT" ]; then
    log_error "share-image.sh not found at: $SHARE_SCRIPT"
    exit 1
fi
log_success "share-image.sh found"

# Verify OCI authentication
if ! oci iam region list &> /dev/null; then
    log_error "OCI CLI not authenticated"
    exit 1
fi
log_success "OCI authentication verified"

# ========================================================================================
# Get Tenancy Information
# ========================================================================================

log_step "Gathering Tenancy Information"

# Get tenancy OCID
TENANCY_OCID=$(oci iam compartment list \
    --query 'data[?"compartment-id"==null].id | [0]' \
    --raw-output 2>/dev/null || echo "")

if [ -z "$TENANCY_OCID" ]; then
    # Try alternate method
    TENANCY_OCID=$(oci iam region-subscription list \
        --query 'data[0]."tenancy-id"' \
        --raw-output 2>/dev/null || echo "")
fi

if [ -n "$TENANCY_OCID" ]; then
    log_success "Tenancy OCID: ${TENANCY_OCID:0:30}..."
fi

# ========================================================================================
# Determine Target Regions
# ========================================================================================

log_step "Determining Target Regions"

declare -a TARGET_REGIONS=()

if [ "$ALL_REGIONS" = true ]; then
    log_substep "Fetching all subscribed regions..."

    # Get all subscribed regions
    SUBSCRIBED_REGIONS=$(oci iam region-subscription list \
        --query 'data[*]."region-name"' \
        --raw-output 2>/dev/null | jq -r '.[]')

    while IFS= read -r region; do
        [ -n "$region" ] && TARGET_REGIONS+=("$region")
    done <<< "$SUBSCRIBED_REGIONS"

    log_success "Found ${#TARGET_REGIONS[@]} subscribed region(s)"

elif [ -n "$SPECIFIC_REGIONS" ]; then
    log_substep "Using specified regions..."

    IFS=',' read -ra TARGET_REGIONS <<< "$SPECIFIC_REGIONS"
    log_success "Using ${#TARGET_REGIONS[@]} specified region(s)"

else
    # Single region mode
    TARGET_REGIONS=("$SOURCE_REGION")
    log_success "Single region mode: $SOURCE_REGION"
fi

# Display regions
echo ""
echo -e "${BOLD}Target Regions:${NC}"
for region in "${TARGET_REGIONS[@]}"; do
    if [ "$region" = "$SOURCE_REGION" ]; then
        echo -e "  • $region ${DIM}(source)${NC}"
    else
        echo -e "  • $region"
    fi
done
echo ""

TOTAL_REGIONS=${#TARGET_REGIONS[@]}

# ========================================================================================
# Configuration Summary
# ========================================================================================

log_step "Configuration Summary"

echo ""
log_detail "Image Name:          $IMAGE_NAME"
log_detail "Parent Compartment:  $PARENT_COMPARTMENT"
log_detail "Source Compartment:  $SOURCE_COMPARTMENT"
log_detail "Source Region:       $SOURCE_REGION"
log_detail "Target Regions:      $TOTAL_REGIONS"
log_detail "Recursive:           $RECURSIVE"
log_detail "Skip Copy:           $SKIP_COPY"
log_detail "Dry Run:             $DRY_RUN"
log_detail "Parallel:            $PARALLEL"
echo ""

# ========================================================================================
# Find Source Image
# ========================================================================================

log_step "Looking up Source Image"

SOURCE_IMAGE_OCID=$(oci compute image list \
    --compartment-id "$SOURCE_COMPARTMENT" \
    --display-name "$IMAGE_NAME" \
    --region "$SOURCE_REGION" \
    --query 'data[0].id' \
    --raw-output 2>/dev/null)

if [ -z "$SOURCE_IMAGE_OCID" ] || [ "$SOURCE_IMAGE_OCID" = "null" ]; then
    log_error "Image not found: $IMAGE_NAME"
    log_detail "Source compartment: $SOURCE_COMPARTMENT"
    log_detail "Source region: $SOURCE_REGION"
    exit 1
fi

log_success "Found source image: ${SOURCE_IMAGE_OCID:0:50}..."

# Get image details
IMAGE_STATE=$(oci compute image get \
    --image-id "$SOURCE_IMAGE_OCID" \
    --region "$SOURCE_REGION" \
    --query 'data."lifecycle-state"' \
    --raw-output 2>/dev/null)

if [ "$IMAGE_STATE" != "AVAILABLE" ]; then
    log_error "Image is not in AVAILABLE state (current: $IMAGE_STATE)"
    exit 1
fi
log_success "Image state: AVAILABLE"

# ========================================================================================
# Get Sub-Compartments
# ========================================================================================

log_step "Discovering Sub-Compartments"

get_subcompartments() {
    local parent_id="$1"
    local recursive="$2"

    if [ "$recursive" = true ]; then
        oci iam compartment list \
            --compartment-id "$parent_id" \
            --compartment-id-in-subtree true \
            --lifecycle-state ACTIVE \
            --query 'data[*].{id:id, name:name}' \
            --all 2>/dev/null || echo "[]"
    else
        oci iam compartment list \
            --compartment-id "$parent_id" \
            --lifecycle-state ACTIVE \
            --query 'data[*].{id:id, name:name}' \
            --all 2>/dev/null || echo "[]"
    fi
}

SUBCOMPARTMENTS_JSON=$(get_subcompartments "$PARENT_COMPARTMENT" "$RECURSIVE")
TOTAL_COMPARTMENTS=$(echo "$SUBCOMPARTMENTS_JSON" | jq 'length')

if [ "$TOTAL_COMPARTMENTS" -eq 0 ]; then
    log_warn "No sub-compartments found under parent compartment"
    exit 0
fi

log_success "Found $TOTAL_COMPARTMENTS sub-compartment(s)"

# Display compartments
echo ""
echo -e "${BOLD}Sub-compartments to share with:${NC}"
echo "$SUBCOMPARTMENTS_JSON" | jq -r '.[] | "  • \(.name)"' | head -10

if [ "$TOTAL_COMPARTMENTS" -gt 10 ]; then
    echo "  ... and $((TOTAL_COMPARTMENTS - 10)) more"
fi
echo ""

# ========================================================================================
# Confirm
# ========================================================================================

TOTAL_OPERATIONS=$((TOTAL_REGIONS * TOTAL_COMPARTMENTS))

if [ "$DRY_RUN" = true ]; then
    echo -e "${YELLOW}[DRY RUN]${NC} The following actions would be performed:"
    echo -e "  • Copy image to $((TOTAL_REGIONS - 1)) additional region(s) (if needed)"
    echo -e "  • Share with $TOTAL_COMPARTMENTS compartment(s) in each region"
    echo -e "  • Total sharing operations: $TOTAL_OPERATIONS"
    echo ""
else
    echo -e "${BOLD}Ready to share image:${NC}"
    echo -e "  • Regions: $TOTAL_REGIONS"
    echo -e "  • Compartments per region: $TOTAL_COMPARTMENTS"
    echo -e "  • Total sharing operations: $TOTAL_OPERATIONS"
    echo ""
    read -p "Continue? (y/N) " -n 1 -r
    echo ""
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        log_info "Aborted by user"
        exit 0
    fi
    echo ""
fi

# ========================================================================================
# Process Each Region
# ========================================================================================

# Create results tracking
RESULTS_FILE=$(mktemp)
trap "rm -f $RESULTS_FILE" EXIT

# Function to copy image to a region
copy_image_to_region() {
    local target_region="$1"
    local source_image_id="$2"
    local dry_run="$3"

    if [ "$dry_run" = true ]; then
        echo "COPY_DRYRUN"
        return 0
    fi

    # Check if image already exists in target region
    local existing_image=$(oci compute image list \
        --compartment-id "$SOURCE_COMPARTMENT" \
        --display-name "$IMAGE_NAME" \
        --region "$target_region" \
        --query 'data[0].id' \
        --raw-output 2>/dev/null)

    if [ -n "$existing_image" ] && [ "$existing_image" != "null" ]; then
        echo "$existing_image"
        return 0
    fi

    if [ "$SKIP_COPY" = true ]; then
        echo "SKIP"
        return 0
    fi

    # Copy image to target region
    local copy_result=$(oci compute image copy \
        --source-image-id "$source_image_id" \
        --source-region "$SOURCE_REGION" \
        --destination-region "$target_region" \
        --destination-compartment-id "$SOURCE_COMPARTMENT" \
        --display-name "$IMAGE_NAME" \
        --wait-for-state AVAILABLE \
        --wait-interval-seconds 30 \
        --max-wait-seconds 3600 \
        --query 'data.id' \
        --raw-output 2>/dev/null)

    if [ -n "$copy_result" ] && [ "$copy_result" != "null" ]; then
        echo "$copy_result"
        return 0
    else
        echo "FAILED"
        return 1
    fi
}

# Function to share with compartment
share_with_compartment() {
    local image_name="$1"
    local comp_id="$2"
    local source_comp="$3"
    local region="$4"
    local dry_run="$5"

    if [ "$dry_run" = true ]; then
        return 0
    fi

    "$SHARE_SCRIPT" "$image_name" "$comp_id" "$source_comp" "$region" > /dev/null 2>&1
    return $?
}

# Process each region
for region in "${TARGET_REGIONS[@]}"; do
    log_region "$region"

    REGION_IMAGE_OCID=""

    if [ "$region" = "$SOURCE_REGION" ]; then
        REGION_IMAGE_OCID="$SOURCE_IMAGE_OCID"
        log_substep "Using source image (no copy needed)"
    else
        log_substep "Checking/copying image to $region..."

        if [ "$DRY_RUN" = true ]; then
            log_detail "Would copy image to $region"
            REGION_IMAGE_OCID="$SOURCE_IMAGE_OCID"
            ((TOTAL_COPIED++)) || true
        else
            REGION_IMAGE_OCID=$(copy_image_to_region "$region" "$SOURCE_IMAGE_OCID" "$DRY_RUN")

            case "$REGION_IMAGE_OCID" in
                "SKIP")
                    log_skip "Image not found in $region (--skip-copy enabled)"
                    continue
                    ;;
                "FAILED")
                    log_fail "Failed to copy image to $region"
                    continue
                    ;;
                "COPY_DRYRUN")
                    REGION_IMAGE_OCID="$SOURCE_IMAGE_OCID"
                    ;;
                *)
                    if [ "${REGION_IMAGE_OCID:0:4}" = "ocid" ]; then
                        log_success "Image available in $region"
                        ((TOTAL_COPIED++)) || true
                    fi
                    ;;
            esac
        fi
    fi

    # Share with each compartment in this region
    log_substep "Sharing with $TOTAL_COMPARTMENTS compartment(s)..."

    REGION_SHARED=0
    REGION_FAILED=0

    echo "$SUBCOMPARTMENTS_JSON" | jq -c '.[]' | while read -r comp; do
        comp_id=$(echo "$comp" | jq -r '.id')
        comp_name=$(echo "$comp" | jq -r '.name')

        if [ "$DRY_RUN" = true ]; then
            log_detail "Would share with: $comp_name"
            echo "shared:$region" >> "$RESULTS_FILE"
        else
            if share_with_compartment "$IMAGE_NAME" "$comp_id" "$SOURCE_COMPARTMENT" "$region" "$DRY_RUN"; then
                log_detail "Shared with: $comp_name"
                echo "shared:$region" >> "$RESULTS_FILE"
            else
                log_detail "Failed: $comp_name"
                echo "failed:$region" >> "$RESULTS_FILE"
            fi
        fi
    done

    REGION_SHARED=$(grep -c "shared:$region" "$RESULTS_FILE" 2>/dev/null || echo 0)
    REGION_FAILED=$(grep -c "failed:$region" "$RESULTS_FILE" 2>/dev/null || echo 0)

    log_success "$region: $REGION_SHARED shared, $REGION_FAILED failed"
done

# Calculate totals
TOTAL_SHARED=$(grep -c "shared:" "$RESULTS_FILE" 2>/dev/null || echo 0)
TOTAL_FAILED=$(grep -c "failed:" "$RESULTS_FILE" 2>/dev/null || echo 0)

# ========================================================================================
# Summary
# ========================================================================================

echo ""
echo -e "${GREEN}╔══════════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║${NC}                                                                              ${GREEN}║${NC}"
if [ "$DRY_RUN" = true ]; then
    echo -e "${GREEN}║${NC}   ${BOLD}Dry Run Complete${NC}                                                          ${GREEN}║${NC}"
else
    echo -e "${GREEN}║${NC}   ${BOLD}Multi-Region Image Sharing Complete${NC}                                       ${GREEN}║${NC}"
fi
echo -e "${GREEN}║${NC}                                                                              ${GREEN}║${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${BOLD}Summary:${NC}"
echo -e "  Image:                 $IMAGE_NAME"
echo -e "  Regions Processed:     $TOTAL_REGIONS"
if [ "$TOTAL_COPIED" -gt 0 ]; then
    echo -e "  Images Copied:         $TOTAL_COPIED"
fi
echo -e "  Total Compartments:    $TOTAL_COMPARTMENTS"
echo -e "  ${GREEN}✓${NC} Total Shared:        $TOTAL_SHARED"
if [ "$TOTAL_FAILED" -gt 0 ]; then
    echo -e "  ${RED}✗${NC} Total Failed:        $TOTAL_FAILED"
fi
echo ""

# Per-region breakdown
echo -e "${BOLD}Per-Region Breakdown:${NC}"
for region in "${TARGET_REGIONS[@]}"; do
    shared=$(grep -c "shared:$region" "$RESULTS_FILE" 2>/dev/null || echo 0)
    failed=$(grep -c "failed:$region" "$RESULTS_FILE" 2>/dev/null || echo 0)
    echo -e "  $region: ${GREEN}$shared${NC} shared, ${RED}$failed${NC} failed"
done
echo ""

if [ "$DRY_RUN" = true ]; then
    echo -e "${YELLOW}Note:${NC} This was a dry run. No changes were made."
    echo -e "      Remove --dry-run flag to actually share the image."
    echo ""
fi

# Exit with error if any failures
if [ "$TOTAL_FAILED" -gt 0 ]; then
    exit 1
fi

exit 0
