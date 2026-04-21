# Multi-Agent Collaboration Test Suite

Complete test suite for multi-agent collaboration using iSulad runtime, including basic functionality tests, long-running stability tests, crash recovery tests, and resource stress tests.

## Directory Structure

```
multi-agent-test/
├── test-multi-agent.sh        # Basic multi-agent test
├── test-long-running.sh       # Long-running stability test
├── test-crash-recovery.sh     # Crash recovery test
├── test-resource-stress.sh    # Resource stress test
├── test-comprehensive.sh      # Comprehensive test suite
├── quick-test.sh              # Quick test script
├── settings.yaml              # Scion global settings
├── harness-configs/           # Harness configurations
│   └── opencode/config.yaml
├── templates/                 # Agent templates
│   ├── coder/
│   ├── reviewer/
│   └── tester/
├── tasks/                     # Agent task definitions
│   ├── coder-agent.txt
│   ├── reviewer-agent.txt
│   └── tester-agent.txt
└── workspace/                 # Test workspace (runtime)
    ├── src/calculator.py
    ├── results/               # Test results
    ├── long-running-logs/     # Stability test logs
    ├── stress-test-logs/      # Stress test logs
    └── test-reports/          # Comprehensive reports
```

## Agent Roles

| Agent | Role | Responsibilities |
|-------|------|------------------|
| coder-agent | Implementer | Write code, implement features, fix bugs |
| reviewer-agent | Quality Assurance | Review code, identify issues, suggest improvements |
| tester-agent | Validator | Write tests, run tests, report results |

## Test Scripts

### 1. Basic Multi-Agent Test (`test-multi-agent.sh`)

Basic functionality test demonstrating agent collaboration.

```bash
# Interactive mode
./test-multi-agent.sh

# Non-interactive mode
./test-multi-agent.sh --non-interactive

# Quick test
./quick-test.sh
```

Modes:
- **Sequential**: Coder first, then Reviewer and Tester
- **Parallel**: All agents simultaneously
- **Interactive**: Custom agent selection

### 2. Long-Running Stability Test (`test-long-running.sh`)

Tests agent stability over extended periods.

```bash
# Quick test (10 min)
./test-long-running.sh --quick

# Standard test (60 min)
./test-long-running.sh --standard

# Extended test (240 min)
./test-long-running.sh --extended

# Interactive menu
./test-long-running.sh
```

Features:
- Continuous health monitoring
- Automatic crash detection
- Resource usage tracking
- Log collection and analysis

### 3. Crash Recovery Test (`test-crash-recovery.sh`)

Tests crash detection and automatic recovery.

```bash
./test-crash-recovery.sh
```

Features:
- Simulated agent crashes
- Automatic restart verification
- Data persistence check
- Iterative crash tests

### 4. Resource Stress Test (`test-resource-stress.sh`)

Monitors resource usage under load.

```bash
# Quick monitor (60 sec)
./test-resource-stress.sh --quick

# Standard monitor (5 min)
./test-resource-stress.sh --standard

# Interactive menu
./test-resource-stress.sh
```

Features:
- CPU/Memory monitoring
- Network/Block I/O tracking
- Peak usage analysis
- Warning alerts for high usage

### 5. Comprehensive Test Suite (`test-comprehensive.sh`)

Combines all tests with auto-generated reports.

```bash
# Quick test (5 min)
./test-comprehensive.sh --quick

# Standard test (30 min)
./test-comprehensive.sh --standard

# Full test (2 hours)
./test-comprehensive.sh --full

# Interactive menu
./test-comprehensive.sh
```

Features:
- All tests combined
- Auto-generated reports
- Pass/fail tracking
- Detailed logging

## Quick Start

```bash
# 1. Ensure prerequisites
isula --version
scion --version
isula images | grep scion-opencode

# 2. Run basic test
cd /home/test/scion/isulad-opencode-demo/multi-agent-test
./test-multi-agent.sh

# 3. Run stability test
./test-long-running.sh --quick

# 4. Run comprehensive test
./test-comprehensive.sh --quick
```

## Long-Running Stability Verification

For extended stability verification:

```bash
# Option 1: 1-hour stability test
./test-long-running.sh --standard

# Option 2: 4-hour extended test
./test-long-running.sh --extended

# Option 3: Comprehensive test (2 hours)
./test-comprehensive.sh --full

# Option 4: Custom duration
./test-long-running.sh
# Choose "4. Custom Test"
```

### Monitoring During Test

```bash
# Realtime monitor
./test-long-running.sh --monitor

# Or manually:
isula ps
isula stats workspace--coder-agent --no-stream
isula logs workspace--coder-agent
```

### Analyzing Results

```bash
# Analyze collected logs
./test-long-running.sh --analyze

# View test summary
cat workspace/long-running-logs/test_summary.txt

# View comprehensive report
cat workspace/test-reports/comprehensive_report_*.txt
```

## Expected Results

### Stability Test Metrics

| Metric | Expected | Warning Threshold |
|--------|----------|-------------------|
| Crash Events | 0 | > 0 |
| Memory Usage | < 300MiB | > 500MiB |
| CPU Usage | < 50% | > 80% |
| Recovery Time | < 60s | > 60s |

### Pass Criteria

- All agents launch successfully
- No crash events during test duration
- Memory usage stable
- CPU usage within limits
- Recovery successful after simulated crash

## Troubleshooting

### Agent won't start

```bash
# Check prerequisites
isula images | grep scion-opencode

# Clean up and retry
isula rm -f workspace--coder-agent workspace--reviewer-agent workspace--tester-agent
rm -rf workspace/.scion workspace/.git
./test-multi-agent.sh
```

### High resource usage

```bash
# Check current usage
./test-resource-stress.sh --quick

# Check container limits
isula inspect workspace--coder-agent --format '{{.HostConfig.Memory}}'
```

### Crash during test

```bash
# Check logs
isula logs workspace--coder-agent
cat workspace/long-running-logs/agents/coder-agent/log_*.txt

# Run recovery test
./test-crash-recovery.sh
```

### Clean up all test artifacts

```bash
# Stop and remove containers
isula rm -f $(isula ps -a -q --filter name=workspace--)

# Clean workspace
rm -rf workspace/.scion workspace/.git
rm -rf workspace/results workspace/long-running-logs
rm -rf workspace/stress-test-logs workspace/test-reports

# Reinitialize
./test-multi-agent.sh
```

## Test Reports

Reports are saved in `workspace/test-reports/`:

```
test-reports/
├── comprehensive_report_20260420_120000.txt
├── comprehensive_report_20260420_130000.txt
└── ...
```

Each report contains:
- Environment check results
- Agent launch status
- Stability monitoring logs
- Resource usage snapshots
- Crash recovery results
- Pass/fail summary

## Advanced Usage

### Custom Task Configuration

Edit `tasks/*.txt` to customize agent tasks:

```bash
# Edit coder task
vim tasks/coder-agent.txt

# The task file is loaded when agents start
```

### Background Test Execution

```bash
# Run in background
nohup ./test-long-running.sh --standard > test_output.log 2>&1 &

# Monitor progress
tail -f test_output.log
tail -f workspace/long-running-logs/test_summary.txt
```

### Integration with CI/CD

```bash
# Exit codes for CI
./test-comprehensive.sh --quick
if [ $? -eq 0 ]; then
    echo "Tests passed"
else
    echo "Tests failed"
    exit 1
fi
```

## API Configuration

API key is configured in `harness-configs/opencode/config.yaml`:

```yaml
env:
  OPENAI_API_KEY: sk-05f44bfa0ba94367bb58c714e5729566
  OPENAI_BASE_URL: https://api.deepseek.com
```