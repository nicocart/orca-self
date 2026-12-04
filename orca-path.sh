_orca_home="${HOME:-/home/orca}"
_orca_npm_bin="${NPM_CONFIG_PREFIX:-${_orca_home}/.npm-global}/bin"

for _orca_dir in /opt/orca-server/bin "${_orca_npm_bin}" "${_orca_home}/.local/bin"; do
    case ":${PATH:-}:" in
        *":${_orca_dir}:"*) ;;
        *) PATH="${_orca_dir}${PATH:+:${PATH}}" ;;
    esac
done

export PATH
unset _orca_home _orca_npm_bin _orca_dir
