#!/usr/bin/env bash
# Watermark: Living_Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Copyright (c) 2026 Living Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Licensed under Living Sin Proprietary License (LSPL-1.0)
# See LICENSE file for details.
#
# CRYPTO BOT WATCHDOG — watches crypto-bot.service (port 4141)
# Usage: crypto_watchdog.sh [--once]
#
set -euo pipefail

SERVICE="crypto-bot.service"
PORT=4123
HEALTH_URL="http://localhost:${PORT}/"
LOG_DIR="$HOME/.local/share/watchdog"
LOG_FILE="${LOG_DIR}/crypto_watchdog.log"
[[ ! -d "$LOG_DIR" ]] && mkdir -p "$LOG_DIR" 2>/dev/null || true
CHECK_INTERVAL=30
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
  logger -t "watchdog-crypto" -p "daemon.${level}" "${msg}"
}

check_disk_space() {
  local usage
  usage=$(df -h / | awk 'NR==2 {print $5}' | tr -d '%')
  if [[ -z "$usage" ]]; then
    log "WARN" "Could not determine disk usage"
    return 0
  fi
  if [[ "$usage" -gt 95 ]]; then
    log "WARN" "Disk usage at ${usage}% — above 95% threshold"
    return 1
  elif [[ "$usage" -gt 80 ]]; then
    log "WARN" "Disk usage at ${usage}% — above 80% threshold"
    return 0
  else
    log "DEBUG" "Disk usage OK: ${usage}%"
    return 0
  fi
}

check_env_keys() {
  # Locate .env — could be in various places
  local env_files=(
    "$HOME/.env"
    "$HOME/.env.crypto"
    "$HOME/crypto-bot/.env"
    "$HOME/crypto-bot/.env.production"
  )
  local found=0
  for ef in "${env_files[@]}"; do
    if [[ -f "$ef" && -s "$ef" ]]; then
      found=1
      # Check a few likely key names are present and non-empty (without revealing values)
      local key_count=0
      for pat in "API_KEY" "API_SECRET" "PRIVATE_KEY" "WALLET" "RPC_URL"; do
        if grep -qE "^${pat}=" "$ef" 2>/dev/null; then
          key_count=$((key_count + 1))
        fi
      done
      log "INFO" "Found env file ${ef} with ${key_count} likely credential keys"
      break
    fi
  done
  if [[ $found -eq 0 ]]; then
    log "WARN" "No non-empty .env found in common locations — API keys may be missing"
    return 1
  fi
  return 0
}

health_check() {
  if curl -sf --max-time 10 "$HEALTH_URL" > /dev/null 2>&1; then
    return 0
  else
    # Try alternative /healthz
    if curl -sf --max-time 5 "http://localhost:${PORT}/healthz" > /dev/null 2>&1; then
      return 0
    fi
    return 1
  fi
}

heal() {
  log "WARN" "Health check FAILED for ${SERVICE} — initiating self-heal"

  check_disk_space || true  # warn but don't block heal

  if ! check_env_keys; then
    log "WARN" "Env key check flagged — verify API keys manually before expecting full recovery"
  fi

  log "INFO" "Restarting ${SERVICE}..."
  if systemctl --user restart "$SERVICE" 2>&1 | tee -a "$LOG_FILE"; then
    log "INFO" "Restart issued for ${SERVICE}"
    local waited=0
    while [[ $waited -lt 30 ]]; do
      sleep 2
      waited=$((waited + 2))
      if systemctl --user is-active --quiet "$SERVICE"; then
        log "INFO" "${SERVICE} active after ${waited}s — heal OK"
        return 0
      fi
    done
    log "ERROR" "${SERVICE} did not become active within 30s"
    return 1
  else
    log "ERROR" "Failed to restart ${SERVICE}"
    return 1
  fi
}

run_once() {
  log "INFO" "=== SINGLE-RUN MODE ==="
  local svc_state
  svc_state=$(systemctl --user is-active "$SERVICE" 2>/dev/null || echo "inactive")
  log "INFO" "Service state: ${svc_state}"

  check_disk_space || true

  if [[ "$svc_state" == "active" ]]; then
    if health_check; then
      log "INFO" "Health check PASSED"
    else
      log "WARN" "Active but unhealthy — healing..."
      heal
    fi
  else
    log "WARN" "Service not active — healing..."
    heal
  fi
  log "INFO" "=== SINGLE-RUN COMPLETE ==="
}

run_loop() {
  log "INFO" "Watchdog started for ${SERVICE} (interval=${CHECK_INTERVAL}s)"
  trap 'log "INFO" "Received SIGTERM — exiting"; exit 0' SIGTERM SIGINT

  while true; do
    local svc_state
    svc_state=$(systemctl --user is-active "$SERVICE" 2>/dev/null || echo "inactive")

    if [[ "$svc_state" != "active" ]]; then
      log "WARN" "Service state: ${svc_state} — healing..."
      heal
    else
      if ! health_check; then
        log "WARN" "Health check failed — healing..."
        heal
      else
        log "DEBUG" "OK"
      fi
    fi

    check_disk_space || true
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
