#!/usr/bin/env bash
# Watermark: Living_Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Copyright (c) 2026 Living Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Licensed under Living Sin Proprietary License (LSPL-1.0)
# See LICENSE file for details.
#
# BHM SELF-WATCHDOG — monitors the Business Health Monitor itself
# Usage: bhm_watchdog.sh [--once]
#
set -euo pipefail

# The unit that must stay alive is the TIMER, not the service. business-health
# is Type=oneshot, so the service is legitimately inactive between runs — a
# watchdog that watched it would restart it every interval forever. When the
# timer is unhealthy we run the scan once, by hand, instead.
SERVICE="business-health.service"
TIMER="business-health.timer"
# Resolve from the script's own location: this used to be a hardcoded
# /home/livings/... path, which meant the watchdog watched a directory that does
# not exist on any other account.
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The monitor reads its config from ~/.config/business-health/config.json
# (business_health_monitor.py:28), not from a config/ dir inside the repo. This
# pointed at <repo>/config, which does not exist, so the watchdog warned about
# a missing config on every single run. No config.json is present on this host
# either; the monitor falls back to defaults, which is why it runs fine.
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/business-health"
LOG_DIR="$HOME/.local/share/watchdog"
LOG_FILE="${LOG_DIR}/bhm_watchdog.log"
[[ ! -d "$LOG_DIR" ]] && mkdir -p "$LOG_DIR" 2>/dev/null || true
CHECK_INTERVAL=60
ONCE=false

for arg in "$@"; do
  case "$arg" in
    --once) ONCE=true ;;
  esac
done

log() {
  local level="$1"; shift
  local msg="$*"
  local ts
  ts=$(date '+%Y-%m-%d %H:%M:%S')
  echo "[${ts}] [${level}] ${msg}" | tee -a "$LOG_FILE"
  logger -t "watchdog-bhm" -p "daemon.${level}" "${msg}"
}

check_dependencies() {
  local failed=0

  # Check that required tools are available.
  # jq was previously listed here but is never invoked by this script, so its
  # absence logged an ERROR every 60s forever (80 lines this boot) while the
  # watchdog worked fine. It is a real dependency of
  # lin-antimalware-tools/scripts/generate-freedom-keys.sh, not of this one.
  for cmd in systemctl curl stat find grep; do
    if ! command -v "$cmd" &>/dev/null; then
      log "ERROR" "Required command '${cmd}' not found in PATH"
      failed=$((failed + 1))
    fi
  done

  # Check config directory
  if [[ ! -d "$CONFIG_DIR" ]]; then
    log "WARN" "Config directory ${CONFIG_DIR} does not exist"
    failed=$((failed + 1))
  else
    log "INFO" "Config directory ${CONFIG_DIR} exists"
  fi

  # Check self directory
  if [[ ! -d "$SELF_DIR" ]]; then
    log "ERROR" "BHM directory ${SELF_DIR} does not exist"
    failed=$((failed + 1))
  fi

  if [[ $failed -gt 0 ]]; then
    log "WARN" "${failed} dependency issue(s) found"
    return 1
  fi
  log "INFO" "All dependencies OK"
  return 0
}

check_config_files() {
  local config_files=(
    "${CONFIG_DIR}/config.json"
  )
  local found_config=0
  for cf in "${config_files[@]}"; do
    if [[ -f "$cf" ]]; then
      log "INFO" "Config file ${cf} found"
      found_config=1
      if [[ ! -s "$cf" ]]; then
        log "WARN" "Config file ${cf} is empty"
      fi
    fi
  done
  if [[ $found_config -eq 0 ]]; then
    log "WARN" "No config files found in ${CONFIG_DIR} — BHM may not function"
    return 1
  fi
  return 0
}

heal() {
  log "WARN" "Self-health check FAILED — attempting self-heal"

  check_dependencies || true

  if ! check_config_files; then
    log "WARN" "Config files missing — verify BHM configuration"
  fi

  # Re-enable the timer if it got disabled, then run one scan by hand.
  if ! systemctl --user is-enabled --quiet "$TIMER" 2>/dev/null; then
    log "WARN" "${TIMER} is not enabled — enabling it"
    systemctl --user enable "$TIMER" 2>&1 | tee -a "$LOG_FILE" || true
  fi

  log "INFO" "Timer is armed — running one scan now (${SERVICE})"
  if systemctl --user start "$SERVICE" 2>&1 | tee -a "$LOG_FILE"; then
    log "INFO" "Scan run issued for ${SERVICE}"
    return 0
  else
    log "ERROR" "Failed to run ${SERVICE}"
    return 1
  fi
}

run_once() {
  log "INFO" "=== SINGLE-RUN MODE (BHM SELF) ==="

  local timer_state
  timer_state=$(systemctl --user is-active "$TIMER" 2>/dev/null || echo "inactive")
  log "INFO" "BHM timer state: ${timer_state}"

  check_dependencies || true
  check_config_files || true

  if [[ "$timer_state" == "active" ]]; then
    log "INFO" "BHM timer is armed — self-check passed"
  else
    log "WARN" "BHM timer not armed — healing..."
    heal
  fi

  log "INFO" "=== SINGLE-RUN COMPLETE ==="
}

run_loop() {
  log "INFO" "BHM self-watchdog started (interval=${CHECK_INTERVAL}s)"
  trap 'log "INFO" "Received SIGTERM — exiting"; exit 0' SIGTERM SIGINT

  while true; do
    local timer_state
    timer_state=$(systemctl --user is-active "$TIMER" 2>/dev/null || echo "inactive")

    if [[ "$timer_state" != "active" ]]; then
      log "WARN" "BHM timer state: ${timer_state} — healing..."
      heal
    else
      check_dependencies || true
      check_config_files || true
      log "DEBUG" "BHM self-check OK"
    fi

    sleep "$CHECK_INTERVAL"
  done
}

mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
touch "$LOG_FILE" 2>/dev/null || true

if $ONCE; then
  run_once
else
  run_loop
fi
