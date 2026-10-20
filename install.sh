#!/bin/bash
# Watermark: Living_Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Copyright (c) 2026 Living Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Licensed under Living Sin Proprietary License (LSPL-1.0)
# See LICENSE file for details.
# Install business-health-monitor

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="$HOME/.local/bin"

echo "Installing business-health-monitor..."

# Create install directory
mkdir -p "$INSTALL_DIR"

# Create wrapper script.
# The path is resolved from this script's own location so the install works
# regardless of where the repo is checked out. Previously hardcoded to
# $HOME/Projects/security/business-health-monitor, which does not exist on
# this machine and caused the wrapper to fail on first run.
cat > "$INSTALL_DIR/business-health" << EOF
#!/bin/bash
exec python3 "$SCRIPT_DIR/business_health_monitor.py" "\$@"
EOF

chmod +x "$INSTALL_DIR/business-health"

# Create config directory
mkdir -p "$HOME/.config/business-health"
mkdir -p "$HOME/.local/share/business-health/logs"
mkdir -p "$HOME/.local/share/business-health/reports"

echo "✅ business-health installed to $INSTALL_DIR/business-health"
echo ""
echo "Commands:"
echo "  business-health --scan          # Full scan"
echo "  business-health --heal          # Scan + auto-heal"
echo "  business-health --status        # Health dashboard"
echo "  business-health --report        # Generate HTML report"
echo "  business-health --cron          # Silent run for scheduler"
echo ""

# Schedule via a systemd USER timer, not cron.
# cron is not installed on this system (no cronie/crond), so the previous
# crontab line silently failed and the daily job would never have run.
if command -v systemctl >/dev/null 2>&1; then
    UNIT_DIR="$HOME/.config/systemd/user"
    mkdir -p "$UNIT_DIR"
    cp "$SCRIPT_DIR/systemd/business-health.service" "$UNIT_DIR/"
    cp "$SCRIPT_DIR/systemd/business-health.timer" "$UNIT_DIR/"
    systemctl --user daemon-reload
    systemctl --user enable --now business-health.timer
    echo "✅ systemd user timer installed (daily at 07:00)"
    echo "   status: systemctl --user list-timers business-health.timer"
else
    echo "⚠️  systemctl not found — timer NOT installed."
    echo "   Run manually:  business-health --cron"
fi
echo ""
echo "Run your first scan:"
echo "  business-health --scan"
