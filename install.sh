#!/bin/bash
# Install business-health-monitor

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="$HOME/.local/bin"

echo "Installing business-health-monitor..."

# Create install directory
mkdir -p "$INSTALL_DIR"

# Create wrapper script
cat > "$INSTALL_DIR/business-health" << 'EOF'
#!/bin/bash
exec python3 "$HOME/Projects/security/business-health-monitor/business_health_monitor.py" "$@"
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
echo "  business-health --cron          # Silent run for cron"
echo ""
echo "Setting up daily cron job..."
# Add daily cron job at 7 AM
(crontab -l 2>/dev/null | grep -v "business-health"; echo "0 7 * * * $HOME/.local/bin/business-health --cron") | crontab -
echo "✅ Cron job installed (daily at 7:00 AM)"
echo ""
echo "Run your first scan:"
echo "  business-health --scan"
