#!/usr/bin/env bash
# Watermark: Living_Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Copyright (c) 2026 Living Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Licensed under Living Sin Proprietary License (LSPL-1.0)
# See LICENSE file for details.
#
# FAUCET DAEMON WATCHDOG — watches faucet-daemon.service (crash-looping)
# Validates WorkingDirectory and EnvironmentFile paths; fixes if broken.
# Usage: faucet_daemon_watchdog.sh [--once]
#
set -euo pipefail

SERVICE="faucet-daemon.service"
LOG_DIR="$HOME/.local/share/watchdog"
LOG_FILE="${LOG_DIR}/faucet_daemon_watchdog.log"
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
  logger -t "watchdog-faucet-daemon" -p "daemon.${level}" "${msg}"
}

get_unit_file() {
  systemctl --user show "$SERVICE" -p FragmentPath 2>/dev/null | cut -d= -f2
}

validate_working_directory() {
  local unit_file="$1"
  local wd
  wd=$(systemctl --user show "$SERVICE" -p WorkingDirectory 2>/dev/null | cut -d= -f2)
  if [[ -z "$wd" || "$wd" == "/" ]]; then
    log "WARN" "WorkingDirectory is empty or root — this may cause startup failures"
    return 1
  fi
  if [[ ! -d "$wd" ]]; then
    log "ERROR" "WorkingDirectory '${wd}' does NOT exist on disk"
    return 1
  fi
  log "INFO" "WorkingDirectory '${wd}' verified"
  return 0
}

validate_environment_file() {
  local unit_file="$1"
  local env_files
  env_files=$(systemctl --user show "$SERVICE" -p EnvironmentFile 2>/dev/null | cut -d= -f2-)
  if [[ -z "$env_files" ]]; then
    log "WARN" "No EnvironmentFile configured for ${SERVICE}"
    return 1
  fi
  # EnvironmentFile can be prefixed with '-' for optional
  local missing=0
  IFS=' ' read -ra FILES <<< "$env_files"
  for ef in "${FILES[@]}"; do
    # Strip optional prefix
    local path="${ef#-}"
    path="${path# }"
    if [[ ! -f "$path" ]]; then
      log "ERROR" "EnvironmentFile '${path}' does NOT exist"
      missing=$((missing + 1))
    elif [[ ! -s "$path" ]]; then
      log "WARN" "EnvironmentFile '${path}' exists but is empty"
    else
      log "INFO" "EnvironmentFile '${path}' verified (non-empty)"
    fi
  done
  if [[ $missing -gt 0 ]]; then
    return 1
  fi
  return 0
}

fix_broken_patches() {
  # NEVER modify config files or credentials.
  # Only fix path references if they point to non-existent directories.
  # This is a safety net: if WorkingDirectory is garbage, flag it.
  local unit_file
  unit_file=$(get_unit_file)
  if [[ -z "$unit_file" || ! -f "$unit_file" ]]; then
    log "ERROR" "Cannot locate unit file for ${SERVICE} — cannot auto-fix paths"
    return 1
  fi

  local fixed=0

  # Check WorkingDirectory
  local wd
  wd=$(systemctl --user show "$SERVICE" -p WorkingDirectory 2>/dev/null | cut -d= -f2)
  if [[ -n "$wd" && "$wd" != "/" && "$wd" != "" ]]; then
    if [[ ! -d "$wd" ]]; then
      log "ERROR" "WorkingDirectory '${wd}' missing — manual fix required (do NOT guess path)"
      # We do NOT create directories or modify unit files — that's outside our mandate
      return 1
    fi
  fi

  # Check EnvironmentFile paths
  local env_files
  env_files=$(systemctl --user show "$SERVICE" -p EnvironmentFile 2>/dev/null | cut -d= -f2-)
  if [[ -n "$env_files" ]]; then
    IFS=' ' read -ra FILES <<< "$env_files"
    for ef in "${FILES[@]}"; do
      local path="${ef#-}"
      path="${path# }"
      if [[ -n "$path" && ! -f "$path" ]]; then
        log "ERROR" "EnvironmentFile '${path}' missing — manual fix required"
        fixed=$((fixed + 1))
      fi
    done
  fi

  if [[ $fixed -eq 0 ]]; then
    log "INFO" "All path references valid — no fixes needed"
    return 0
  else
    log "ERROR" "${fixed} broken path reference(s) found — manual intervention required"
    return 1
  fi
}

count_restarts() {
  local count
  count=$(systemctl --user show "$SERVICE" -p NRestarts 2>/dev/null | cut -d= -f2)
  echo "${count:-0}"
}

heal() {
  log "WARN" "Health check FAILED for ${SERVICE} — initiating self-heal"

  # First validate paths
  if ! fix_broken_patches; then
    log "ERROR" "Path validation failed — heal aborted. Fix paths manually first."
    return 1
  fi

  log "INFO" "Restarting ${SERVICE}..."
  if systemctl --user restart "$SERVICE" 2>&1 | tee -a "$LOG_FILE"; then
    log "INFO" "Restart issued for ${SERVICE}"
    local waited=0
    while [[ $waited -lt 45 ]]; do
      sleep 2
      waited=$((waited + 2))
      if systemctl --user is-active --quiet "$SERVICE"; then
        local restarts
        restarts=$(count_restarts)
        log "INFO" "${SERVICE} active after ${waited}s (total restarts: ${restarts}) — heal OK"
        return 0
      fi
    done
    log "ERROR" "${SERVICE} did not become active within 45s — may still be crash-looping"
    return 1
  else
    log "ERROR" "Failed to restart ${SERVICE}"
    return 1
  fi
}

run_once() {
  log "INFO" "=== SINGLE-RUN MODE ==="

  local restarts
  restarts=$(count_restarts)
  log "INFO" "Service restart count: ${restarts}"

  local svc_state
  svc_state=$(systemctl --user is-active "$SERVICE" 2>/dev/null || echo "inactive")
  log "INFO" "Service state: ${svc_state}"

  # Always validate paths even if service is active
  fix_broken_patches || true

  if [[ "$svc_state" == "active" ]]; then
    log "INFO" "Service is active — path validation done above"
  else
    log "WARN" "Service not active — attempting heal..."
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
    local restarts
    restarts=$(count_restarts)

    if [[ "$svc_state" != "active" ]]; then
      log "WARN" "Service state: ${svc_state} (restarts: ${restarts}) — healing..."
      heal
    else
      # Even if active, check if restart count jumped (crash-loop indicator)
      log "DEBUG" "Service active (restarts: ${restarts})"
    fi

    # Always validate paths periodically
    fix_broken_patches || true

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
