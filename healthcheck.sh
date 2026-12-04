#!/usr/bin/env bash
set -euo pipefail

status_file="${ORCA_USER_DATA_PATH:-${HOME:-/home/orca}/.config/orca}/.agent-init-status"
if [ -f "${status_file}" ]; then
    init_status="$(cat "${status_file}" 2>/dev/null || true)"
    case "${init_status}" in
        failed:*)
            echo "unhealthy: agent CLI initialization failed (${init_status#failed:})" >&2
            exit 1
            ;;
    esac
fi

host="${ORCA_BIND:-127.0.0.1}"
if [ -z "${host}" ] || [ "${host}" = "0.0.0.0" ] || [ "${host}" = "::" ]; then
    host="127.0.0.1"
fi

port="${ORCA_PORT:-6768}"

exec 3<>"/dev/tcp/${host}/${port}"
exec 3>&-
