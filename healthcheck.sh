#!/usr/bin/env bash
set -euo pipefail

host="${ORCA_BIND:-127.0.0.1}"
if [ -z "${host}" ] || [ "${host}" = "0.0.0.0" ] || [ "${host}" = "::" ]; then
    host="127.0.0.1"
fi

port="${ORCA_PORT:-6768}"

exec 3<>"/dev/tcp/${host}/${port}"
exec 3>&-
