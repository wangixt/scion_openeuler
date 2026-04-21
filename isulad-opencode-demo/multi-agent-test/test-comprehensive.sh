#!/bin/bash
# Comprehensive Multi-Agent Stability Test Suite
#
# This script combines all stability tests:
# 1. Long-running stability test
# 2. Crash recovery test
# 3. Resource stress test
# 4. Auto-generated report

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="$SCRIPT_DIR/workspace"
REPORT_DIR="$WORKSPACE/test-reports"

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
log_test() { echo -e "${PURPLE}[TEST]${NC} $1"; }

init_report() {
    mkdir -p "$REPORT_DIR"
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    REPORT_FILE="$REPORT_DIR/comprehensive_report_${timestamp}.txt"
    
    echo "=== Multi-Agent Comprehensive Stability Test Report ===" > "$REPORT_FILE"
    echo "Generated: $(date)" >> "$REPORT_FILE"
    echo "Workspace: $WORKSPACE" >> "$REPORT_FILE"
    echo "" >> "$REPORT_FILE"
}

append_report() {
    echo "$1" >> "$REPORT_FILE"
}

run_basic_check() {
    log_step "=== Basic Environment Check ==="
    append_report "=== Basic Environment Check ==="
    
    local passed=true
    
    if ! command -v isula &> /dev/null; then
        log_error "isula not found"
        append_report "FAILED: isula not installed"
        passed=false
    else
        log_info "isula: $(isula --version)"
        append_report "PASSED: isula $(isula --version)"
    fi
    
    if ! command -v scion &> /dev/null; then
        log_error "scion not found"
        append_report "FAILED: scion not installed"
        passed=false
    else
        log_info "scion: $(scion --version 2>/dev/null || echo 'available')"
        append_report "PASSED: scion installed"
    fi
    
    if ! isula images | grep -q "scion-opencode"; then
        log_error "scion-opencode image not found"
        append_report "FAILED: scion-opencode image missing"
        passed=false
    else
        log_info "scion-opencode image available"
        append_report "PASSED: scion-opencode image available"
    fi
    
    append_report ""
    
    if $passed; then
        log_info "Basic check PASSED"
        return 0
    else
        log_error "Basic check FAILED"
        return 1
    fi
}

run_agent_launch_test() {
    log_step "=== Agent Launch Test ==="
    append_report "=== Agent Launch Test ==="
    
    local passed=0
    local failed=0
    
    for agent in coder-agent reviewer-agent tester-agent; do
        log_test "Testing $agent launch..."
        
        cd "$WORKSPACE"
        export SCION_ACTIVE_PROFILE=isulad
        
        local container="workspace--$agent"
        isula rm -f "$container" 2>/dev/null || true
        
        local task="Stability test launch for $agent"
        scion start "$agent" "$task" \
            -i localhost/scion/scion-opencode:latest \
            --harness-config opencode \
            --debug &
        
        sleep 15
        
        if isula ps --format "{{.Names}}" | grep -q "$container"; then
            log_info "$agent launched successfully"
            append_report "PASSED: $agent launch successful"
            passed=$((passed + 1))
        else
            log_error "$agent launch failed"
            append_report "FAILED: $agent launch failed"
            failed=$((failed + 1))
        fi
    done
    
    append_report ""
    append_report "Launch Test Summary: $passed passed, $failed failed"
    append_report ""
    
    if [ $failed -eq 0 ]; then
        log_info "Launch test PASSED"
        return 0
    else
        log_error "Launch test FAILED"
        return 1
    fi
}

run_stability_monitor() {
    local duration="${1:-60}"
    
    log_step "=== Stability Monitor ($duration seconds) ==="
    append_report "=== Stability Monitor ($duration seconds) ==="
    
    local interval=10
    local iterations=$((duration / interval))
    local crashes=0
    
    for i in $(seq 1 $iterations); do
        log_test "Check $i/$iterations"
        
        for agent in coder-agent reviewer-agent tester-agent; do
            container="workspace--$agent"
            
            if isula ps --format "{{.Names}}" | grep -q "$container"; then
                local status=$(isula inspect "$container" --format '{{.State.Status}}')
                append_report "[$(date '+%H:%M:%S')] $agent: $status"
            else
                log_error "$agent crashed at iteration $i"
                append_report "[$(date '+%H:%M:%S')] $agent: CRASHED"
                crashes=$((crashes + 1))
            fi
        done
        
        sleep $interval
    done
    
    append_report ""
    append_report "Stability Monitor: $crashes crash events detected"
    append_report ""
    
    if [ $crashes -eq 0 ]; then
        log_info "Stability monitor PASSED"
        return 0
    else
        log_warn "Stability monitor: $crashes crashes detected"
        return 1
    fi
}

run_resource_check() {
    log_step "=== Resource Usage Check ==="
    append_report "=== Resource Usage Check ==="
    
    for agent in coder-agent reviewer-agent tester-agent; do
        container="workspace--$agent"
        
        if isula ps --format "{{.Names}}" | grep -q "$container"; then
            local stats=$(isula stats "$container" --no-stream 2>/dev/null || echo "N/A")
            append_report "$agent: $stats"
            log_info "$agent resources checked"
        fi
    done
    
    append_report ""
    log_info "Resource check completed"
}

run_crash_recovery_test() {
    log_step "=== Crash Recovery Test ==="
    append_report "=== Crash Recovery Test ==="
    
    local passed=0
    local failed=0
    
    for agent in coder-agent reviewer-agent tester-agent; do
        container="workspace--$agent"
        
        log_test "Testing crash recovery for $agent..."
        
        isula kill "$container" 2>/dev/null || true
        isula rm -f "$container" 2>/dev/null || true
        
        append_report "[$(date '+%H:%M:%S')] Simulated crash for $agent"
        
        sleep 5
        
        cd "$WORKSPACE"
        export SCION_ACTIVE_PROFILE=isulad
        
        scion start "$agent" "Recovery test" \
            -i localhost/scion/scion-opencode:latest \
            --harness-config opencode &
        
        sleep 20
        
        if isula ps --format "{{.Names}}" | grep -q "$container"; then
            log_info "$agent recovered successfully"
            append_report "PASSED: $agent recovery successful"
            passed=$((passed + 1))
        else
            log_error "$agent recovery failed"
            append_report "FAILED: $agent recovery failed"
            failed=$((failed + 1))
        fi
    done
    
    append_report ""
    append_report "Recovery Test Summary: $passed passed, $failed failed"
    append_report ""
    
    if [ $failed -eq 0 ]; then
        log_info "Crash recovery test PASSED"
        return 0
    else
        log_error "Crash recovery test FAILED"
        return 1
    fi
}

cleanup_agents() {
    log_step "Cleaning up test agents..."
    
    for agent in coder-agent reviewer-agent tester-agent; do
        container="workspace--$agent"
        isula rm -f "$container" 2>/dev/null || true
    done
    
    log_info "Cleanup complete"
}

generate_summary() {
    append_report "=== Test Summary ==="
    append_report "Completed: $(date)"
    append_report ""
    append_report "Report saved to: $REPORT_FILE"
    
    log_step "=== Test Summary ==="
    log_info "Report generated: $REPORT_FILE"
    
    cat "$REPORT_FILE"
}

run_quick_test() {
    log_info "=== Running Quick Stability Test (5 min) ==="
    
    init_report
    run_basic_check || true
    run_agent_launch_test || true
    run_stability_monitor 60
    run_resource_check
    cleanup_agents
    generate_summary
}

run_standard_test() {
    log_info "=== Running Standard Stability Test (30 min) ==="
    
    init_report
    run_basic_check || true
    run_agent_launch_test || true
    run_stability_monitor 300
    run_resource_check
    run_crash_recovery_test || true
    run_stability_monitor 60
    cleanup_agents
    generate_summary
}

run_full_test() {
    log_info "=== Running Full Stability Test (2 hours) ==="
    
    init_report
    run_basic_check || true
    run_agent_launch_test || true
    
    append_report "=== Extended Monitoring Phase 1 (60 min) ==="
    run_stability_monitor 3600 || true
    
    run_resource_check
    run_crash_recovery_test || true
    
    append_report "=== Extended Monitoring Phase 2 (60 min) ==="
    run_stability_monitor 3600 || true
    
    run_resource_check
    cleanup_agents
    generate_summary
}

show_menu() {
    echo ""
    echo "=========================================="
    echo "  Comprehensive Stability Test Suite"
    echo "=========================================="
    echo ""
    echo "Quick Tests:"
    echo "  1. Quick Test (5 min) - Basic validation"
    echo "  2. Standard Test (30 min) - Full validation"
    echo ""
    echo "Extended Tests:"
    echo "  3. Full Test (2 hours) - Complete validation"
    echo "  4. Custom Duration Test"
    echo ""
    echo "Individual Tests:"
    echo "  5. Agent Launch Test"
    echo "  6. Stability Monitor"
    echo "  7. Resource Check"
    echo "  8. Crash Recovery Test"
    echo ""
    echo "Reports:"
    echo "  9. View Latest Report"
    echo "  10. List All Reports"
    echo ""
    echo "Management:"
    echo "  11. Cleanup Agents"
    echo "  12. Exit"
    echo ""
}

main() {
    if [ "$1" = "--quick" ]; then
        run_quick_test
        exit 0
    fi
    
    if [ "$1" = "--standard" ]; then
        run_standard_test
        exit 0
    fi
    
    if [ "$1" = "--full" ]; then
        run_full_test
        exit 0
    fi
    
    while true; do
        show_menu
        read -p "Enter choice [1-12]: " choice
        
        case $choice in
            1) run_quick_test ;;
            2) run_standard_test ;;
            3) run_full_test ;;
            4)
                read -p "Enter duration in minutes: " duration
                init_report
                run_basic_check || true
                run_agent_launch_test || true
                run_stability_monitor $((duration * 60))
                run_resource_check
                cleanup_agents
                generate_summary
                ;;
            5)
                init_report
                run_agent_launch_test
                ;;
            6)
                read -p "Enter monitor duration in seconds: " duration
                init_report
                run_stability_monitor "$duration"
                ;;
            7)
                init_report
                run_resource_check
                generate_summary
                ;;
            8)
                init_report
                run_crash_recovery_test
                generate_summary
                ;;
            9)
                if [ -d "$REPORT_DIR" ]; then
                    latest=$(ls -t "$REPORT_DIR"/*.txt 2>/dev/null | head -1)
                    if [ -n "$latest" ]; then
                        cat "$latest"
                    else
                        log_warn "No reports found"
                    fi
                else
                    log_warn "Report directory not found"
                fi
                ;;
            10)
                if [ -d "$REPORT_DIR" ]; then
                    ls -la "$REPORT_DIR"
                else
                    log_warn "No reports found"
                fi
                ;;
            11) cleanup_agents ;;
            12)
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