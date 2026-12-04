#!/usr/bin/env bash
set -euo pipefail

export HOME="${HOME:-/home/orca}"
export ORCA_USER_DATA_PATH="${ORCA_USER_DATA_PATH:-${HOME}/.config/orca}"

TARGET_BIN_DIR="${HOME}/.local/bin"
STATUS_FILE="${ORCA_USER_DATA_PATH}/.agent-init-status"

mkdir -p "${TARGET_BIN_DIR}" "${ORCA_USER_DATA_PATH}"

case ":${PATH:-}:" in
    *":${TARGET_BIN_DIR}:"*) ;;
    *) export PATH="${TARGET_BIN_DIR}${PATH:+:${PATH}}" ;;
esac

is_true() {
    case "${1,,}" in
        true|1|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

install_codex() {
    local existing=""
    if existing="$(command -v codex 2>/dev/null)"; then
        echo "orca-agents: codex already installed at ${existing}; skipping"
        return 0
    fi

    echo "orca-agents: installing codex official standalone CLI into ${TARGET_BIN_DIR}..."
    local tmp_script
    tmp_script="$(mktemp)"
    if ! curl -fsSL --retry 3 --retry-delay 2 "https://chatgpt.com/codex/install.sh" -o "${tmp_script}"; then
        rm -f "${tmp_script}"
        echo "orca-agents: ERROR failed to download codex installer" >&2
        return 1
    fi

    if ! CODEX_NON_INTERACTIVE=1 CODEX_INSTALL_DIR="${TARGET_BIN_DIR}" sh "${tmp_script}"; then
        rm -f "${tmp_script}"
        echo "orca-agents: ERROR codex installer failed" >&2
        return 1
    fi
    rm -f "${tmp_script}"

    local installed_path=""
    if ! installed_path="$(command -v codex 2>/dev/null)" || ! codex --version; then
        echo "orca-agents: ERROR codex verification failed after installation" >&2
        return 1
    fi
    echo "orca-agents: codex installed at ${installed_path}"
    return 0
}

install_agy() {
    local existing=""
    if existing="$(command -v agy 2>/dev/null)"; then
        echo "orca-agents: agy already installed at ${existing}; skipping"
        return 0
    fi

    echo "orca-agents: installing agy official standalone CLI into ${TARGET_BIN_DIR}..."
    local tmp_script
    tmp_script="$(mktemp)"
    if ! curl -fsSL --retry 3 --retry-delay 2 "https://antigravity.google/cli/install.sh" -o "${tmp_script}"; then
        rm -f "${tmp_script}"
        echo "orca-agents: ERROR failed to download agy installer" >&2
        return 1
    fi

    if ! bash "${tmp_script}" --dir "${TARGET_BIN_DIR}"; then
        rm -f "${tmp_script}"
        echo "orca-agents: ERROR agy installer failed" >&2
        return 1
    fi
    rm -f "${tmp_script}"

    local installed_path=""
    if ! installed_path="$(command -v agy 2>/dev/null)" || ! agy --version; then
        echo "orca-agents: ERROR agy verification failed after installation" >&2
        return 1
    fi
    echo "orca-agents: agy installed at ${installed_path}"
    return 0
}

raw_list=""
if [ $# -gt 0 ]; then
    raw_list="$*"
else
    raw_list="${INSTALL_AGENTS:-}"
fi

raw_list="${raw_list//,/ }"
declare -A seen=()
agents=()
for token in ${raw_list}; do
    agent="${token,,}"
    [ -z "${agent}" ] && continue
    if [ -z "${seen[${agent}]:-}" ]; then
        seen["${agent}"]=1
        agents+=("${agent}")
    fi
done

if [ "${#agents[@]}" -eq 0 ]; then
    printf 'ok\n' > "${STATUS_FILE}"
    exit 0
fi

failed=()
for agent in "${agents[@]}"; do
    case "${agent}" in
        codex)
            install_codex || failed+=("codex")
            ;;
        agy|antigravity)
            install_agy || failed+=("agy")
            ;;
        *)
            echo "orca-agents: ERROR unsupported agent '${agent}' (supported: codex, agy)" >&2
            failed+=("${agent}")
            ;;
    esac
done

if [ "${#failed[@]}" -eq 0 ]; then
    printf 'ok\n' > "${STATUS_FILE}"
    echo "orca-agents: initialization complete (${agents[*]})"
    exit 0
fi

failed_csv="$(IFS=,; echo "${failed[*]}")"
printf 'failed:%s\n' "${failed_csv}" > "${STATUS_FILE}"
echo "orca-agents: ERROR initialization failed for: ${failed_csv}" >&2
echo "orca-agents: retry inside the running container with: /usr/local/bin/install-agents.sh" >&2

if [ -n "${INSTALL_AGENTS_STRICT:-}" ] && is_true "${INSTALL_AGENTS_STRICT}"; then
    exit 1
fi

exit 0
