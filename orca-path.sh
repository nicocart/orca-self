_orca_home="${HOME:-/home/orca}"
_orca_npm_bin="${NPM_CONFIG_PREFIX:-${_orca_home}/.npm-global}/bin"
_orca_prefix=""

_orca_collect() {
    for _orca_d in "$@"; do
        [ -n "${_orca_d}" ] || continue
        case ":${_orca_prefix}:${PATH:-}:" in
            *":${_orca_d}:"*) ;;
            *) _orca_prefix="${_orca_prefix:+${_orca_prefix}:}${_orca_d}" ;;
        esac
    done
}

_orca_collect "${_orca_home}/.local/bin" "${_orca_npm_bin}" "/opt/orca-server/bin"

if [ -n "${ORCA_EXTRA_PATHS:-}" ]; then
    if [ "${IFS+set}" = "set" ]; then
        _orca_old_ifs="${IFS}"
    else
        unset _orca_old_ifs
    fi
    case "$-" in
        *f*) _orca_had_f=1 ;;
        *) _orca_had_f=0; set -f ;;
    esac
    IFS=': '
    # shellcheck disable=SC2086
    _orca_collect ${ORCA_EXTRA_PATHS}
    [ "${_orca_had_f}" = "0" ] && set +f
    if [ "${_orca_old_ifs+set}" = "set" ]; then
        IFS="${_orca_old_ifs}"
        unset _orca_old_ifs
    else
        unset IFS
    fi
fi

if [ -n "${_orca_prefix}" ]; then
    PATH="${_orca_prefix}${PATH:+:${PATH}}"
fi

export PATH
unset _orca_home _orca_npm_bin _orca_prefix _orca_d _orca_had_f _orca_old_ifs
unset -f _orca_collect 2>/dev/null || true
