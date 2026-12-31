#!/usr/bin/env bash
set -euo pipefail

export HOME="${HOME:-/home/orca}"
export ORCA_USER_DATA_PATH="${ORCA_USER_DATA_PATH:-${HOME}/.config/orca}"
export NPM_CONFIG_PREFIX="${NPM_CONFIG_PREFIX:-${HOME}/.npm-global}"
export NPM_CONFIG_CACHE="${NPM_CONFIG_CACHE:-${HOME}/.cache/npm}"

ensure_path() {
    local dir="$1"
    [ -n "${dir}" ] || return 0
    case ":${PATH:-}:" in
        *":${dir}:"*) ;;
        *) export PATH="${dir}${PATH:+:${PATH}}" ;;
    esac
}

# Preserve external PATH entries while ensuring extra, Orca, npm-global, and user-local CLIs are reachable
if [ -n "${ORCA_EXTRA_PATHS:-}" ]; then
    IFS=': ' read -r -a _orca_extra_arr <<< "${ORCA_EXTRA_PATHS}"
    for (( idx=${#_orca_extra_arr[@]}-1; idx>=0; idx-- )); do
        ensure_path "${_orca_extra_arr[idx]}"
    done
    unset _orca_extra_arr idx
fi
ensure_path "/opt/orca-server/bin"
ensure_path "${NPM_CONFIG_PREFIX}/bin"
ensure_path "${HOME}/.local/bin"

# Allow running diagnostic or helper commands directly (e.g. `orca-ide --version`, `bash`)
if [ $# -gt 0 ] && [ "$1" != "serve" ] && [[ "$1" != -* ]]; then
    exec "$@"
fi

if [ "${1:-}" = "serve" ]; then
    shift
fi

if ! mkdir -p "${HOME}" "${HOME}/.local/bin" "${NPM_CONFIG_PREFIX}/bin" "${NPM_CONFIG_CACHE}" "${ORCA_USER_DATA_PATH}" 2>/dev/null \
    || [ ! -w "${HOME}" ] \
    || [ ! -w "${HOME}/.local/bin" ] \
    || [ ! -w "${NPM_CONFIG_PREFIX}/bin" ] \
    || [ ! -w "${NPM_CONFIG_CACHE}" ] \
    || [ ! -w "${ORCA_USER_DATA_PATH}" ]; then
    uid="$(id -u)"
    gid="$(id -g)"
    echo "FATAL: ${HOME}, ${HOME}/.local/bin, ${NPM_CONFIG_PREFIX}/bin, ${NPM_CONFIG_CACHE}, or ${ORCA_USER_DATA_PATH} is not writable by uid=${uid} gid=${gid}." >&2
    echo "Fix ownership on the host mount directory before starting the container:" >&2
    echo "  chown -R ${uid}:${gid} <host-home-dir>" >&2
    exit 1
fi

# Seed default shell files once on an empty mounted home directory
if [ ! -e "${HOME}/.bashrc" ] && [ -d /etc/skel ]; then
    cp -an /etc/skel/. "${HOME}/" 2>/dev/null || true
fi

/usr/local/bin/install-agents.sh

is_true() {
    case "${1,,}" in
        true|1|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

args=(serve)

if [ -n "${ORCA_BIND:-}" ]; then
    args+=(--bind "${ORCA_BIND}")
fi

args+=(--port "${ORCA_PORT:-6768}")

if [ -n "${ORCA_PAIRING_ADDRESS:-}" ]; then
    args+=(--pairing-address "${ORCA_PAIRING_ADDRESS}")
fi

if [ -n "${ORCA_MOBILE_PAIRING:-}" ] && is_true "${ORCA_MOBILE_PAIRING}"; then
    args+=(--mobile-pairing)
fi

if [ -n "${ORCA_ALLOW_PUBLIC:-}" ] && is_true "${ORCA_ALLOW_PUBLIC}"; then
    args+=(--allow-public)
fi

if [ -n "${ORCA_REFUSE_PUBLIC:-}" ] && is_true "${ORCA_REFUSE_PUBLIC}"; then
    args+=(--refuse-public)
fi

if [ -n "${ORCA_EXTRA_ARGS:-}" ]; then
    read -r -a extra_args <<< "${ORCA_EXTRA_ARGS}"
    args+=("${extra_args[@]}")
fi

if [ $# -gt 0 ]; then
    args+=("$@")
fi

# Orca supports supervised server updates on Linux x64 only.
if [[ "$(dpkg --print-architecture)" == amd64 && " ${args[*]} " != *" --supervise "* ]]; then
    args+=(--supervise)
fi

echo "orca-docker: starting orca-ide serve (bind=${ORCA_BIND:-default}, port=${ORCA_PORT:-6768}, pairing=${ORCA_PAIRING_ADDRESS:-unset}, data=${ORCA_USER_DATA_PATH})"

# Hold a non-blocking single-owner lock so two containers cannot share one profile concurrently.
# Using --no-fork keeps tini -> orca-ide signal delivery intact for clean shutdown.
exec flock --nonblock --no-fork --conflict-exit-code 75 \
    "${ORCA_USER_DATA_PATH}/.orca-docker.lock" \
    orca-ide "${args[@]}"
