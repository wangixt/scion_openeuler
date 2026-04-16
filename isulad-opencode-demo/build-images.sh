#!/bin/bash
# Build Scion OpenCode images and import to iSulad
#
# iSulad doesn't support image building directly, so we use Docker
# to build and then import the images to iSulad.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCION_ROOT="$(dirname "$SCRIPT_DIR")"
IMAGE_BUILD_DIR="$SCION_ROOT/image-build"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if docker is available for building
check_docker() {
    if ! command -v docker &> /dev/null; then
        log_error "docker command not found. Please install Docker first."
        log_info "iSulad cannot build images directly, Docker is required for building."
        exit 1
    fi
    log_info "Found docker: $(docker --version)"
}

# Check if isula is available for import
check_isula() {
    if ! command -v isula &> /dev/null; then
        log_error "isula command not found. Please install iSulad first."
        exit 1
    fi
    log_info "Found isula: $(isula --version)"
}

# Check if isulad daemon is running
check_isulad_daemon() {
    if ! pgrep -x "isulad" > /dev/null; then
        log_warn "iSulad daemon may not be running. Attempting to start..."
        systemctl start isulad 2>/dev/null || true
        sleep 2
    fi
}

# Import image from Docker to iSulad
import_image() {
    local image_name="$1"
    local tar_file="/tmp/${image_name}.tar"
    
    log_info "Exporting $image_name from Docker..."
    docker save "$image_name" -o "$tar_file"
    
    log_info "Importing $image_name to iSulad..."
    isula load -i "$tar_file"
    
    rm -f "$tar_file"
    log_info "$image_name imported successfully"
}

# Build core-base image
build_core_base() {
    log_info "Building core-base image with Docker..."
    cd "$IMAGE_BUILD_DIR/core-base"
    docker build -t scion-core-base:latest .
    import_image "scion-core-base:latest"
}

# Build scion-base image
build_scion_base() {
    log_info "Building scion-base image with Docker..."
    cd "$SCION_ROOT"
    docker build \
        --build-arg BASE_IMAGE=scion-core-base:latest \
        --build-arg GIT_COMMIT="$(git rev-parse HEAD 2>/dev/null || echo 'unknown')" \
        --build-arg BUILD_TIME="$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        -t scion-base:latest \
        -f "$IMAGE_BUILD_DIR/scion-base/Dockerfile" .
    import_image "scion-base:latest"
}

# Build opencode image
build_opencode() {
    log_info "Building opencode image with Docker..."
    cd "$IMAGE_BUILD_DIR/opencode"
    docker build \
        --build-arg BASE_IMAGE=scion-base:latest \
        -t scion-opencode:latest \
        .
    import_image "scion-opencode:latest"
}

# List built images in iSulad
list_images() {
    log_info "Listing images in iSulad:"
    isula images | grep -E "scion|REPOSITORY"
}

# Main build process
main() {
    log_info "=== Building Scion Images for iSulad ==="
    log_info "Note: iSulad doesn't support building, using Docker to build then importing."
    
    check_docker
    check_isula
    check_isulad_daemon
    
    # Build all images in order
    build_core_base
    build_scion_base
    build_opencode
    
    list_images
    
    log_info "=== All images built and imported to iSulad successfully! ==="
    log_info "You can now run: cd $SCRIPT_DIR && ./run-opencode-demo.sh"
}

# Run main function
main "$@"