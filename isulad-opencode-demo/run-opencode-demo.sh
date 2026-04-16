#!/bin/bash
# Run OpenCode Demo with iSulad Runtime
#
# This script sets up the environment and runs an OpenCode agent
# using DeepSeek API as the backend LLM.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCION_ROOT="$(dirname "$SCRIPT_DIR")"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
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

log_step() {
    echo -e "${BLUE}[STEP]${NC} $1"
}

# Check prerequisites
check_prerequisites() {
    log_step "Checking prerequisites..."
    
    # Check isula
    if ! command -v isula &> /dev/null; then
        log_error "isula not found. Please install iSulad first."
        exit 1
    fi
    
    # Check scion
    if ! command -v scion &> /dev/null; then
        log_error "scion CLI not found. Please build and install scion first."
        log_info "You can build it with: cd $SCION_ROOT && go build -o /usr/local/bin/scion ./cmd/scion/"
        exit 1
    fi
    
    # Note: API key is hardcoded in harness-config for demo purposes
    # If you want to use your own key, modify harness-configs/opencode/config.yaml
    log_info "All prerequisites satisfied."
    log_warn "Note: Using hardcoded DeepSeek API key in harness-config for demo."
    log_info "To use your own key, modify harness-configs/opencode/config.yaml"
}

# Setup global Scion settings
setup_global_settings() {
    log_step "Setting up global Scion settings..."
    
    SCION_GLOBAL_DIR="$HOME/.scion"
    mkdir -p "$SCION_GLOBAL_DIR"
    
    # Copy settings.yaml to global location
    cp "$SCRIPT_DIR/settings.yaml" "$SCION_GLOBAL_DIR/settings.yaml"
    
    log_info "Global settings configured at $SCION_GLOBAL_DIR/settings.yaml"
}

# Setup demo workspace
setup_workspace() {
    log_step "Setting up demo workspace..."
    
    DEMO_WORKSPACE="$SCRIPT_DIR/demo-workspace"
    mkdir -p "$DEMO_WORKSPACE"
    
    # Create a sample project
    mkdir -p "$DEMO_WORKSPACE/src"
    
    # Create a simple Python file for testing
    cat > "$DEMO_WORKSPACE/src/main.py" << 'EOF'
#!/usr/bin/env python3
"""
A simple demo project for OpenCode agent testing.
"""

def greet(name: str) -> str:
    """Return a greeting message."""
    return f"Hello, {name}!"

def calculate_sum(numbers: list) -> int:
    """Calculate the sum of a list of numbers."""
    return sum(numbers)

if __name__ == "__main__":
    print(greet("World"))
    print(f"Sum of [1, 2, 3, 4, 5]: {calculate_sum([1, 2, 3, 4, 5])}")
EOF
    
    log_info "Demo workspace created at $DEMO_WORKSPACE"
}

# Initialize Scion grove in the workspace
init_grove() {
    log_step "Initializing Scion grove..."
    
    DEMO_WORKSPACE="$SCRIPT_DIR/demo-workspace"
    
    # Initialize scion grove
    cd "$DEMO_WORKSPACE"
    scion init --force
    
    # Copy template and harness configs to the grove
    mkdir -p "$DEMO_WORKSPACE/.scion/templates/opencode-demo"
    cp "$SCRIPT_DIR/templates/opencode/scion-agent.yaml" "$DEMO_WORKSPACE/.scion/templates/opencode-demo/scion-agent.yaml"
    cp "$SCRIPT_DIR/templates/opencode/agents.md" "$DEMO_WORKSPACE/.scion/templates/opencode-demo/agents.md"
    
    mkdir -p "$DEMO_WORKSPACE/.scion/harness-configs/opencode"
    cp "$SCRIPT_DIR/harness-configs/opencode/config.yaml" "$DEMO_WORKSPACE/.scion/harness-configs/opencode/config.yaml"
    
    # Configure auth for DeepSeek
    mkdir -p "$DEMO_WORKSPACE/.scion/auth"
    cat > "$DEMO_WORKSPACE/.scion/auth/opencode.yaml" << EOF
# Auth configuration for OpenCode with DeepSeek API
anthropic_api_key: ""
openai_api_key: "$DEEPSEEK_API_KEY"
EOF
    
    log_info "Grove initialized at $DEMO_WORKSPACE/.scion"
}

# Check if images exist
check_images() {
    log_step "Checking container images..."
    
    # Check if scion-opencode image exists
    if ! isula images | grep -q "scion-opencode"; then
        log_warn "scion-opencode image not found. Building images..."
        "$SCRIPT_DIR/build-images.sh"
    fi
    
    log_info "Container images ready."
}

# Run the OpenCode agent
run_agent() {
    log_step "Starting OpenCode agent..."
    
    DEMO_WORKSPACE="$SCRIPT_DIR/demo-workspace"
    cd "$DEMO_WORKSPACE"
    
    # Set the active profile
    export SCION_ACTIVE_PROFILE=isulad
    
    # Clean up existing container and agent directory
    existing_container="demo-workspace--demo-agent"
    if isula ps -a --format "{{.Names}}" | grep -q "$existing_container"; then
        log_warn "Removing existing container $existing_container..."
        isula rm -f "$existing_container"
    fi
    
    # Remove existing agent directory to force fresh provisioning
    # This ensures harness-config env variables are correctly loaded
    agent_dir="$DEMO_WORKSPACE/.scion/agents/demo-agent"
    if [ -d "$agent_dir" ]; then
        log_warn "Removing existing agent directory for fresh provisioning..."
        rm -rf "$agent_dir"
    fi
    
    # Copy the harness config to the grove (with env variables)
    mkdir -p "$DEMO_WORKSPACE/.scion/harness-configs/opencode"
    cp "$SCRIPT_DIR/harness-configs/opencode/config.yaml" "$DEMO_WORKSPACE/.scion/harness-configs/opencode/config.yaml"
    
    # Start the agent with a demo task
    TASK="Please review the main.py file and add proper type hints, docstrings, and a simple unit test."
    
    log_info "Starting agent with task: $TASK"
    log_info "Running with iSulad runtime..."
    
    # Start the agent (this will run in background)
    scion start demo-agent "$TASK" -i localhost/scion/scion-opencode:latest --harness-config opencode --debug
    
    log_info "Agent started. You can attach to it with: scion attach demo-agent"
    log_info "List agents with: scion list --all"
    log_info "Stop agent with: scion stop demo-agent"
    log_info "Delete agent with: scion delete demo-agent"
}

# Interactive mode
run_interactive() {
    log_step "Starting OpenCode agent in interactive mode..."
    
    DEMO_WORKSPACE="$SCRIPT_DIR/demo-workspace"
    cd "$DEMO_WORKSPACE"
    
    export SCION_ACTIVE_PROFILE=isulad
    
    log_info "Starting agent in interactive mode..."
    log_info "You can interact with the agent directly."
    
    # First check if container already exists and clean up
    existing_container="demo-workspace--demo-agent"
    if isula ps -a --format "{{.Names}}" | grep -q "$existing_container"; then
        log_warn "Removing existing container $existing_container..."
        isula rm -f "$existing_container"
    fi
    
    # Copy the harness config to the grove (with env variables)
    mkdir -p "$DEMO_WORKSPACE/.scion/harness-configs/opencode"
    cp "$SCRIPT_DIR/harness-configs/opencode/config.yaml" "$DEMO_WORKSPACE/.scion/harness-configs/opencode/config.yaml"
    
    # Start and attach to the agent
    scion start demo-agent -i localhost/scion/scion-opencode:latest --harness-config opencode --debug --attach
}

# Main function
main() {
    log_info "=== OpenCode Demo with iSulad Runtime ==="
    
    # Parse arguments
    INTERACTIVE=false
    while [[ $# -gt 0 ]]; do
        case $1 in
            -i|--interactive)
                INTERACTIVE=true
                shift
                ;;
            -h|--help)
                echo "Usage: $0 [OPTIONS]"
                echo "Options:"
                echo "  -i, --interactive  Start agent in interactive mode (attach immediately)"
                echo "  -h, --help         Show this help message"
                exit 0
                ;;
            *)
                shift
                ;;
        esac
    done
    
    check_prerequisites
    setup_global_settings
    check_images
    setup_workspace
    init_grove
    
    if [ "$INTERACTIVE" = true ]; then
        run_interactive
    else
        run_agent
    fi
    
    log_info "=== Demo Setup Complete ==="
}

# Run main
main "$@"