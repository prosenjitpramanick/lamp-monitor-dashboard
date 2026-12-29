#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="${ROOT_DIR}/docker-compose.yml"
MY_CNF_FILE="${ROOT_DIR}/mysql-exporter/.my.cnf"
ENV_FILE="${ROOT_DIR}/.env"

# Load DOCKER_CONTEXT from .env if present (without executing arbitrary code)
get_env_value() {
  local key="$1"
  local file="$2"
  [[ -f "${file}" ]] || return 0
  python3 - "${file}" "${key}" <<'PY'
import sys
path, key = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as f:
    for raw in f:
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        if k.strip() == key:
            v = v.strip()
            if len(v) >= 2 and v[0] == v[-1] and v[0] in ("'", '"'):
                v = v[1:-1]
            print(v, end="")
            break
PY
}

if [[ -z "${DOCKER_CONTEXT:-}" ]]; then
  env_ctx="$(get_env_value DOCKER_CONTEXT "${ENV_FILE}")"
  DOCKER_CONTEXT="${env_ctx:-default}"
fi

compose() {
  docker --context "${DOCKER_CONTEXT}" compose -f "${COMPOSE_FILE}" "$@"
}

# Non-start commands (status, stop, logs, delete) don't need real MySQL creds,
# but docker-compose.yml marks MYSQL_EXPORTER_PASSWORD as required.
ensure_interpolation_env() {
  if [[ -z "${MYSQL_EXPORTER_PASSWORD:-}" ]]; then
    export MYSQL_EXPORTER_PASSWORD="unused-for-non-start-command"
  fi
}

load_mysql_credentials() {
  # Keep explicit env var or .env value if already provided
  if [[ -z "${MYSQL_EXPORTER_PASSWORD:-}" ]]; then
    local env_pw
    env_pw="$(get_env_value MYSQL_EXPORTER_PASSWORD "${ENV_FILE}")"
    if [[ -n "${env_pw}" ]]; then
      export MYSQL_EXPORTER_PASSWORD="${env_pw}"
    fi
  fi

  if [[ -z "${MYSQL_EXPORTER_USER:-}" ]]; then
    local env_user
    env_user="$(get_env_value MYSQL_EXPORTER_USER "${ENV_FILE}")"
    if [[ -n "${env_user}" ]]; then
      export MYSQL_EXPORTER_USER="${env_user}"
    fi
  fi

  # Fall back to mysql-exporter/.my.cnf (read into env without printing or baking into images)
  if [[ -z "${MYSQL_EXPORTER_PASSWORD:-}" && -f "${MY_CNF_FILE}" ]]; then
    local parsed_user parsed_pw
    parsed_user="$(python3 - "${MY_CNF_FILE}" <<'PY'
import configparser, sys
cfg = configparser.ConfigParser(interpolation=None)
cfg.read(sys.argv[1], encoding="utf-8")
val = cfg.get("client", "user", fallback="").strip()
if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
    val = val[1:-1]
print(val, end="")
PY
)"
    parsed_pw="$(python3 - "${MY_CNF_FILE}" <<'PY'
import configparser, sys
cfg = configparser.ConfigParser(interpolation=None)
cfg.read(sys.argv[1], encoding="utf-8")
val = cfg.get("client", "password", fallback="").strip()
if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
    val = val[1:-1]
print(val, end="")
PY
)"
    if [[ -n "${parsed_user}" && -z "${MYSQL_EXPORTER_USER:-}" ]]; then
      export MYSQL_EXPORTER_USER="${parsed_user}"
    fi
    if [[ -n "${parsed_pw}" ]]; then
      export MYSQL_EXPORTER_PASSWORD="${parsed_pw}"
    fi
  fi

  if [[ -z "${MYSQL_EXPORTER_PASSWORD:-}" ]]; then
    echo "Error: MySQL exporter password not found." >&2
    echo "Set MYSQL_EXPORTER_PASSWORD in .env or configure mysql-exporter/.my.cnf." >&2
    exit 1
  fi
}

usage() {
  cat <<EOF
Usage: $(basename "$0") <command> [options]

Commands:
  start                 Build config images and start all monitoring containers
  stop                  Stop running containers without deleting them
  restart               Restart all monitoring containers
  status                Show container status
  logs [service]        Follow logs (optionally for a single service)
  delete [-v] [-y]      Stop and remove containers and networks
                        -v, --volumes   Also delete Prometheus & Grafana volumes
                        -y, --yes       Skip confirmation prompt
  help                  Show this help message

Environment:
  DOCKER_CONTEXT        Docker context to use (default: "default")

Examples:
  $(basename "$0") start
  $(basename "$0") stop
  $(basename "$0") logs grafana
  $(basename "$0") delete
  $(basename "$0") delete --volumes
EOF
}

require_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    echo "Error: docker is not installed or not in PATH." >&2
    exit 1
  fi
  if ! docker --context "${DOCKER_CONTEXT}" compose version >/dev/null 2>&1; then
    echo "Error: docker compose plugin is not available for context '${DOCKER_CONTEXT}'." >&2
    exit 1
  fi
}

cmd_start() {
  require_docker
  load_mysql_credentials

  if [[ ! -f "${ENV_FILE}" ]]; then
    echo "Warning: .env not found; using default Grafana credentials (admin/admin)."
  fi

  echo "Using Docker context: ${DOCKER_CONTEXT}"
  compose up -d --build
  echo
  echo "Stack started:"
  echo "  Grafana:          http://127.0.0.1:3000"
  echo "  Prometheus:       http://127.0.0.1:9090/targets"
  echo "  Apache exporter:  http://127.0.0.1:9117/metrics"
  echo "  MySQL exporter:   http://127.0.0.1:9104/metrics"
}

cmd_stop() {
  require_docker
  ensure_interpolation_env
  compose stop
  echo "Containers stopped (data and containers preserved)."
}

cmd_restart() {
  require_docker
  load_mysql_credentials
  compose restart
  echo "Containers restarted."
}

cmd_status() {
  require_docker
  ensure_interpolation_env
  compose ps
}

cmd_logs() {
  require_docker
  ensure_interpolation_env
  if [[ $# -gt 0 ]]; then
    compose logs -f "$1"
  else
    compose logs -f
  fi
}

cmd_delete() {
  require_docker
  local remove_volumes=false
  local assume_yes=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -v|--volumes)
        remove_volumes=true
        ;;
      -y|--yes)
        assume_yes=true
        ;;
      *)
        echo "Unknown option for delete: $1" >&2
        usage >&2
        exit 1
        ;;
    esac
    shift
  done

  if [[ "${assume_yes}" == false ]]; then
    local prompt="This will stop and remove all monitoring containers on context '${DOCKER_CONTEXT}'."
    if [[ "${remove_volumes}" == true ]]; then
      prompt="This will stop and remove all monitoring containers on context '${DOCKER_CONTEXT}' AND DELETE Prometheus/Grafana data volumes."
    fi
    read -r -p "${prompt} Continue? [y/N] " reply
    if [[ ! "${reply}" =~ ^[Yy]$ ]]; then
      echo "Aborted."
      exit 0
    fi
  fi

  ensure_interpolation_env
  if [[ "${remove_volumes}" == true ]]; then
    compose down -v
    echo "Containers and data volumes deleted."
  else
    compose down
    echo "Containers deleted (data volumes preserved)."
  fi
}

main() {
  if [[ $# -lt 1 ]]; then
    usage >&2
    exit 1
  fi

  local command="$1"
  shift

  case "${command}" in
    start)   cmd_start "$@" ;;
    stop)    cmd_stop "$@" ;;
    restart) cmd_restart "$@" ;;
    status)  cmd_status "$@" ;;
    logs)    cmd_logs "$@" ;;
    delete)  cmd_delete "$@" ;;
    help|-h|--help)
      usage
      ;;
    *)
      echo "Unknown command: ${command}" >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
