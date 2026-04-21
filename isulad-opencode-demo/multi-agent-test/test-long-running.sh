#!/bin/bash
# Long-Running Stability Test for Multi-Agent Collaboration
#
# This script tests:
# 1. Agent stability over extended period (1-4 hours)
# 2. Resource usage monitoring (CPU, memory)
# 3. Log collection and analysis
# 4. Crash detection and recovery
# 5. Container health checks

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="$SCRIPT_DIR/workspace"
LOG_DIR="$WORKSPACE/long-running-logs"

DURATION_MINUTES=60
CHECK_INTERVAL=30
AGENT_NAMES="coder-agent reviewer-agent tester-agent"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_step() { echo -e "${BLUE}[STEP]${NC} $1"; }
log_time() { echo -e "${PURPLE}[$(date '+%H:%M:%S')]${NC} $1"; }

init_logs() {
    mkdir -p "$LOG_DIR"
    mkdir -p "$LOG_DIR/agents"
    mkdir -p "$LOG_DIR/stats"
    
    for agent in $AGENT_NAMES; do
        mkdir -p "$LOG_DIR/agents/$agent"
    done
    
    log_info "Log directory: $LOG_DIR"
}

check_agent_alive() {
    local agent="$1"
    local container="workspace--$agent"
    
    if isula ps --format "{{.Names}}" | grep -q "$container"; then
        return 0
    fi
    return 1
}

get_agent_status() {
    local agent="$1"
    local container="workspace--$agent"
    
    isula inspect "$container" --format '{{.State.Status}}' 2>/dev/null || echo "unknown"
}

get_agent_uptime() {
    local agent="$1"
    local container="workspace--$agent"
    
    isula inspect "$container" --format '{{.State.StartedAt}}' 2>/dev/null || echo "unknown"
}

get_container_stats() {
    local container="$1"
    
    isula stats "$container" --no-stream 2>/dev/null || echo "stats unavailable"
}

collect_agent_logs() {
    local agent="$1"
    local container="workspace--$agent"
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    
    isula logs "$container" 2>&1 | tail -100 > "$LOG_DIR/agents/$agent/log_${timestamp}.txt" 2>/dev/null || true
}

collect_all_stats() {
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    local stats_file="$LOG_DIR/stats/stats_${timestamp}.txt"
    
    echo "=== Container Stats at $timestamp ===" > "$stats_file"
    
    for agent in $AGENT_NAMES; do
        container="workspace--$agent"
        if check_agent_alive "$agent"; then
            echo "--- $agent ---" >> "$stats_file"
            get_container_stats "$container" >> "$stats_file"
            echo "" >> "$stats_file"
        fi
    done
    
    echo "=== iSulad System Stats ===" >> "$stats_file"
    isula system info 2>/dev/null >> "$stats_file" || true
}

write_status_report() {
    local iteration="$1"
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    local report_file="$LOG_DIR/status_report.txt"
    
    echo "[$timestamp] Iteration $iteration" >> "$report_file"
    
    for agent in $AGENT_NAMES; do
        local status=$(get_agent_status "$agent")
        local alive=""
        check_agent_alive "$agent" && alive="ALIVE" || alive="DEAD"
        echo "  $agent: $alive ($status)" >> "$report_file"
    done
    
    echo "" >> "$report_file"
}

detect_crash() {
    local agent="$1"
    local container="workspace--$agent"
    
    local status=$(get_agent_status "$agent")
    
    if [ "$status" = "exited" ] || [ "$status" = "dead" ] || [ "$status" = "unknown" ]; then
        return 0
    fi
    return 1
}

restart_agent() {
    local agent="$1"
    local container="workspace--$agent"
    
    log_warn "Agent $agent crashed, attempting restart..."
    
    isula rm -f "$container" 2>/dev/null || true
    
    cd "$WORKSPACE"
    export SCION_ACTIVE_PROFILE=isulad
    
    local task_file="$SCRIPT_DIR/tasks/${agent}.txt"
    local task=""
    
    if [ -f "$task_file" ]; then
        task=$(cat "$task_file")
    else
        case $agent in
            coder-agent)
                task="Continue enhancing calculator.py. Add fibonacci and factorial functions."
                ;;
            reviewer-agent)
                task="Continue reviewing code quality. Check for edge cases."
                ;;
            tester-agent)
                task="Continue writing tests. Add performance benchmarks."
                ;;
        esac
    fi
    
    scion start "$agent" "$task" \
        -i localhost/scion/scion-opencode:latest \
        --harness-config opencode \
        --debug 2>&1 | tee "$LOG_DIR/agents/${agent}/restart.log" &
    
    log_info "Agent $agent restart initiated"
}

run_health_check() {
    log_step "Running health check..."
    
    local crashed_count=0
    local alive_count=0
    
    for agent in $AGENT_NAMES; do
        if check_agent_alive "$agent"; then
            alive_count=$((alive_count + 1))
            
            local status=$(get_agent_status "$agent")
            if [ "$status" = "running" ]; then
                log_info "$agent: healthy (running)"
            else
                log_warn "$agent: alive but status=$status"
            fi
        else
            crashed_count=$((crashed_count + 1))
            log_error "$agent: not running!"
            
            if detect_crash "$agent"; then
                restart_agent "$agent"
            fi
        fi
    done
    
    echo ""
    log_info "Health Summary: $alive_count alive, $crashed_count crashed"
    
    return $crashed_count
}

run_stability_test() {
    local duration=$DURATION_MINUTES
    local interval=$CHECK_INTERVAL
    local total_checks=$((duration * 60 / interval))
    
    log_step "Starting long-running stability test..."
    log_info "Duration: $duration minutes"
    log_info "Check interval: $interval seconds"
    log_info "Total checks: $total_checks"
    
    init_logs
    
    echo "=== Long-Running Stability Test ===" > "$LOG_DIR/test_summary.txt"
    echo "Started: $(date)" >> "$LOG_DIR/test_summary.txt"
    echo "Duration: $duration minutes" >> "$LOG_DIR/test_summary.txt"
    echo "Interval: $interval seconds" >> "$LOG_DIR/test_summary.txt"
    echo "" >> "$LOG_DIR/test_summary.txt"
    
    local crash_events=0
    local restart_events=0
    local check_num=0
    
    while [ $check_num -lt $total_checks ]; do
        check_num=$((check_num + 1))
        
        log_time "Check $check_num/$total_checks"
        
        run_health_check
        local crashed=$?
        
        if [ $crashed -gt 0 ]; then
            crash_events=$((crash_events + crashed))
            restart_events=$((restart_events + crashed))
        fi
        
        write_status_report "$check_num"
        collect_all_stats
        
        if [ $((check_num % 5)) -eq 0 ]; then
            log_step "Collecting agent logs..."
            for agent in $AGENT_NAMES; do
                collect_agent_logs "$agent"
            done
        fi
        
        sleep $interval
    done
    
    echo "" >> "$LOG_DIR/test_summary.txt"
    echo "=== Test Completed ===" >> "$LOG_DIR/test_summary.txt"
    echo "Finished: $(date)" >> "$LOG_DIR/test_summary.txt"
    echo "Crash events: $crash_events" >> "$LOG_DIR/test_summary.txt"
    echo "Restart events: $restart_events" >> "$LOG_DIR/test_summary.txt"
    
    log_step "Test completed!"
    log_info "Duration: $duration minutes"
    log_info "Crash events: $crash_events"
    log_info "Restart events: $restart_events"
    log_info "Logs saved to: $LOG_DIR"
    
    if [ $crash_events -eq 0 ]; then
        log_info "STABILITY TEST PASSED: No crashes detected"
        return 0
    else
        log_warn "STABILITY TEST COMPLETED: $crash_events crashes detected and recovered"
        return 1
    fi
}

show_realtime_monitor() {
    log_step "Starting realtime monitor..."
    
    while true; do
        clear
        echo "=========================================="
        echo "  Multi-Agent Realtime Monitor"
        echo "  Time: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "=========================================="
        echo ""
        
        for agent in $AGENT_NAMES; do
            container="workspace--$agent"
            
            echo "--- $agent ---"
            
            if check_agent_alive "$agent"; then
                local status=$(get_agent_status "$agent")
                local uptime=$(get_agent_uptime "$agent")
                
                echo "Status: $status"
                echo "Started: $uptime"
                
                echo "Resource Usage:"
                get_container_stats "$container" | head -1
                
                echo "Recent Log (last 5 lines):"
                isula logs "$container" 2>&1 | tail -5
            else
                echo "Status: NOT RUNNING"
            fi
            echo ""
        done
        
        echo "=========================================="
        echo "Press Ctrl+C to stop monitoring"
        echo "=========================================="
        
        sleep 5
    done
}

analyze_logs() {
    log_step "Analyzing collected logs..."
    
    if [ ! -d "$LOG_DIR" ]; then
        log_error "No logs found. Run test first."
        return 1
    fi
    
    echo "=== Log Analysis Report ==="
    echo ""
    
    echo "1. Status History:"
    if [ -f "$LOG_DIR/status_report.txt" ]; then
        cat "$LOG_DIR/status_report.txt" | tail -50
    fi
    echo ""
    
    echo "2. Crash Detection:"
    grep -i "crash\|error\|fail\|dead\|exited" "$LOG_DIR/status_report.txt" 2>/dev/null || echo "No crashes detected"
    echo ""
    
    echo "3. Agent Logs Summary:"
    for agent in $AGENT_NAMES; do
        log_count=$(find "$LOG_DIR/agents/$agent" -name "*.txt" 2>/dev/null | wc -l)
        echo "  $agent: $log_count log files"
        
        if [ -f "$LOG_DIR/agents/$agent/restart.log" ]; then
            echo "    Restart events: check restart.log"
        fi
    done
    echo ""
    
    echo "4. Resource Stats Files:"
    find "$LOG_DIR/stats" -name "*.txt" 2>/dev/null | wc -l
    echo ""
    
    if [ -f "$LOG_DIR/test_summary.txt" ]; then
        echo "5. Test Summary:"
        cat "$LOG_DIR/test_summary.txt"
    fi
}

cleanup_test() {
    log_step "Cleaning up test environment..."
    
    for agent in $AGENT_NAMES; do
        container="workspace--$agent"
        if isula ps -a --format "{{.Names}}" | grep -q "$container"; then
            log_warn "Stopping $container..."
            isula stop "$container" 2>/dev/null || true
            isula rm -f "$container" 2>/dev/null || true
        fi
    done
    
    log_info "Cleanup complete"
}

show_menu() {
    echo ""
    echo "=========================================="
    echo "  Long-Running Stability Test"
    echo "=========================================="
    echo ""
    echo "Test Options:"
    echo "  1. Quick Test (10 min) - Basic stability"
    echo "  2. Standard Test (60 min) - Full stability"
    echo "  3. Extended Test (240 min) - Long-term"
    echo "  4. Custom Test - Set your own duration"
    echo ""
    echo "Monitoring:"
    echo "  5. Realtime Monitor - Live agent status"
    echo "  6. Health Check - One-time check"
    echo ""
    echo "Analysis:"
    echo "  7. Analyze Logs - Review test results"
    echo "  8. View Summary - Test summary"
    echo ""
    echo "Management:"
    echo "  9. Cleanup - Stop and remove all agents"
    echo "  10. Exit"
    echo ""
}

main() {
    log_info "=== Long-Running Stability Test ==="
    
    if [ "$1" = "--quick" ]; then
        DURATION_MINUTES=10
        run_stability_test
        exit 0
    fi
    
    if [ "$1" = "--standard" ]; then
        DURATION_MINUTES=60
        run_stability_test
        exit 0
    fi
    
    if [ "$1" = "--extended" ]; then
        DURATION_MINUTES=240
        run_stability_test
        exit 0
    fi
    
    if [ "$1" = "--monitor" ]; then
        show_realtime_monitor
        exit 0
    fi
    
    if [ "$1" = "--analyze" ]; then
        analyze_logs
        exit 0
    fi
    
    while true; do
        show_menu
        read -p "Enter choice [1-10]: " choice
        
        case $choice in
            1)
                DURATION_MINUTES=10
                run_stability_test
                ;;
            2)
                DURATION_MINUTES=60
                run_stability_test
                ;;
            3)
                DURATION_MINUTES=240
                run_stability_test
                ;;
            4)
                read -p "Enter duration in minutes: " duration
                DURATION_MINUTES=$duration
                run_stability_test
                ;;
            5)
                show_realtime_monitor
                ;;
            6)
                run_health_check
                ;;
            7)
                analyze_logs
                ;;
            8)
                if [ -f "$LOG_DIR/test_summary.txt" ]; then
                    cat "$LOG_DIR/test_summary.txt"
                else
                    log_warn "No summary found. Run test first."
                fi
                ;;
            9)
                cleanup_test
                ;;
            10)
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