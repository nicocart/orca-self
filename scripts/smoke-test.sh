#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?Usage: smoke-test.sh <image-ref> [expected-version]}"
EXPECTED_VERSION="${2:-}"

CONTAINER_NAME="orca-smoke-$$"
RESTART_CONTAINER_NAME="orca-smoke-restart-$$"
VOLUME_NAME="orca-smoke-vol-$$"

cleanup() {
    docker rm -f "${CONTAINER_NAME}" "${RESTART_CONTAINER_NAME}" >/dev/null 2>&1 || true
    docker volume rm -f "${VOLUME_NAME}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

wait_for_health() {
    local name="$1"
    local attempts=45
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

echo "[1/9] Checking orca-ide --version..."
version_out="$(docker run --rm "${IMAGE}" orca-ide --version)"
echo "  version: ${version_out}"
if [ -n "${EXPECTED_VERSION}" ] && ! grep -qF "${EXPECTED_VERSION}" <<< "${version_out}"; then
    echo "FAIL: expected version ${EXPECTED_VERSION}, got: ${version_out}" >&2
    exit 1
fi

echo "[2/9] Checking pre-installed generic dependencies and absence of Node/agent CLIs..."
docker run --rm "${IMAGE}" sh -c '
    set -e
    gh --version
    python3 --version
    uv --version
    uvx --version
    git --version
    curl --version
    jq --version
    for cmd in node npm codex agy; do
        if command -v "${cmd}" >/dev/null 2>&1; then
            echo "FAIL: unexpected pre-installed command: ${cmd}" >&2
            exit 1
        fi
    done
'

echo "[3/9] Checking non-root UID and PATH handling under hardened flags..."
uid_out="$(docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true "${IMAGE}" id -u)"
if [ "${uid_out}" != "1000" ]; then
    echo "FAIL: expected uid 1000, got: ${uid_out}" >&2
    exit 1
fi
docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true "${IMAGE}" sh -c '
    case ":${PATH}:" in
        *":/home/orca/.local/bin:"*) ;;
        *) echo "FAIL: default PATH missing /home/orca/.local/bin: ${PATH}" >&2; exit 1 ;;
    esac
    case ":${PATH}:" in
        *":/opt/orca-server/bin:"*) ;;
        *) echo "FAIL: default PATH missing /opt/orca-server/bin: ${PATH}" >&2; exit 1 ;;
    esac
'
docker run --rm --cap-drop=ALL --security-opt=no-new-privileges:true \
    -e PATH=/opt/custom/bin:/usr/local/bin:/usr/bin:/bin \
    "${IMAGE}" sh -c '
    for expected in /opt/custom/bin /home/orca/.local/bin /opt/orca-server/bin; do
        case ":${PATH}:" in
            *":${expected}:"*) ;;
            *) echo "FAIL: overridden PATH missing ${expected}: ${PATH}" >&2; exit 1 ;;
        esac
    done
'

echo "[4/9] Creating volume and starting hardened container..."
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

echo "[5/9] Waiting for healthcheck and verifying ~/.local/bin..."
wait_for_health "${CONTAINER_NAME}"
docker exec "${CONTAINER_NAME}" test -d /home/orca/.local/bin
docker exec "${CONTAINER_NAME}" test -w /home/orca/.local/bin

echo "[6/9] Simulating user standalone CLI installation in persistent Home..."
docker exec "${CONTAINER_NAME}" sh -c '
    cat <<'\''EOF'\'' > /home/orca/.local/bin/smoke-user-cli
#!/bin/sh
echo "smoke-user-cli-ok"
EOF
    chmod +x /home/orca/.local/bin/smoke-user-cli
    command -v smoke-user-cli
    [ "$(smoke-user-cli)" = "smoke-user-cli-ok" ]
'

echo "[7/9] Verifying startup logs, live pairing, and device commands..."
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

echo "[8/9] Testing graceful SIGTERM shutdown..."
docker stop -t 15 "${CONTAINER_NAME}" >/dev/null
exit_code="$(docker inspect -f '{{.State.ExitCode}}' "${CONTAINER_NAME}")"
if [ "${exit_code}" != "0" ] && [ "${exit_code}" != "143" ]; then
    echo "FAIL: unexpected exit code on stop: ${exit_code}" >&2
    exit 1
fi
docker rm -f "${CONTAINER_NAME}" >/dev/null
echo "PASS: graceful shutdown exited with ${exit_code}"

echo "[9/9] Testing persistence, lock release, and user CLI resolution after recreate..."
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
