#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APACHE_STATUS_URI="${APACHE_STATUS_URI:-http://127.0.0.1/server-status?auto}"
MYSQL_HOST="${MYSQL_HOST:-127.0.0.1}"
MYSQL_PORT="${MYSQL_PORT:-3306}"

ok()   { printf "[OK]   %s\n" "$1"; }
warn() { printf "[WARN] %s\n" "$1"; }
fail() { printf "[FAIL] %s\n" "$1"; ERRORS=$((ERRORS + 1)); }

ERRORS=0

echo "== Checking prerequisites in ${ROOT_DIR} =="

if [[ -f "${ROOT_DIR}/mysql-exporter/.my.cnf" ]]; then
  ok "mysql-exporter/.my.cnf exists"
else
  fail "mysql-exporter/.my.cnf missing (copy from mysql-exporter/.my.cnf.example and set password)"
fi

if [[ -f "${ROOT_DIR}/.env" ]]; then
  ok ".env exists"
else
  warn ".env missing (docker-compose.yml will fall back to default admin/admin credentials)"
fi

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  ok "Docker and Docker Compose are installed"
else
  fail "Docker or Docker Compose plugin not found"
fi

if command -v curl >/dev/null 2>&1; then
  if curl -fsS --max-time 3 "${APACHE_STATUS_URI}" | grep -q "BusyWorkers"; then
    ok "Apache mod_status reachable at ${APACHE_STATUS_URI}"
  else
    fail "Apache mod_status not returning BusyWorkers at ${APACHE_STATUS_URI}"
  fi
else
  warn "curl not installed; skipping Apache mod_status HTTP check"
fi

if command -v nc >/dev/null 2>&1; then
  if nc -z -w 2 "${MYSQL_HOST}" "${MYSQL_PORT}" 2>/dev/null; then
    ok "MySQL TCP port reachable at ${MYSQL_HOST}:${MYSQL_PORT}"
  else
    fail "MySQL TCP port NOT reachable at ${MYSQL_HOST}:${MYSQL_PORT}"
  fi
elif timeout 2 bash -c "</dev/tcp/${MYSQL_HOST}/${MYSQL_PORT}" 2>/dev/null; then
  ok "MySQL TCP port reachable at ${MYSQL_HOST}:${MYSQL_PORT}"
else
  fail "MySQL TCP port NOT reachable at ${MYSQL_HOST}:${MYSQL_PORT}"
fi

echo
if [[ "${ERRORS}" -eq 0 ]]; then
  echo "All prerequisite checks passed. Run: docker compose up -d"
else
  echo "${ERRORS} check(s) failed. Fix them before starting the stack."
  exit 1
fi
