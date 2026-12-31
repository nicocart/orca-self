#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?Usage: smoke-test.sh <image-ref> [expected-version]}"
EXPECTED_VERSION="${2:-}"
SMOKE_TEST_REAL_AGENTS="${SMOKE_TEST_REAL_AGENTS:-false}"

CONTAINER_NAME="orca-smoke-$$"
RESTART_CONTAINER_NAME="orca-smoke-restart-$$"
VOLUME_NAME="orca-smoke-vol-$$"
FAIL_CONTAINER_NAME="orca-smoke-fail-$$"
FAIL_VOLUME_NAME="orca-smoke-fail-vol-$$"
IDEMPOTENT_VOLUME_NAME="orca-smoke-idem-vol-$$"
AGENTS_CONTAINER_NAME="orca-smoke-agents-$$"
AGENTS_RESTART_CONTAINER_NAME="orca-smoke-agents-restart-$$"
AGENTS_VOLUME_NAME="orca-smoke-agents-vol-$$"

cleanup() {
    docker rm -f \
        "${CONTAINER_NAME}" \
        "${RESTART_CONTAINER_NAME}" \
        "${FAIL_CONTAINER_NAME}" \
        "${AGENTS_CONTAINER_NAME}" \
        "${AGENTS_RESTART_CONTAINER_NAME}" >/dev/null 2>&1 || true
    docker volume rm -f \
        "${VOLUME_NAME}" \
        "${FAIL_VOLUME_NAME}" \
        "${IDEMPOTENT_VOLUME_NAME}" \
        "${AGENTS_VOLUME_NAME}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

wait_for_health() {
    local name="$1"
    local attempts="${2:-45}"
    local i
    for i in $(seq 1 "${attempts}"); do
        if ! docker inspect -f '{{.State.Running}}' "${name}" 2>/dev/null | grep -qx 'true'; then
            echo "FAIL: container ${name} exited unexpectedly" >&2
            docker logs "${name}" >&2 || true
            return 1
        fi
        if docker exec "${name}" /usr/local/bin/healthcheck.sh >/dev/null 2>&1; then
            echo "PASS: ${name} became healthy in ${i}s"
            return 0
        fi
        sleep 1
    done
    echo "FAIL: ${name} did not become healthy within ${attempts}s" >&2
    docker logs "${name}" >&2 || true
    return 1
}

echo "[1/10] Checking orca-ide --version..."
version_out="$(docker run --rm "${IMAGE}" orca-ide --version)"
echo "  version: ${version_out}"
if [ -n "${EXPECTED_VERSION}" ] && ! grep -qF "${EXPECTED_VERSION}" <<< "${version_out}"; then
    echo "FAIL: expected version ${EXPECTED_VERSION}, got: ${version_out}" >&2
    exit 1
fi

echo "[2/10] Checking pre-installed dependencies and absence of agent CLIs..."
docker run --rm "${IMAGE}" sh -c '
    set -e
    node --version
    npm --version
    npx --version
    gh --version
    python3 --version
    uv --version
    uvx --version
    bwrap --version
    git --version
    curl --version
    jq --version
    for cmd in codex agy; do
        if command -v "${cmd}" >/dev/null 2>&1; then
            echo "FAIL: unexpected pre-installed agent CLI: ${cmd}" >&2
            exit 1
        fi
    done
'

echo "[3/10] Checking non-root UID and PATH handling under hardened flags..."
uid_out="$(docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true "${IMAGE}" id -u)"
if [ "${uid_out}" != "1000" ]; then
    echo "FAIL: expected uid 1000, got: ${uid_out}" >&2
    exit 1
fi
docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true "${IMAGE}" sh -c '
    for expected in /home/orca/.local/bin /home/orca/.npm-global/bin /opt/orca-server/bin; do
        case ":${PATH}:" in
            *":${expected}:"*) ;;
            *) echo "FAIL: default PATH missing ${expected}: ${PATH}" >&2; exit 1 ;;
        esac
    done
'
docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true \
    -e PATH=/opt/custom/bin:/usr/local/bin:/usr/bin:/bin \
    "${IMAGE}" sh -c '
    for expected in /opt/custom/bin /home/orca/.local/bin /home/orca/.npm-global/bin /opt/orca-server/bin; do
        case ":${PATH}:" in
            *":${expected}:"*) ;;
            *) echo "FAIL: overridden PATH missing ${expected}: ${PATH}" >&2; exit 1 ;;
        esac
    done
'
for login_shell in sh bash; do
    docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true "${IMAGE}" "${login_shell}" -lc '
        for expected in /home/orca/.local/bin /home/orca/.npm-global/bin /opt/orca-server/bin; do
            case ":${PATH}:" in
                *":${expected}:"*) ;;
                *) echo "FAIL: login shell PATH missing ${expected}: ${PATH}" >&2; exit 1 ;;
            esac
        done
    '
done
docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true \
    -e ORCA_EXTRA_PATHS=/opt/extra-a/bin:/opt/extra-b/bin \
    "${IMAGE}" sh -c '
    for expected in /home/orca/.local/bin /home/orca/.npm-global/bin /opt/orca-server/bin /opt/extra-a/bin /opt/extra-b/bin; do
        case ":${PATH}:" in
            *":${expected}:"*) ;;
            *) echo "FAIL: ORCA_EXTRA_PATHS missing ${expected}: ${PATH}" >&2; exit 1 ;;
        esac
    done
'
for login_shell in sh bash; do
    docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true \
        -e ORCA_EXTRA_PATHS=/opt/extra-a/bin:/opt/extra-b/bin \
        "${IMAGE}" "${login_shell}" -lc '
        for expected in /home/orca/.local/bin /home/orca/.npm-global/bin /opt/orca-server/bin /opt/extra-a/bin /opt/extra-b/bin; do
            case ":${PATH}:" in
                *":${expected}:"*) ;;
                *) echo "FAIL: login shell ORCA_EXTRA_PATHS missing ${expected}: ${PATH}" >&2; exit 1 ;;
            esac
        done
    '
done

echo "[4/10] Checking INSTALL_AGENTS failure reporting and idempotency..."
docker volume create "${FAIL_VOLUME_NAME}" >/dev/null
docker run -d \
    --name "${FAIL_CONTAINER_NAME}" \
    --init \
    --cap-drop=ALL \
    --security-opt=no-new-privileges:true \
    -e INSTALL_AGENTS=unsupported-cli \
    -e ORCA_PAIRING_ADDRESS=wss://smoke.example.com \
    -e ORCA_PORT=6768 \
    -v "${FAIL_VOLUME_NAME}:/home/orca" \
    "${IMAGE}" >/dev/null
for i in $(seq 1 30); do
    if docker exec "${FAIL_CONTAINER_NAME}" test -f /home/orca/.config/orca/.agent-init-status 2>/dev/null; then
        break
    fi
    sleep 1
done
fail_status="$(docker exec "${FAIL_CONTAINER_NAME}" cat /home/orca/.config/orca/.agent-init-status)"
if [ "${fail_status}" != "failed:unsupported-cli" ]; then
    echo "FAIL: expected failed:unsupported-cli, got: ${fail_status}" >&2
    exit 1
fi
if docker exec "${FAIL_CONTAINER_NAME}" /usr/local/bin/healthcheck.sh >/dev/null 2>&1; then
    echo "FAIL: healthcheck.sh should fail when agent init status is failed" >&2
    exit 1
fi
docker rm -f "${FAIL_CONTAINER_NAME}" >/dev/null

if docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true \
    -e INSTALL_AGENTS=unsupported-cli \
    -e INSTALL_AGENTS_STRICT=true \
    "${IMAGE}" >/dev/null 2>&1; then
    echo "FAIL: strict mode should exit non-zero on agent init failure" >&2
    exit 1
fi

docker volume create "${IDEMPOTENT_VOLUME_NAME}" >/dev/null
idem_out="$(docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true \
    -e INSTALL_AGENTS=codex,agy \
    -v "${IDEMPOTENT_VOLUME_NAME}:/home/orca" \
    "${IMAGE}" sh -c '
    set -e
    mkdir -p /home/orca/.local/bin
    for tool in codex agy; do
        printf "#!/bin/sh\necho dummy-%s\n" "${tool}" > "/home/orca/.local/bin/${tool}"
        chmod +x "/home/orca/.local/bin/${tool}"
    done
    /usr/local/bin/install-agents.sh
    [ "$(cat /home/orca/.config/orca/.agent-init-status)" = "ok" ]
    [ "$(codex)" = "dummy-codex" ]
    [ "$(agy)" = "dummy-agy" ]
')"
if ! grep -qF "already installed" <<< "${idem_out}"; then
    echo "FAIL: expected idempotent skip log, got: ${idem_out}" >&2
    exit 1
fi
echo "PASS: failure reporting, strict mode, and idempotent skip verified"

echo "[5/10] Creating volume and starting hardened container (default INSTALL_AGENTS unset)..."
docker volume create "${VOLUME_NAME}" >/dev/null
docker run -d \
    --name "${CONTAINER_NAME}" \
    --init \
    --cap-drop=ALL \
    --security-opt=no-new-privileges:true \
    -e ORCA_PAIRING_ADDRESS=wss://smoke.example.com \
    -e ORCA_PORT=6768 \
    -v "${VOLUME_NAME}:/home/orca" \
    "${IMAGE}" >/dev/null

echo "[6/10] Waiting for healthcheck and verifying persistent dirs..."
wait_for_health "${CONTAINER_NAME}"
if [ "$(docker exec "${CONTAINER_NAME}" dpkg --print-architecture)" = amd64 ]; then
    echo "Checking supervised Orca update support..."
    docker exec "${CONTAINER_NAME}" bash -o pipefail -c '
        orca-ide status --environment local --json |
            jq -e ".result.runtime.remoteUpdateSupport | select(.installMode == \"supervised-headless-serve\" and .automatic == true)"
    '
fi
docker exec "${CONTAINER_NAME}" test -d /home/orca/.local/bin
docker exec "${CONTAINER_NAME}" test -w /home/orca/.local/bin
docker exec "${CONTAINER_NAME}" test -d /home/orca/.npm-global/bin
docker exec "${CONTAINER_NAME}" test -w /home/orca/.npm-global/bin

echo "[7/10] Simulating user standalone CLI installation in persistent Home..."
docker exec "${CONTAINER_NAME}" sh -c '
    cat <<'\''EOF'\'' > /home/orca/.local/bin/smoke-user-cli
#!/bin/sh
echo "smoke-user-cli-ok"
EOF
    chmod +x /home/orca/.local/bin/smoke-user-cli
    command -v smoke-user-cli
    [ "$(smoke-user-cli)" = "smoke-user-cli-ok" ]
'

echo "[8/10] Verifying startup logs, live pairing, and device commands..."
if ! docker logs "${CONTAINER_NAME}" 2>&1 | grep -qF "wss://smoke.example.com"; then
    echo "FAIL: startup logs did not mention wss://smoke.example.com" >&2
    docker logs "${CONTAINER_NAME}" >&2 || true
    exit 1
fi
pair_out="$(docker exec "${CONTAINER_NAME}" orca-ide pair --address wss://smoke.example.com)"
if ! grep -qE '(wss://smoke\.example\.com|orca://)' <<< "${pair_out}"; then
    echo "FAIL: unexpected pair output" >&2
    exit 1
fi
docker exec "${CONTAINER_NAME}" orca-ide pair devices --environment local >/dev/null
echo "PASS: live pairing and device listing succeeded"

echo "[9/10] Testing graceful SIGTERM shutdown and recreate persistence..."
docker stop -t 15 "${CONTAINER_NAME}" >/dev/null
exit_code="$(docker inspect -f '{{.State.ExitCode}}' "${CONTAINER_NAME}")"
if [ "${exit_code}" != "0" ] && [ "${exit_code}" != "143" ]; then
    echo "FAIL: unexpected exit code on stop: ${exit_code}" >&2
    exit 1
fi
docker rm -f "${CONTAINER_NAME}" >/dev/null
echo "PASS: graceful shutdown exited with ${exit_code}"

docker run -d \
    --name "${RESTART_CONTAINER_NAME}" \
    --init \
    --cap-drop=ALL \
    --security-opt=no-new-privileges:true \
    -e ORCA_PAIRING_ADDRESS=wss://smoke.example.com \
    -e ORCA_PORT=6768 \
    -v "${VOLUME_NAME}:/home/orca" \
    "${IMAGE}" >/dev/null

wait_for_health "${RESTART_CONTAINER_NAME}"
persisted_count="$(docker exec "${RESTART_CONTAINER_NAME}" sh -c 'ls -A /home/orca/.config/orca | wc -l')"
if [ "${persisted_count}" -lt 1 ]; then
    echo "FAIL: /home/orca/.config/orca is empty after restart" >&2
    exit 1
fi
if [ "$(docker exec "${RESTART_CONTAINER_NAME}" smoke-user-cli)" != "smoke-user-cli-ok" ]; then
    echo "FAIL: smoke-user-cli did not resolve on default PATH after container recreate" >&2
    exit 1
fi
docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true \
    -e PATH=/opt/custom/bin:/usr/local/bin:/usr/bin:/bin \
    -v "${VOLUME_NAME}:/home/orca" \
    "${IMAGE}" sh -c '
    case ":${PATH}:" in
        *":/opt/custom/bin:"*) ;;
        *) echo "FAIL: external PATH was lost on recreate" >&2; exit 1 ;;
    esac
    [ "$(smoke-user-cli)" = "smoke-user-cli-ok" ]
'
echo "PASS: restart succeeded with ${persisted_count} persisted items and user CLI preserved"

if [ "${SMOKE_TEST_REAL_AGENTS}" = "true" ]; then
    echo "[10/10] Testing real INSTALL_AGENTS=codex,agy initialization and recreate idempotency..."
    docker volume create "${AGENTS_VOLUME_NAME}" >/dev/null
    docker run -d \
        --name "${AGENTS_CONTAINER_NAME}" \
        --init \
        --cap-drop=ALL \
        --security-opt=no-new-privileges:true \
        -e INSTALL_AGENTS=codex,agy \
        -e ORCA_PAIRING_ADDRESS=wss://smoke.example.com \
        -e ORCA_PORT=6768 \
        -v "${AGENTS_VOLUME_NAME}:/home/orca" \
        "${IMAGE}" >/dev/null

    wait_for_health "${AGENTS_CONTAINER_NAME}" 120
    docker exec "${AGENTS_CONTAINER_NAME}" sh -c '
        set -e
        [ "$(command -v codex)" = "/home/orca/.local/bin/codex" ]
        [ "$(command -v agy)" = "/home/orca/.local/bin/agy" ]
        codex --version
        agy --version
    '
    docker stop -t 15 "${AGENTS_CONTAINER_NAME}" >/dev/null
    docker rm -f "${AGENTS_CONTAINER_NAME}" >/dev/null

    docker run -d \
        --name "${AGENTS_RESTART_CONTAINER_NAME}" \
        --init \
        --cap-drop=ALL \
        --security-opt=no-new-privileges:true \
        -e INSTALL_AGENTS=codex,agy \
        -e ORCA_PAIRING_ADDRESS=wss://smoke.example.com \
        -e ORCA_PORT=6768 \
        -v "${AGENTS_VOLUME_NAME}:/home/orca" \
        "${IMAGE}" >/dev/null

    wait_for_health "${AGENTS_RESTART_CONTAINER_NAME}" 60
    restart_logs="$(docker logs "${AGENTS_RESTART_CONTAINER_NAME}" 2>&1)"
    if ! grep -qF "codex already installed" <<< "${restart_logs}" || ! grep -qF "agy already installed" <<< "${restart_logs}"; then
        echo "FAIL: expected already-installed skip logs on recreate" >&2
        echo "${restart_logs}" >&2
        exit 1
    fi
    docker exec "${AGENTS_RESTART_CONTAINER_NAME}" sh -c 'codex --version && agy --version'
    echo "PASS: real INSTALL_AGENTS=codex,agy initialization and recreate idempotency verified"
else
    echo "[10/10] Skipping real INSTALL_AGENTS network test (set SMOKE_TEST_REAL_AGENTS=true to enable)"
fi
