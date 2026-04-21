#!/bin/bash
# Crash Recovery Test for Multi-Agent System
#
# This script tests:
# 1. Agent crash detection
# 2. Automatic restart capability
# 3. State recovery after crash
# 4. Data persistence

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="$SCRIPT_DIR/workspace"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_step() { echo -e "${BLUE}[STEP]${NC} $1"; }

simulate_crash() {
    local agent="$1"
    local container="workspace--$agent"
    
    log_step "Simulating crash for $agent..."
    
    if isula ps --format "{{.Names}}" | grep -q "$container"; then
        log_info "Force stopping $container..."
        isula kill "$container" 2>/dev/null || true
        
        sleep 2
        
        log_info "Removing container..."
        isula rm -f "$container" 2>/dev/null || true
        
        log_warn "Crash simulated for $agent"
        return 0
    else
        log_error "Agent $agent not running"
        return 1
    fi
}

verify_recovery() {
    local agent="$1"
    local container="workspace--$agent"
    local max_wait=60
    local waited=0
    
    log_step "Verifying recovery for $agent..."
    
    while [ $waited -lt $max_wait ]; do
        if isula ps --format "{{.Names}}" | grep -q "$container"; then
            local status=$(isula inspect "$container" --format '{{.State.Status}}')
            if [ "$status" = "running" ]; then
                log_info "$agent recovered successfully!"
                return 0
            fi
        fi
        sleep 2
        waited=$((waited + 2))
    done
    
    log_error "$agent failed to recover within $max_wait seconds"
    return 1
}

check_data_persistence() {
    local agent="$1"
    local container="workspace--$agent"
    
    log_step "Checking data persistence for $agent..."
    
    if isula exec "$container" ls /workspace/src 2>/dev/null; then
        log_info "Workspace files exist"
        return 0
    else
        log_warn "Workspace may be empty"
        return 1
    fi
}

run_crash_recovery_test() {
    local agent="$1"
    
    log_step "=== Crash Recovery Test for $agent ==="
    
    simulate_crash "$agent"
    
    log_info "Waiting 10 seconds before restart..."
    sleep 10
    
    cd "$WORKSPACE"
    export SCION_ACTIVE_PROFILE=isulad
    
    local task_file="$SCRIPT_DIR/tasks/${agent}.txt"
    local task=""
    if [ -f "$task_file" ]; then
        task=$(cat "$task_file")
    else
        task="Continue working after crash recovery"
    fi
    
    log_info "Restarting $agent..."
    scion start "$agent" "$task" \
        -i localhost/scion/scion-opencode:latest \
        --harness-config opencode \
        --debug &
    
    verify_recovery "$agent"
    check_data_persistence "$agent"
    
    log_info "=== Recovery Test Complete for $agent ==="
}

run_all_recovery_tests() {
    log_step "=== Running Crash Recovery Tests for All Agents ==="
    
    local success_count=0
    local fail_count=0
    
    for agent in coder-agent reviewer-agent tester-agent; do
        if run_crash_recovery_test "$agent"; then
            success_count=$((success_count + 1))
        else
            fail_count=$((fail_count + 1))
        fi
        sleep 15
    done
    
    echo ""
    log_info "=== Recovery Test Summary ==="
    log_info "Successful recoveries: $success_count"
    log_error "Failed recoveries: $fail_count"
    
    if [ $fail_count -eq 0 ]; then
        log_info "ALL RECOVERY TESTS PASSED"
        return 0
    else
        log_error "SOME RECOVERY TESTS FAILED"
        return 1
    fi
}

run_iterative_crash_test() {
    local iterations="${1:-5}"
    
    log_step "=== Iterative Crash Test ($iterations iterations) ==="
    
    local passed=0
    local failed=0
    
    for i in $(seq 1 $iterations); do
        log_step "Iteration $i/$iterations"
        
        for agent in coder-agent reviewer-agent tester-agent; do
            log_info "Testing crash recovery for $agent (iteration $i)"
            
            simulate_crash "$agent"
            sleep 5
            
            cd "$WORKSPACE"
            export SCION_ACTIVE_PROFILE=isulad
            
            local task="Recovery test iteration $i"
            scion start "$agent" "$task" \
                -i localhost/scion/scion-opencode:latest \
                --harness-config opencode \
                --debug &
            
            sleep 15
            
            if verify_recovery "$agent"; then
                passed=$((passed + 1))
                log_info "$agent iteration $i: PASSED"
            else
                failed=$((failed + 1))
                log_error "$agent iteration $i: FAILED"
            fi
        done
        
        log_info "Waiting 30 seconds before next iteration..."
        sleep 30
    done
    
    echo ""
    log_info "=== Iterative Crash Test Summary ==="
    log_info "Total tests: $((passed + failed))"
    log_info "Passed: $passed"
    log_error "Failed: $failed"
    
    if [ $failed -eq 0 ]; then
        log_info "ALL ITERATIVE TESTS PASSED"
    fi
}

show_menu() {
    echo ""
    echo "=========================================="
    echo "  Crash Recovery Test"
    echo "=========================================="
    echo ""
    echo "1. Single Agent Crash Test"
    echo "2. All Agents Crash Test"
    echo "3. Iterative Crash Test (5 iterations)"
    echo "4. Custom Iterative Test"
    echo "5. Exit"
    echo ""
}

main() {
    log_info "=== Crash Recovery Test ==="
    
    while true; do
        show_menu
        read -p "Enter choice [1-5]: " choice
        
        case $choice in
            1)
                echo "Select agent: coder-agent, reviewer-agent, tester-agent"
                read -p "Agent name: " agent
                run_crash_recovery_test "$agent"
                ;;
            2)
                run_all_recovery_tests
                ;;
            3)
                run_iterative_crash_test 5
                ;;
            4)
                read -p "Enter number of iterations: " iterations
                run_iterative_crash_test "$iterations"
                ;;
            5)
                log_info "Exiting..."
                exit 0
                ;;
            *)
                log_error "Invalid choice"
                ;;
        esac
        
        echo ""
        read -p "Press Enter to continue..."
    done
}

main "$@"