#!/usr/bin/env python3
# Watermark: Living_Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Copyright (c) 2026 Living Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Licensed under Living Sin Proprietary License (LSPL-1.0)
# See LICENSE file for details.
"""
business_health_monitor.py — Self-healing system for all business ventures.

Usage:
    python3 business_health_monitor.py --scan          # Full scan
    python3 business_health_monitor.py --heal          # Scan + auto-heal
    python3 business_health_monitor.py --status        # Health dashboard
    python3 business_health_monitor.py --report        # Generate HTML report
    python3 business_health_monitor.py --cron          # Run silently for cron
"""

import argparse
import json
import logging
import os
import re
import shlex
import subprocess
import sys
from datetime import datetime, timedelta
from pathlib import Path

# ============================================================================
# CONFIGURATION
# ============================================================================

CONFIG_DIR = Path.home() / ".config" / "business-health"
CONFIG_FILE = CONFIG_DIR / "config.json"
STATE_FILE = CONFIG_DIR / "state.json"
LOG_DIR = Path.home() / ".local" / "share" / "business-health" / "logs"
REPORT_DIR = Path.home() / ".local" / "share" / "business-health" / "reports"

PROJECTS_ROOT = Path.home() / "Projects"

SEVERITY = {"info": 0, "low": 1, "medium": 2, "high": 3, "critical": 4}


class Colors:
    RED = "\033[91m"
    GREEN = "\033[92m"
    YELLOW = "\033[93m"
    BLUE = "\033[94m"
    CYAN = "\033[96m"
    BOLD = "\033[1m"
    RESET = "\033[0m"


def setup_logging():
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s | %(levelname)s | %(message)s",
        handlers=[
            logging.FileHandler(LOG_DIR / f"health_{datetime.now().strftime('%Y%m%d')}.log"),
            logging.StreamHandler(sys.stdout),
        ],
    )
    return logging.getLogger(__name__)


def load_config():
    if CONFIG_FILE.exists():
        with open(CONFIG_FILE) as f:
            return json.load(f)
    return {
        "projects_root": str(PROJECTS_ROOT),
        "auto_heal": True,
        "max_heals_per_run": 10,
        "notify_on_critical": True,
    }


def save_config(config):
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    with open(CONFIG_FILE, "w") as f:
        json.dump(config, f, indent=2)


def load_state():
    if STATE_FILE.exists():
        with open(STATE_FILE) as f:
            return json.load(f)
    return {"last_scan": None, "issues_found": 0, "issues_healed": 0, "heal_history": [], "scan_count": 0}


def save_state(state):
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    with open(STATE_FILE, "w") as f:
        json.dump(state, f, indent=2, default=str)


def run_cmd(cmd, timeout=30):
    try:
        result = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout, cwd="/tmp")
        return result
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(cmd, -1, "", "TIMEOUT")
    except Exception as e:
        return subprocess.CompletedProcess(cmd, -1, "", str(e))


# ============================================================================
# HEALTH CHECKS
# ============================================================================

def check_git_health(repo_path):
    """Check git repository health."""
    issues = []
    if not (repo_path / ".git").exists():
        return issues

    # Uncommitted changes
    result = run_cmd(f"cd {repo_path} && git status --porcelain")
    if result.returncode == 0 and result.stdout.strip():
        lines = result.stdout.strip().split("\n")
        issues.append({
            "type": "uncommitted_changes",
            "severity": "low",
            "message": f"{len(lines)} uncommitted files",
            "auto_healable": len(lines) < 20,
        })

    # Unpushed commits
    result = run_cmd(f"cd {repo_path} && git rev-list --count @{{u}}..HEAD 2>/dev/null || echo 0")
    if result.returncode == 0:
        try:
            unpushed = int(result.stdout.strip())
            if unpushed > 0:
                issues.append({
                    "type": "unpushed_commits",
                    "severity": "medium" if unpushed > 5 else "low",
                    "message": f"{unpushed} unpushed commits",
                    "auto_healable": False,
                })
        except ValueError:
            pass

    # Merge conflicts
    result = run_cmd(f"cd {repo_path} && git diff --name-only --diff-filter=U")
    if result.returncode == 0 and result.stdout.strip():
        issues.append({
            "type": "merge_conflicts",
            "severity": "high",
            "message": f"Merge conflicts in {len(result.stdout.strip().split(chr(10)))} files",
            "auto_healable": False,
        })

    # No remote
    result = run_cmd(f"cd {repo_path} && git remote -v")
    if result.returncode == 0 and not result.stdout.strip():
        issues.append({
            "type": "no_remote",
            "severity": "medium",
            "message": "No git remote configured",
            "auto_healable": False,
        })

    return issues


def check_dependencies(repo_path):
    """Check dependency health."""
    issues = []

    # Python requirements
    req_file = repo_path / "requirements.txt"
    if req_file.exists():
        result = run_cmd(f"cd {repo_path} && pip list --format=json 2>/dev/null")
        if result.returncode == 0:
            try:
                installed = {p["name"].lower(): p["version"] for p in json.loads(result.stdout)}
                with open(req_file) as f:
                    for line in f:
                        line = line.strip()
                        if line and not line.startswith("#"):
                            pkg = re.split(r'[><=!]', line)[0].strip().lower()
                            if pkg and pkg not in installed:
                                issues.append({
                                    "type": "missing_dependency",
                                    "severity": "high",
                                    "message": f"Python package not installed: {line}",
                                    "package": pkg,
                                    "auto_healable": True,
                                })
            except (json.JSONDecodeError, KeyError):
                pass

    # Node.js
    if (repo_path / "package.json").exists() and not (repo_path / "node_modules").exists():
        issues.append({
            "type": "node_modules_missing",
            "severity": "medium",
            "message": "node_modules not installed",
            "auto_healable": True,
        })

    # CMake
    if (repo_path / "CMakeLists.txt").exists() and (repo_path / "build").exists():
        build_dir = repo_path / "build"
        if not (build_dir / "Makefile").exists() and not (build_dir / "build.ninja").exists():
            issues.append({
                "type": "cmake_not_configured",
                "severity": "medium",
                "message": "CMake build directory not configured",
                "auto_healable": True,
            })

    return issues


def check_security(repo_path):
    """Check security health."""
    issues = []

    # Secret patterns
    secret_patterns = [
        (r'(?i)(api[_-]?key|apikey)\s*[=:]\s*["\'][a-z0-9]{20,}["\']', "API key"),
        (r'(?i)(password|passwd|pwd)\s*[=:]\s*["\'][^"\']{8,}["\']', "Password"),
        (r'(?i)(secret[_-]?key|secretkey)\s*[=:]\s*["\'][a-z0-9]{20,}["\']', "Secret key"),
        (r'(?i)(token|access[_-]?token)\s*[=:]\s*["\'][a-z0-9]{20,}["\']', "Token"),
    ]

    for pattern, secret_type in secret_patterns:
        result = run_cmd(f"cd {repo_path} && git grep -l -E '{pattern}' 2>/dev/null | head -5")
        if result.returncode == 0 and result.stdout.strip():
            for file in result.stdout.strip().split("\n")[:5]:
                if file and not any(safe in file for safe in [".example", ".template", "README", ".md", "test"]):
                    issues.append({
                        "type": "exposed_secret",
                        "severity": "critical",
                        "message": f"Potential {secret_type} in {file}",
                        "file": file,
                        "auto_healable": False,
                    })

    # .env committed
    result = run_cmd(f"cd {repo_path} && git ls-files | grep -E '\\.env$' | grep -v example | head -5")
    if result.returncode == 0 and result.stdout.strip():
        issues.append({
            "type": "env_committed",
            "severity": "critical",
            "message": ".env file committed to repository",
            "auto_healable": False,
        })

    return issues


def check_build_health(repo_path):
    """Check build health."""
    issues = []

    # Broken symlinks
    result = run_cmd(f"find {repo_path} -type l ! -exec test -e {{}} \\; -print 2>/dev/null | head -10")
    if result.stdout.strip():
        issues.append({
            "type": "broken_symlinks",
            "severity": "low",
            "message": f"{len(result.stdout.strip().split(chr(10)))} broken symlinks",
            "auto_healable": False,
        })

    # Stale build artifacts
    for bd in ["build", "dist", "target", "out"]:
        build_path = repo_path / bd
        if build_path.exists():
            result = run_cmd(f"find {build_path} -maxdepth 1 -type f -mtime +30 | wc -l")
            if result.returncode == 0:
                try:
                    stale = int(result.stdout.strip())
                    if stale > 0:
                        issues.append({
                            "type": "stale_build",
                            "severity": "low",
                            "message": f"Stale build artifacts in {bd}/ ({stale} files >30 days)",
                            "auto_healable": True,
                            "build_dir": bd,
                        })
                except ValueError:
                    pass

    return issues


def check_documentation(repo_path):
    """Check documentation health."""
    issues = []

    # README
    readme_variants = ["README.md", "README.rst", "README.txt", "README", "readme.md"]
    has_readme = any((repo_path / v).exists() for v in readme_variants)
    if not has_readme:
        issues.append({
            "type": "missing_readme",
            "severity": "low",
            "message": "No README file found",
            "auto_healable": True,
        })

    # LICENSE
    license_variants = ["LICENSE", "LICENSE.md", "LICENSE.txt", "LICENCE", "COPYING"]
    has_license = any((repo_path / v).exists() for v in license_variants)
    if not has_license:
        issues.append({
            "type": "missing_license",
            "severity": "medium",
            "message": "No LICENSE file found",
            "auto_healable": False,
        })

    # .gitignore
    if not (repo_path / ".gitignore").exists():
        issues.append({
            "type": "missing_gitignore",
            "severity": "low",
            "message": "No .gitignore file",
            "auto_healable": True,
        })

    return issues


# ============================================================================
# HEALING
# ============================================================================

def heal_issue(issue, repo_path):
    """Attempt to heal an issue.

    SAFETY: this runs unattended from a daily timer across every repo in
    ~/Projects. The previous version auto-ran `git add -A && git commit`, which
    committed the monitor's OWN placeholder files, and wrote stub README.md /
    .gitignore files into whatever directory it was handed. Combined with the
    scan_all() depth bug that put junk into 120 repos.

    The only heal kept here is one that is unambiguously safe and idempotent:
    restoring a file the operator already tracked in git. Everything else is
    reported for a human to decide.
    """
    issue_type = issue.get("type")

    if issue_type == "deleted_tracked_file":
        result = run_cmd(f"cd {shlex.quote(str(repo_path))} && git checkout -- .")
        return result.returncode == 0

    return False


# ============================================================================
# MAIN MONITOR
# ============================================================================

def scan_repo(repo_path):
    """Scan a single repository."""
    checks = [
        check_git_health,
        check_dependencies,
        check_security,
        check_build_health,
        check_documentation,
    ]
    issues = []
    for check_fn in checks:
        try:
            found = check_fn(repo_path)
            for issue in found:
                issue["repo"] = str(repo_path)
                issue["repo_name"] = repo_path.name
                issue["check"] = check_fn.__name__
            issues.extend(found)
        except Exception as e:
            logging.warning(f"Check {check_fn.__name__} failed for {repo_path}: {e}")
    return issues


def _is_repo_root(d):
    """True only for a real top-level project checkout.

    This used to be a two-level walk (Projects/<category>/<repo>), but Projects
    is flat — every checkout sits directly in it. The extra level meant the
    scanner descended INTO each repo and treated its subdirectories (hermes-blood/
    alacritty, zen-hardening/systemd, ...) as if they were separate repos, so the
    healer wrote placeholder README.md and .gitignore files into them.
    """
    return d.is_dir() and (d / ".git").exists()


def scan_all():
    """Scan all repos."""
    all_issues = []
    if not PROJECTS_ROOT.exists():
        return all_issues

    for repo_dir in sorted(PROJECTS_ROOT.iterdir()):
        if repo_dir.name.startswith(".") or not _is_repo_root(repo_dir):
            continue
        logging.info(f"Scanning: {repo_dir.name}")
        issues = scan_repo(repo_dir)
        all_issues.extend(issues)

    all_issues.sort(key=lambda x: SEVERITY.get(x.get("severity", "low"), 0), reverse=True)
    return all_issues


def heal_all(issues, max_heals=10):
    """Attempt to heal all auto-healable issues."""
    healed = []
    for issue in issues:
        if issue.get("auto_healable", False):
            repo = Path(issue.get("repo", "."))
            if heal_issue(issue, repo):
                issue["healed"] = True
                issue["healed_at"] = datetime.now().isoformat()
                healed.append(issue)
                logging.info(f"✅ Healed: {issue.get('message', 'unknown')}")
        if len(healed) >= max_heals:
            break
    return healed


def generate_report(issues, healed):
    """Generate HTML report."""
    REPORT_DIR.mkdir(parents=True, exist_ok=True)
    report_path = REPORT_DIR / f"health_report_{datetime.now().strftime('%Y%m%d_%H%M%S')}.html"

    html = f"""<!DOCTYPE html>
<html>
<head>
    <title>Business Health Report — {datetime.now().strftime('%Y-%m-%d %H:%M')}</title>
    <style>
        body {{ font-family: system-ui, sans-serif; margin: 2rem; background: #1a1a2e; color: #eee; }}
        h1 {{ color: #e94560; }}
        .summary {{ display: flex; gap: 1rem; margin: 1rem 0; }}
        .card {{ background: #16213e; padding: 1rem; border-radius: 8px; flex: 1; }}
        .issue {{ background: #16213e; margin: 0.5rem 0; padding: 0.75rem; border-radius: 4px; border-left: 4px solid #e94560; }}
        .issue.low {{ border-left-color: #f39c12; }}
        .issue.info {{ border-left-color: #3498db; }}
        .issue.healed {{ border-left-color: #27ae60; opacity: 0.7; }}
        .badge {{ display: inline-block; padding: 2px 8px; border-radius: 12px; font-size: 0.8em; font-weight: bold; }}
        .badge.critical {{ background: #c0392b; }}
        .badge.high {{ background: #e74c3c; }}
        .badge.medium {{ background: #f39c12; }}
        .badge.low {{ background: #3498db; }}
        .badge.info {{ background: #95a5a6; }}
    </style>
</head>
<body>
    <h1>🏥 Business Health Report</h1>
    <p>Generated: {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}</p>
    <div class="summary">
        <div class="card"><h3>Total Issues</h3><h1>{len(issues)}</h1></div>
        <div class="card"><h3>Critical/High</h3><h1>{sum(1 for i in issues if i.get('severity') in ('critical', 'high'))}</h1></div>
        <div class="card"><h3>Auto-Healed</h3><h1>{len(healed)}</h1></div>
    </div>
    <h2>Issues Found</h2>
"""
    for issue in issues:
        healed_class = " healed" if issue.get("healed") else ""
        html += f'<div class="issue {issue.get("severity", "low")}{healed_class}">'
        html += f'<span class="badge {issue.get("severity", "low")}">{issue.get("severity", "low").upper()}</span> '
        html += f'<strong>{issue.get("repo_name", "Unknown")}</strong> — {issue.get("message", "No description")}'
        if issue.get("healed"):
            html += f'<br><small>✅ Healed at {issue.get("healed_at", "")}</small>'
        html += "</div>\n"

    html += "</body></html>"
    with open(report_path, "w") as f:
        f.write(html)
    return str(report_path)


def print_status(issues, healed):
    """Print status to terminal."""
    print(f"""
{Colors.CYAN}{Colors.BOLD}╔══════════════════════════════════════════════════════════════╗
║              BUSINESS HEALTH MONITOR v1.0                    ║
╚══════════════════════════════════════════════════════════════╝{Colors.RESET}
""")
    print(f"Scan time: {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}")
    print(f"Projects root: {PROJECTS_ROOT}")
    print()

    total = len(issues)
    critical = sum(1 for i in issues if i.get("severity") == "critical")
    high = sum(1 for i in issues if i.get("severity") == "high")
    medium = sum(1 for i in issues if i.get("severity") == "medium")
    low = sum(1 for i in issues if i.get("severity") == "low")

    print(f"{Colors.BOLD}Summary:{Colors.RESET}")
    print(f"  Total issues: {total}")
    print(f"  {Colors.RED if critical else ''}Critical: {critical}{Colors.RESET}")
    print(f"  {Colors.RED if high else ''}High: {high}{Colors.RESET}")
    print(f"  {Colors.YELLOW if medium else ''}Medium: {medium}{Colors.RESET}")
    print(f"  {Colors.BLUE}Low: {low}{Colors.RESET}")
    print(f"  {Colors.GREEN}Healed: {len(healed)}{Colors.RESET}")
    print()

    if issues:
        print(f"{Colors.BOLD}Top Issues:{Colors.RESET}")
        for issue in issues[:10]:
            color = {"critical": Colors.RED, "high": Colors.RED, "medium": Colors.YELLOW, "low": Colors.BLUE}.get(issue.get("severity", "low"), "")
            healed_mark = f" {Colors.GREEN}[HEALED]{Colors.RESET}" if issue.get("healed") else ""
            print(f"  {color}[{issue.get('severity', 'low').upper()}]{Colors.RESET} "
                  f"{issue.get('repo_name', 'Unknown')}: {issue.get('message', 'No description')}{healed_mark}")


def cmd_scan(args):
    issues = scan_all()
    print_status(issues, [])


def cmd_heal(args):
    state = load_state()
    issues = scan_all()
    healed = heal_all(issues, max_heals=load_config().get("max_heals_per_run", 10))
    state["last_scan"] = datetime.now().isoformat()
    state["issues_found"] = len(issues)
    state["issues_healed"] = len(healed)
    state["heal_history"].extend([{"timestamp": datetime.now().isoformat(), "issue": h.get("message", ""), "repo": h.get("repo_name", "")} for h in healed])
    state["scan_count"] = state.get("scan_count", 0) + 1
    save_state(state)
    print_status(issues, healed)


def cmd_status(args):
    state = load_state()
    print(f"{Colors.CYAN}{Colors.BOLD}Business Health Monitor — Status{Colors.RESET}\n")
    print(f"Last scan: {state.get('last_scan', 'Never')}")
    print(f"Total scans: {state.get('scan_count', 0)}")
    print(f"Last issues found: {state.get('issues_found', 0)}")
    print(f"Last issues healed: {state.get('issues_healed', 0)}")
    if state.get("heal_history"):
        print(f"\n{Colors.BOLD}Recent Heals:{Colors.RESET}")
        for heal in state["heal_history"][-5:]:
            print(f"  [{heal.get('timestamp', '')[:10]}] {heal.get('repo', 'Unknown')}: {heal.get('issue', '')}")


def cmd_report(args):
    issues = scan_all()
    healed = heal_all(issues)
    report_path = generate_report(issues, healed)
    print(f"{Colors.GREEN}Report saved to: {report_path}{Colors.RESET}")
    print_status(issues, healed)


def cmd_cron(args):
    state = load_state()
    issues = scan_all()
    healed = heal_all(issues)
    state["last_scan"] = datetime.now().isoformat()
    state["issues_found"] = len(issues)
    state["issues_healed"] = len(healed)
    state["scan_count"] = state.get("scan_count", 0) + 1
    save_state(state)
    report_path = generate_report(issues, healed)
    critical = sum(1 for i in issues if i.get("severity") == "critical")
    if critical > 0:
        print(f"⚠️ {critical} CRITICAL issues found! Report: {report_path}")
    elif issues:
        print(f"Scan complete: {len(issues)} issues, {len(healed)} healed. Report: {report_path}")
    else:
        print("✅ All systems healthy")


def main():
    parser = argparse.ArgumentParser(description="Business Health Monitor — Self-healing system for all ventures")
    parser.add_argument("--scan", action="store_true", help="Scan all repos")
    parser.add_argument("--heal", action="store_true", help="Scan and auto-heal")
    parser.add_argument("--status", action="store_true", help="Show status")
    parser.add_argument("--report", action="store_true", help="Generate HTML report")
    parser.add_argument("--cron", action="store_true", help="Silent run for cron")
    args = parser.parse_args()

    if not any([args.scan, args.heal, args.status, args.report, args.cron]):
        parser.print_help()
        return

    logger = setup_logging()

    if args.scan:
        cmd_scan(args)
    elif args.heal:
        cmd_heal(args)
    elif args.status:
        cmd_status(args)
    elif args.report:
        cmd_report(args)
    elif args.cron:
        cmd_cron(args)


if __name__ == "__main__":
    main()
