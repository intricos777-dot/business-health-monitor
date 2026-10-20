#!/usr/bin/env bash
# Watermark: Living_Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Copyright (c) 2026 Living Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Licensed under Living Sin Proprietary License (LSPL-1.0)
# See LICENSE file for details.
#
# MASTER HEALER — launches and monitors ALL self-healing watchdogs
# Generates a consolidated health report.
# Usage: master_healer.sh [--once] [--report-only]
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WATCHDOG_DIR="${SCRIPT_DIR}"
LOG_DIR="$HOME/.local/share/watchdog"
MASTER_LOG="${LOG_DIR}/master_healer.log"
REPORT_FILE="${LOG_DIR}/master_health_report.json"
[[ ! -d "$LOG_DIR" ]] && mkdir -p "$LOG_DIR" 2>/dev/null || true
CHECK_INTERVAL=60
ONCE=false
REPORT_ONLY=false

for arg in "$@"; do
  case "$arg" in
    --once) ONCE=true ;;
    --report-only) REPORT_ONLY=true ;;
  esac
done

# ---- all watchdogs ----
declare -a WATCHDOGS=(
  "faucet_watchdog.sh:bch-faucet.service:3401"
  "crypto_watchdog.sh:crypto-bot.service:4123"
  "himalaya_watchdog.sh:himalaya-bot.service:0"
  "faucet_daemon_watchdog.sh:faucet-daemon.service:0"
  "bhm_watchdog.sh:business-health.timer:0"
)

log() {
  local level="$1"; shift
  local msg="$*"
  local ts
  ts=$(date '+%Y-%m-%d %H:%M:%S')
  echo "[${ts}] [${level}] ${msg}" | tee -a "${MASTER_LOG}"
  logger -t "watchdog-master" -p "daemon.${level}" "${msg}"
}

get_service_state() {
  local service="$1"
  systemctl --user is-active "$service" 2>/dev/null || echo "unknown"
}

get_service_failed() {
  local service="$1"
  if systemctl --user is-failed "$service" 2>/dev/null; then
    echo "true"
  else
    echo "false"
  fi
}

get_service_restarts() {
  local service="$1"
  systemctl --user show "$service" -p NRestarts 2>/dev/null | cut -d= -f2 || echo "0"
}

run_single_watchdog() {
  local script="$1"
  local script_path="${WATCHDOG_DIR}/${script}"
  if [[ ! -x "$script_path" ]]; then
    log "ERROR" "Watchdog script not executable: ${script_path}"
    return 1
  fi
  log "INFO" "Running single-shot: ${script}"
  if "$script_path" --once 2>&1 | tee -a "${MASTER_LOG}"; then
    log "INFO" "${script} completed successfully"
    return 0
  else
    log "ERROR" "${script} exited with error"
    return 1
  fi
}

generate_report() {
  log "INFO" "Generating consolidated health report..."
  local report_ts
  report_ts=$(date '+%Y-%m-%d %H:%M:%S')
  local report_dir
  report_dir=$(dirname "$REPORT_FILE")
  mkdir -p "$report_dir" 2>/dev/null || true

  cat > "$REPORT_FILE" <<REPORT_EOF
{
  "timestamp": "${report_ts}",
  "watchdogs": [
REPORT_EOF

  local first=true
  for entry in "${WATCHDOGS[@]}"; do
    IFS=':' read -r script service port <<< "$entry"
    local state
    state=$(get_service_state "$service")
    local failed
    failed=$(get_service_failed "$service")
    local restarts
    restarts=$(get_service_restarts "$service")

    # Run the single-shot watchdog to get its own assessment
    local watchdog_status="unknown"
    if "$WATCHDOG_DIR/${script}" --once > /dev/null 2>&1; then
      watchdog_status="healthy"
    else
      watchdog_status="unhealthy"
    fi

    if $first; then
      first=false
    else
      echo "," >> "$REPORT_FILE"
    fi

    cat >> "$REPORT_FILE" <<ENTRY_EOF
    {
      "service": "${service}",
      "watchdog_script": "${script}",
      "port": ${port},
      "systemd_state": "${state}",
      "systemd_failed": ${failed},
      "restart_count": ${restarts},
      "watchdog_assessment": "${watchdog_status}"
    }
ENTRY_EOF
  done

  cat >> "$REPORT_FILE" <<REPORT_EOF

  ]
}
REPORT_EOF

  log "INFO" "Health report written to ${REPORT_FILE}"
  # Also print a summary
  echo ""
  echo "===== BUSINESS HEALTH REPORT (${report_ts}) ====="
  for entry in "${WATCHDOGS[@]}"; do
    IFS=':' read -r script service port <<< "$entry"
    local state
    state=$(get_service_state "$service")
    local wd_status="UNKNOWN"
    if "$WATCHDOG_DIR/${script}" --once > /dev/null 2>&1; then
      wd_status="OK"
    else
      wd_status="FAIL"
    fi
    printf "  %-30s systemd=%-10s watchdog=%-6s\n" "$service" "$state" "$wd_status"
  done
  echo "=============================================="
  echo ""
}

launch_watchdog_daemons() {
  log "INFO" "Launching individual watchdog processes..."
  for entry in "${WATCHDOGS[@]}"; do
    IFS=':' read -r script _ <<< "$entry"
    local script_path="${WATCHDOG_DIR}/${script}"
    if [[ ! -x "$script_path" ]]; then
      log "ERROR" "Not executable: ${script_path} — skipping"
      continue
    fi
    log "INFO" "Starting ${script} in background..."
    "$script_path" &
    local pid=$!
    log "INFO" "${script} launched with PID ${pid}"
  done
  log "INFO" "All watchdogs launched"
}

monitor_watchdogs() {
  log "INFO" "Monitoring watchdog processes (interval=${CHECK_INTERVAL}s)"
  trap 'log "INFO" "Received SIGTERM — shutting down monitor"; exit 0' SIGTERM SIGINT

  while true; do
    for entry in "${WATCHDOGS[@]}"; do
      IFS=':' read -r script _ <<< "$entry"
      local script_path="${WATCHDOG_DIR}/${script}"
      if [[ ! -x "$script_path" ]]; then
        continue
      fi
      # Check if the script is still running (by name)
      if pgrep -f "$script_path" > /dev/null 2>&1; then
        log "DEBUG" "${script} is running"
      else
        log "WARN" "${script} is NOT running — restarting..."
        "$script_path" &
        log "INFO" "${script} restarted"
      fi
    done
    sleep "$CHECK_INTERVAL"
  done
}

# ---- main ----
mkdir -p "${LOG_DIR}" 2>/dev/null || true
touch "${MASTER_LOG}" 2>/dev/null || true

log "INFO" "===== MASTER HEALER STARTED ====="

if $REPORT_ONLY; then
  generate_report
  exit 0
fi

if $ONCE; then
  # Run all watchdogs once and generate report
  for entry in "${WATCHDOGS[@]}"; do
    IFS=':' read -r script _ <<< "$entry"
    run_single_watchdog "$script"
  done
  generate_report
  log "INFO" "===== MASTER HEALER SINGLE-RUN COMPLETE ====="
  exit 0
fi

# Continuous mode: launch daemons then monitor
launch_watchdog_daemons
generate_report
monitor_watchdogs
