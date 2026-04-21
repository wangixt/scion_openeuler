#!/bin/bash
# Quick test script for multi-agent collaboration
# Runs a simple parallel test with all three agents

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=== Multi-Agent Quick Test ==="
echo ""
echo "This will launch 3 agents simultaneously:"
echo "  - coder-agent: Implement new functions"
echo "  - reviewer-agent: Review code quality"
echo "  - tester-agent: Write tests"
echo ""

read -p "Continue? [y/N]: " confirm
if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
    echo "Aborted."
    exit 0
fi

# Run non-interactive test
"$SCRIPT_DIR/test-multi-agent.sh" --non-interactive