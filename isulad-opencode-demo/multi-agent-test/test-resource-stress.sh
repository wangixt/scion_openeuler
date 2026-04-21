#!/bin/bash
# Resource Stress Test for Multi-Agent System
#
# This script tests:
# 1. Resource usage under load
# 2. Memory behavior
# 3. CPU utilization patterns
# 4. Container limits

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="$SCRIPT_DIR/workspace"
STRESS_LOG="$WORKSPACE/stress-test-logs"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_step() { echo -e "${BLUE}[STEP]${NC} $1"; }

init_stress_logs() {
    mkdir -p "$STRESS_LOG"
    log_info "Stress test logs: $STRESS_LOG"
}

get_memory_usage() {
    local container="$1"
    isula stats "$container" --no-stream --format "{{.MemUsage}}" 2>/dev/null || echo "N/A"
}

get_cpu_usage() {
    local container="$1"
    isula stats "$container" --no-stream --format "{{.CPUPerc}}" 2>/dev/null || echo "N/A"
}

get_network_usage() {
    local container="$1"
    isula stats "$container" --no-stream --format "{{.NetIO}}" 2>/dev/null || echo "N/A"
}

get_block_usage() {
    local container="$1"
    isula stats "$container" --no-stream --format "{{.BlockIO}}" 2>/dev/null || echo "N/A"
}

collect_resource_snapshot() {
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    local snapshot_file="$STRESS_LOG/snapshot_${timestamp}.txt"
    
    echo "=== Resource Snapshot at $timestamp ===" > "$snapshot_file"
    
    for agent in coder-agent reviewer-agent tester-agent; do
        container="workspace--$agent"
        
        if isula ps --format "{{.Names}}" | grep -q "$container"; then
            echo "--- $agent ---" >> "$snapshot_file"
            echo "Memory: $(get_memory_usage "$container")" >> "$snapshot_file"
            echo "CPU: $(get_cpu_usage "$container")" >> "$snapshot_file"
            echo "Network: $(get_network_usage "$container")" >> "$snapshot_file"
            echo "Block I/O: $(get_block_usage "$container")" >> "$snapshot_file"
            echo "" >> "$snapshot_file"
        fi
    done
    
    log_info "Snapshot saved: $snapshot_file"
}

monitor_resources() {
    local duration="${1:-60}"
    local interval="${2:-10}"
    local iterations=$((duration / interval))
    
    log_step "Monitoring resources for $duration seconds..."
    
    init_stress_logs
    
    echo "=== Resource Monitoring Log ===" > "$STRESS_LOG/monitoring.log"
    echo "Started: $(date)" >> "$STRESS_LOG/monitoring.log"
    echo "Duration: $duration seconds" >> "$STRESS_LOG/monitoring.log"
    echo "Interval: $interval seconds" >> "$STRESS_LOG/monitoring.log"
    echo "" >> "$STRESS_LOG/monitoring.log"
    
    for i in $(seq 1 $iterations); do
        echo "[$(date '+%H:%M:%S')] Iteration $i/$iterations" >> "$STRESS_LOG/monitoring.log"
        
        for agent in coder-agent reviewer-agent tester-agent; do
            container="workspace--$agent"
            
            if isula ps --format "{{.Names}}" | grep -q "$container"; then
                local mem=$(get_memory_usage "$container")
                local cpu=$(get_cpu_usage "$container")
                
                echo "  $agent: CPU=$cpu, MEM=$mem" >> "$STRESS_LOG/monitoring.log"
                
                local mem_mb=$(echo "$mem" | grep -oP '\d+(?=MiB)' 2>/dev/null || echo "0")
                if [ "$mem_mb" -gt 500 ]; then
                    log_warn "High memory usage for $agent: $mem"
                fi
                
                local cpu_pct=$(echo "$cpu" | grep -oP '\d+(?=%)' 2>/dev/null || echo "0")
                if [ "$cpu_pct" -gt 80 ]; then
                    log_warn "High CPU usage for $agent: $cpu"
                fi
            fi
        done
        
        echo "" >> "$STRESS_LOG/monitoring.log"
        sleep $interval
    done
    
    echo "Completed: $(date)" >> "$STRESS_LOG/monitoring.log"
    
    log_step "Monitoring complete. Analyzing..."
    analyze_resource_usage
}

analyze_resource_usage() {
    log_step "Analyzing resource usage..."
    
    if [ -f "$STRESS_LOG/monitoring.log" ]; then
        echo "=== Resource Analysis ==="
        
        echo ""
        echo "Peak Memory Usage:"
        grep "MEM=" "$STRESS_LOG/monitoring.log" | sort -t= -k3 -n | tail -5
        
        echo ""
        echo "Peak CPU Usage:"
        grep "CPU=" "$STRESS_LOG/monitoring.log" | sort -t= -k2 -n | tail -5
        
        echo ""
        echo "Memory warnings (>500MiB):"
        grep "High memory" "$STRESS_LOG/monitoring.log" || echo "None"
        
        echo ""
        echo "CPU warnings (>80%):"
        grep "High CPU" "$STRESS_LOG/monitoring.log" || echo "None"
    fi
}

run_load_test() {
    local duration="${1:-300}"
    
    log_step "Running load test for $duration seconds..."
    
    init_stress_logs
    
    monitor_resources "$duration" 5 &
    local monitor_pid=$!
    
    log_info "Monitor running with PID $monitor_pid"
    
    log_info "Waiting for test duration..."
    sleep "$duration"
    
    log_info "Test completed. Stopping monitor..."
    kill $monitor_pid 2>/dev/null || true
    
    analyze_resource_usage
}

check_container_limits() {
    log_step "Checking container limits..."
    
    for agent in coder-agent reviewer-agent tester-agent; do
        container="workspace--$agent"
        
        if isula ps --format "{{.Names}}" | grep -q "$container"; then
            echo "--- $agent ---"
            echo "Memory limit:"
            isula inspect "$container" --format '{{.HostConfig.Memory}}' 2>/dev/null || echo "Not set"
            
            echo "CPU shares:"
            isula inspect "$container" --format '{{.HostConfig.CpuShares}}' 2>/dev/null || echo "Not set"
            
            echo "CPU quota:"
            isula inspect "$container" --format '{{.HostConfig.CpuQuota}}' 2>/dev/null || echo "Not set"
            echo ""
        fi
    done
}

run_continuous_workload() {
    local duration="${1:-600}"
    
    log_step "Running continuous workload for $duration seconds..."
    
    log_info "Agents should be actively processing tasks"
    log_info "Monitoring resource usage..."
    
    init_stress_logs
    
    local end_time=$((SECONDS + duration))
    
    while [ $SECONDS -lt $end_time ]; do
        local remaining=$((end_time - SECONDS))
        local elapsed=$((SECONDS))
        
        echo "[$(date '+%H:%M:%S')] Elapsed: $elapsed s, Remaining: $remaining s"
        
        collect_resource_snapshot
        
        for agent in coder-agent reviewer-agent tester-agent; do
            container="workspace--$agent"
            
            if isula ps --format "{{.Names}}" | grep -q "$container"; then
                local mem=$(get_memory_usage "$container")
                local cpu=$(get_cpu_usage "$container")
                echo "  $agent: CPU=$cpu, MEM=$mem"
            fi
        done
        
        echo ""
        sleep 30
    done
    
    log_step "Continuous workload test completed"
    analyze_resource_usage
}

show_menu() {
    echo ""
    echo "=========================================="
    echo "  Resource Stress Test"
    echo "=========================================="
    echo ""
    echo "1. Quick Monitor (60 seconds)"
    echo "2. Standard Monitor (5 minutes)"
    echo "3. Extended Monitor (30 minutes)"
    echo "4. Custom Duration Monitor"
    echo "5. Continuous Workload Test"
    echo "6. Check Container Limits"
    echo "7. Analyze Past Results"
    echo "8. Exit"
    echo ""
}

main() {
    log_info "=== Resource Stress Test ==="
    
    if [ "$1" = "--quick" ]; then
        monitor_resources 60 5
        exit 0
    fi
    
    if [ "$1" = "--standard" ]; then
        monitor_resources 300 10
        exit 0
    fi
    
    while true; do
        show_menu
        read -p "Enter choice [1-8]: " choice
        
        case $choice in
            1)
                monitor_resources 60 5
                ;;
            2)
                monitor_resources 300 10
                ;;
            3)
                monitor_resources 1800 30
                ;;
            4)
                read -p "Enter duration in seconds: " duration
                monitor_resources "$duration" 10
                ;;
            5)
                read -p "Enter workload duration in seconds (default 600): " duration
                duration=${duration:-600}
                run_continuous_workload "$duration"
                ;;
            6)
                check_container_limits
                ;;
            7)
                analyze_resource_usage
                ;;
            8)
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