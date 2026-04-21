#!/bin/bash
# Multi-Agent Collaboration Test Script for iSulad Runtime
#
# This script demonstrates multi-agent collaboration by:
# 1. Launching multiple agents with different roles (coder, reviewer, tester)
# 2. Assigning tasks to each agent
# 3. Monitoring agent status and interactions
# 4. Collecting and displaying results

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCION_ROOT="$(dirname "$SCRIPT_DIR")"
WORKSPACE="$SCRIPT_DIR/workspace"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_step() { echo -e "${BLUE}[STEP]${NC} $1"; }
log_agent() { echo -e "${PURPLE}[AGENT]${NC} $1"; }

check_prerequisites() {
    log_step "Checking prerequisites..."
    
    if ! command -v isula &> /dev/null; then
        log_error "isula not found. Please install iSulad first."
        exit 1
    fi
    
    if ! command -v scion &> /dev/null; then
        log_error "scion CLI not found. Please install scion first."
        exit 1
    fi
    
    if ! isula images | grep -q "scion-opencode"; then
        log_error "scion-opencode image not found. Please run build-images.sh first."
        exit 1
    fi
    
    log_info "All prerequisites satisfied."
}

setup_workspace() {
    log_step "Setting up test workspace..."
    
    mkdir -p "$WORKSPACE"
    mkdir -p "$WORKSPACE/src"
    
    cat > "$WORKSPACE/src/calculator.py" << 'EOF'
#!/usr/bin/env python3
"""
A simple calculator module for multi-agent testing.
"""

def add(a, b):
    return a + b

def subtract(a, b):
    return a - b

def multiply(a, b):
    return a * b

def divide(a, b):
    if b == 0:
        raise ValueError("Cannot divide by zero")
    return a / b

if __name__ == "__main__":
    print("Calculator module loaded")
EOF
    
    log_info "Test workspace created at $WORKSPACE"
}

init_grove() {
    log_step "Initializing Scion grove for multi-agent test..."
    
    cd "$WORKSPACE"
    
    git init 2>/dev/null || true
    git config user.email "test@example.com" 2>/dev/null || true
    git config user.name "Test User" 2>/dev/null || true
    
    cat > "$WORKSPACE/.gitignore" << 'EOF'
.scion/agents/
.scion/auth/
.scion/logs/
EOF
    
    git add .gitignore 2>/dev/null || true
    git commit -m "Initial commit" 2>/dev/null || true
    
    scion init --force 2>/dev/null || true
    
    mkdir -p "$WORKSPACE/.scion/templates/coder-agent"
    mkdir -p "$WORKSPACE/.scion/templates/reviewer-agent"
    mkdir -p "$WORKSPACE/.scion/templates/tester-agent"
    mkdir -p "$WORKSPACE/.scion/harness-configs/opencode"
    
    cp "$SCRIPT_DIR/templates/coder/scion-agent.yaml" "$WORKSPACE/.scion/templates/coder-agent/"
    cp "$SCRIPT_DIR/templates/coder/agents.md" "$WORKSPACE/.scion/templates/coder-agent/"
    cp "$SCRIPT_DIR/templates/reviewer/scion-agent.yaml" "$WORKSPACE/.scion/templates/reviewer-agent/"
    cp "$SCRIPT_DIR/templates/reviewer/agents.md" "$WORKSPACE/.scion/templates/reviewer-agent/"
    cp "$SCRIPT_DIR/templates/tester/scion-agent.yaml" "$WORKSPACE/.scion/templates/tester-agent/"
    cp "$SCRIPT_DIR/templates/tester/agents.md" "$WORKSPACE/.scion/templates/tester-agent/"
    cp "$SCRIPT_DIR/harness-configs/opencode/config.yaml" "$WORKSPACE/.scion/harness-configs/opencode/"
    
    mkdir -p "$HOME/.scion"
    cp "$SCRIPT_DIR/settings.yaml" "$HOME/.scion/settings.yaml"
    
    log_info "Grove initialized at $WORKSPACE/.scion"
    log_info "Created .gitignore with required security rules"
}

cleanup_agents() {
    log_step "Cleaning up existing agents..."
    
    for agent in coder-agent reviewer-agent tester-agent; do
        container_name="$(basename "$WORKSPACE")--$agent"
        if isula ps -a --format "{{.Names}}" | grep -q "$container_name"; then
            log_warn "Removing existing container $container_name..."
            isula rm -f "$container_name" 2>/dev/null || true
        fi
        
        agent_dir="$WORKSPACE/.scion/agents/$agent"
        if [ -d "$agent_dir" ]; then
            rm -rf "$agent_dir"
        fi
    done
    
    log_info "Cleanup complete."
}

wait_for_agent() {
    local agent_name="$1"
    local max_wait="${2:-60}"
    local waited=0
    
    log_info "Waiting for $agent_name to start..."
    
    while [ $waited -lt $max_wait ]; do
        if scion list --all 2>/dev/null | grep -q "$agent_name"; then
            log_info "Agent $agent_name is running"
            return 0
        fi
        sleep 2
        waited=$((waited + 2))
    done
    
    log_warn "Timeout waiting for $agent_name"
    return 1
}

launch_coder_agent() {
    log_step "Launching Coder Agent..."
    
    cd "$WORKSPACE"
    export SCION_ACTIVE_PROFILE=isulad
    
    local task="You are the Coder Agent. Your task is to:
1. Review the calculator.py file in src/
2. Add a power function (x^y) with proper error handling
3. Add a modulo function with proper error handling
4. Add comprehensive docstrings to all functions
5. Add type hints to all functions

Focus on implementation. The Tester Agent will write tests for your code."
    
    log_agent "Task for Coder Agent: Enhance calculator.py with new functions"
    
    scion start coder-agent "$task" \
        -i localhost/scion/scion-opencode:latest \
        --harness-config opencode \
        --debug 2>&1 | tee "$WORKSPACE/.scion/coder-agent.log" &
    
    CODER_PID=$!
    log_info "Coder Agent started with PID $CODER_PID"
}

launch_reviewer_agent() {
    log_step "Launching Reviewer Agent..."
    
    cd "$WORKSPACE"
    export SCION_ACTIVE_PROFILE=isulad
    
    local task="You are the Reviewer Agent. Your task is to:
1. Review the calculator.py file in src/
2. Check code quality: naming, structure, error handling
3. Verify type hints are correct
4. Check docstrings are complete and accurate
5. List any improvements or issues found

Provide a code review summary. Focus on quality assurance."
    
    log_agent "Task for Reviewer Agent: Review calculator.py code quality"
    
    scion start reviewer-agent "$task" \
        -i localhost/scion/scion-opencode:latest \
        --harness-config opencode \
        --debug 2>&1 | tee "$WORKSPACE/.scion/reviewer-agent.log" &
    
    REVIEWER_PID=$!
    log_info "Reviewer Agent started with PID $REVIEWER_PID"
}

launch_tester_agent() {
    log_step "Launching Tester Agent..."
    
    cd "$WORKSPACE"
    export SCION_ACTIVE_PROFILE=isulad
    
    local task="You are the Tester Agent. Your task is to:
1. Review the calculator.py file in src/
2. Create a test file test_calculator.py in src/
3. Write unit tests for all functions:
   - add, subtract, multiply, divide
   - power (if implemented by Coder)
   - modulo (if implemented by Coder)
4. Include edge cases: negative numbers, zero, large numbers
5. Run tests and report results

Focus on test coverage and correctness."
    
    log_agent "Task for Tester Agent: Write comprehensive tests"
    
    scion start tester-agent "$task" \
        -i localhost/scion/scion-opencode:latest \
        --harness-config opencode \
        --debug 2>&1 | tee "$WORKSPACE/.scion/tester-agent.log" &
    
    TESTER_PID=$!
    log_info "Tester Agent started with PID $TESTER_PID"
}

check_agent_status() {
    log_step "Checking agent status..."
    
    echo ""
    echo "=========================================="
    echo "       Multi-Agent Status Dashboard"
    echo "=========================================="
    echo ""
    
    cd "$WORKSPACE"
    scion list --all 2>/dev/null || echo "No agents found"
    
    echo ""
    echo "Container Status:"
    echo "-------------------------------------------"
    isula ps -a --format "table {{.Names}}\t{{.Status}}\t{{.Image}}" | grep -E "NAME|--|coder|reviewer|tester" || echo "No matching containers"
    echo ""
}

show_agent_logs() {
    log_step "Showing agent logs..."
    
    for agent in coder-agent reviewer-agent tester-agent; do
        log_file="$WORKSPACE/.scion/$agent.log"
        if [ -f "$log_file" ]; then
            echo ""
            echo "=== $agent Log (last 20 lines) ==="
            tail -20 "$log_file"
        fi
    done
}

collect_results() {
    log_step "Collecting results..."
    
    RESULTS_DIR="$WORKSPACE/results"
    mkdir -p "$RESULTS_DIR"
    
    for agent in coder-agent reviewer-agent tester-agent; do
        container_name="$(basename "$WORKSPACE")--$agent"
        
        if isula ps --format "{{.Names}}" | grep -q "$container_name"; then
            log_info "Collecting output from $agent..."
            
            mkdir -p "$RESULTS_DIR/$agent"
            
            isula exec "$container_name" cat /workspace/src/calculator.py 2>/dev/null \
                > "$RESULTS_DIR/$agent/calculator.py" 2>/dev/null || true
            
            isula exec "$container_name" cat /workspace/src/test_calculator.py 2>/dev/null \
                > "$RESULTS_DIR/$agent/test_calculator.py" 2>/dev/null || true
            
            isula logs "$container_name" > "$RESULTS_DIR/$agent/container.log" 2>/dev/null || true
        fi
    done
    
    log_info "Results collected in $RESULTS_DIR"
    
    echo ""
    echo "=== Files Created/Modified ==="
    find "$RESULTS_DIR" -type f -name "*.py" -exec echo "--- {} ---" \; -exec cat {} \; 2>/dev/null || echo "No Python files found"
}

run_sequential_test() {
    log_step "Running sequential multi-agent test..."
    
    cleanup_agents
    
    launch_coder_agent
    wait_for_agent "coder-agent" 120
    
    log_info "Waiting 30 seconds for Coder Agent to process..."
    sleep 30
    
    launch_reviewer_agent
    launch_tester_agent
    
    wait_for_agent "reviewer-agent" 60
    wait_for_agent "tester-agent" 60
    
    log_info "All agents launched. Monitoring progress..."
    
    for i in {1..10}; do
        echo ""
        log_info "Progress check $i/10..."
        check_agent_status
        sleep 15
    done
    
    collect_results
}

run_parallel_test() {
    log_step "Running parallel multi-agent test..."
    
    cleanup_agents
    
    launch_coder_agent
    launch_reviewer_agent
    launch_tester_agent
    
    log_info "All agents launched in parallel. Monitoring progress..."
    
    for i in {1..15}; do
        echo ""
        log_info "Progress check $i/15..."
        check_agent_status
        sleep 10
    done
    
    collect_results
}

run_interactive_test() {
    log_step "Running interactive multi-agent test..."
    
    cleanup_agents
    
    echo ""
    echo "Select test scenario:"
    echo "1. Sequential - Coder first, then Reviewer and Tester"
    echo "2. Parallel - All agents simultaneously"
    echo "3. Custom - Choose which agents to launch"
    echo ""
    read -p "Enter choice [1-3]: " choice
    
    case $choice in
        1) run_sequential_test ;;
        2) run_parallel_test ;;
        3)
            echo ""
            read -p "Launch Coder Agent? [y/N]: " launch_coder
            read -p "Launch Reviewer Agent? [y/N]: " launch_reviewer
            read -p "Launch Tester Agent? [y/N]: " launch_tester
            
            cleanup_agents
            
            [[ "$launch_coder" =~ ^[Yy]$ ]] && launch_coder_agent
            [[ "$launch_reviewer" =~ ^[Yy]$ ]] && launch_reviewer_agent
            [[ "$launch_tester" =~ ^[Yy]$ ]] && launch_tester_agent
            
            log_info "Agents launched. Monitoring..."
            
            for i in {1..15}; do
                check_agent_status
                sleep 10
            done
            
            collect_results
            ;;
        *)
            log_error "Invalid choice"
            exit 1
            ;;
    esac
}

show_menu() {
    echo ""
    echo "=========================================="
    echo "  Multi-Agent Collaboration Test"
    echo "  iSulad Runtime with OpenCode Agents"
    echo "=========================================="
    echo ""
    echo "This test demonstrates multiple AI agents"
    echo "collaborating on a software task using"
    echo "iSulad as the container runtime."
    echo ""
    echo "Agent Roles:"
    echo "  - Coder: Implements code changes"
    echo "  - Reviewer: Reviews code quality"
    echo "  - Tester: Writes and runs tests"
    echo ""
    echo "Test Modes:"
    echo "  1. Sequential - Agents run one after another"
    echo "  2. Parallel - All agents run simultaneously"
    echo "  3. Interactive - Custom agent selection"
    echo "  4. Status Check - View current agent status"
    echo "  5. Collect Results - Gather outputs"
    echo "  6. Cleanup - Remove all agents"
    echo "  7. Exit"
    echo ""
}

main() {
    log_info "=== Multi-Agent Collaboration Test ==="
    
    if [ "$1" = "--non-interactive" ]; then
        check_prerequisites
        setup_workspace
        init_grove
        run_parallel_test
        exit 0
    fi
    
    check_prerequisites
    setup_workspace
    init_grove
    
    while true; do
        show_menu
        read -p "Enter choice [1-7]: " choice
        
        case $choice in
            1) run_sequential_test ;;
            2) run_parallel_test ;;
            3) run_interactive_test ;;
            4) check_agent_status ;;
            5) collect_results ;;
            6) cleanup_agents ;;
            7)
                log_info "Exiting..."
                exit 0
                ;;
            *)
                log_error "Invalid choice. Please try again."
                ;;
        esac
        
        echo ""
        read -p "Press Enter to continue..."
    done
}

main "$@"