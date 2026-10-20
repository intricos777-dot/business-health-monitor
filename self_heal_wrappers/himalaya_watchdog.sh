#!/usr/bin/env bash
# Watermark: Living_Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Copyright (c) 2026 Living Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Licensed under Living Sin Proprietary License (LSPL-1.0)
# See LICENSE file for details.
#
# HIMALAYA BOT WATCHDOG — watches himalaya-bot.service (email agent)
# Usage: himalaya_watchdog.sh [--once]
#
set -euo pipefail

SERVICE="himalaya-bot.service"
LOG_DIR="$HOME/.local/share/watchdog"
LOG_FILE="${LOG_DIR}/himalaya_watchdog.log"
[[ ! -d "$LOG_DIR" ]] && mkdir -p "$LOG_DIR" 2>/dev/null || true
BOT_DIR="$HOME/Projects/himalaya-bot"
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
  logger -t "watchdog-himalaya" -p "daemon.${level}" "${msg}"
}

check_process() {
  if systemctl is-active --quiet "$SERVICE"; then
    return 0
  else
    return 1
  fi
}

check_log_tail() {
  local recent
  recent=$(journalctl -u "$SERVICE" --since "5 minutes ago" --no-pager -n 50 2>/dev/null || echo "")
  if [[ -z "$recent" ]]; then
    log "WARN" "No journal entries in last 5 minutes — service may be stuck"
    return 1
  fi
  if echo "$recent" | grep -qiE "error|fatal|panic|failed|connection refused" 2>/dev/null; then
    log "WARN" "Error patterns found in recent logs"
    echo "$recent" | grep -iE "error|fatal|panic|failed" | tail -5 | tee -a "$LOG_FILE" || true
    return 1
  fi
  log "DEBUG" "Recent logs look clean"
  return 0
}

check_imap_connectivity() {
  local imap_hosts=("imap.gmail.com:993" "imap.mail.goo.gl:993")
  for host_port in "${imap_hosts[@]}"; do
    local host="${host_port%%:*}"
    local port="${host_port##*:}"
    if timeout 5 bash -c "echo > /dev/tcp/${host}/${port}" 2>/dev/null; then
      log "DEBUG" "IMAP ${host}:${port} reachable"
      return 0
    else
      log "WARN" "IMAP ${host}:${port} NOT reachable"
    fi
  done
  log "WARN" "No IMAP hosts reachable — check network/credentials"
  return 1
}

rotate_logs() {
  local max_age_days=7
  local rotated=0
  if [[ -f "$LOG_FILE" ]]; then
    local size
    size=$(stat -c%s "$LOG_FILE" 2>/dev/null || echo 0)
    if [[ "$size" -gt 10485760 ]]; then  # >10MB
      log "INFO" "Rotating watchdog log (size: ${size}B)"
      mv "$LOG_FILE" "${LOG_FILE}.old" 2>/dev/null || true
      touch "$LOG_FILE"
      rotated=$((rotated + 1))
    fi
  fi
  find "$LOG_DIR" -name "himalaya_watchdog.log.*" -mtime "+${max_age_days}" -delete 2>/dev/null || true
  if [[ $rotated -gt 0 ]]; then
    log "INFO" "Log rotation complete"
  fi
}

heal() {
  log "WARN" "Health check FAILED for ${SERVICE} — initiating self-heal"
  check_imap_connectivity || true
  log "INFO" "Restarting ${SERVICE}..."
  if systemctl --user restart "$SERVICE" 2>&1 | tee -a "$LOG_FILE"; then
    log "INFO" "Restart issued for ${SERVICE}"
    local waited=0
    while [[ $waited -lt 30 ]]; do
      sleep 2
      waited=$((waited + 2))
      if systemctl --user is-active --quiet "$SERVICE"; then
        log "INFO" "${SERVICE} active after ${waited}s — heal OK"
        rotate_logs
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
  if [[ "$svc_state" == "active" ]]; then
    if check_log_tail; then
      log "INFO" "Process and logs OK"
    else
      log "WARN" "Active but log check flagged — healing..."
      heal
    fi
  else
    log "WARN" "Service not active — healing..."
    heal
  fi
  rotate_logs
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
      if ! check_log_tail; then
        log "WARN" "Log check failed — healing..."
        heal
      else
        log "DEBUG" "OK"
      fi
    fi
    rotate_logs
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
