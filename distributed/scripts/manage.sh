#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOCKER_CONTEXT="${DOCKER_CONTEXT:-default}"

usage() {
  cat <<EOF
Usage: $(basename "$0") --role <apache|mysql|monitoring> <command> [options]

Roles:
  apache                Apache server stack (apache-exporter + node-exporter)
  mysql                 MySQL server stack (mysqld-exporter + node-exporter)
  monitoring            Monitoring server stack (prometheus + grafana + node-exporter)

Commands:
  start                 Start containers (builds config images for monitoring)
  stop                  Stop running containers without deleting them
  restart               Restart containers
  status                Show container status
  logs [service]        Follow logs (optionally for a single service)
  delete [-v] [-y]      Stop and remove containers and networks
                        -v, --volumes   Also delete persistent volumes (monitoring)
                        -y, --yes       Skip confirmation prompt
  help                  Show this help message

Environment:
  DOCKER_CONTEXT        Docker context to use (default: "default")

Examples:
  $(basename "$0") --role apache start
  $(basename "$0") --role mysql logs mysqld-exporter
  $(basename "$0") --role monitoring delete
EOF
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 1
fi

if [[ "$1" == "help" || "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

if [[ "$1" != "--role" || $# -lt 3 ]]; then
  echo "Error: expected --role <apache|mysql|monitoring> <command>" >&2
  usage >&2
  exit 1
fi

ROLE="$2"
COMMAND="$3"
shift 3

case "${ROLE}" in
  apache)     STACK_DIR="${ROOT_DIR}/apache-server" ;;
  mysql)      STACK_DIR="${ROOT_DIR}/mysql-server" ;;
  monitoring) STACK_DIR="${ROOT_DIR}/monitoring-server" ;;
  *)
    echo "Error: unknown role '${ROLE}' (expected apache, mysql, or monitoring)" >&2
    exit 1
    ;;
esac

COMPOSE_FILE="${STACK_DIR}/docker-compose.yml"
ENV_FILE="${STACK_DIR}/.env"

compose() {
  local args=(-f "${COMPOSE_FILE}")
  if [[ -f "${ENV_FILE}" ]]; then
    args+=(--env-file "${ENV_FILE}")
  fi
  docker --context "${DOCKER_CONTEXT}" compose "${args[@]}" "$@"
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

case "${COMMAND}" in
  start)
    require_docker
    if [[ ! -f "${ENV_FILE}" ]]; then
      echo "Error: ${ENV_FILE} is missing." >&2
      echo "Run: cp ${STACK_DIR}/.env.example ${ENV_FILE} and edit the values." >&2
      exit 1
    fi
    if [[ "${ROLE}" == "monitoring" ]]; then
      compose up -d --build
    else
      compose up -d
    fi
    echo
    echo "Role '${ROLE}' started on context '${DOCKER_CONTEXT}'."
    ;;
  stop)
    require_docker
    compose stop
    ;;
  restart)
    require_docker
    compose restart
    ;;
  status)
    require_docker
    compose ps
    ;;
  logs)
    require_docker
    if [[ $# -gt 0 ]]; then
      compose logs -f "$1"
    else
      compose logs -f
    fi
    ;;
  delete)
    require_docker
    remove_volumes=false
    assume_yes=false
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -v|--volumes) remove_volumes=true ;;
        -y|--yes)     assume_yes=true ;;
        *)
          echo "Unknown option for delete: $1" >&2
          exit 1
          ;;
      esac
      shift
    done
    if [[ "${assume_yes}" == false ]]; then
      prompt="This will stop and remove '${ROLE}' containers."
      if [[ "${remove_volumes}" == true ]]; then
        prompt="This will stop and remove '${ROLE}' containers AND DELETE persistent volumes."
      fi
      read -r -p "${prompt} Continue? [y/N] " reply
      if [[ ! "${reply}" =~ ^[Yy]$ ]]; then
        echo "Aborted."
        exit 0
      fi
    fi
    if [[ "${remove_volumes}" == true ]]; then
      compose down -v
    else
      compose down
    fi
    ;;
  *)
    echo "Unknown command: ${COMMAND}" >&2
    usage >&2
    exit 1
    ;;
esac
