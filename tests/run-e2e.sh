#!/usr/bin/env bash
# E2E tests for mwaeckerlin/langgraph-agent: API, authentication, graphs,
# threads with PostgreSQL checkpoints, persistence across a restart, and the
# refusal to start without a database.
# Usage: bash tests/run-e2e.sh
set -uo pipefail

cd "$(dirname "$0")/.."
COMPOSE="tests/e2e/docker-compose.yml"

# one run owns one compose project and three images: the name holds the hash of
# the checkout and the process id, so two runs, also of two checkouts, share no
# container, volume, network or image tag
RUN_ID="$(printf '%s' "${PWD}" | sha256sum | cut -c1-8)-$$"
export COMPOSE_PROJECT_NAME="langgraph-agent-e2e-${RUN_ID}"
export E2E_BASE_IMAGE="langgraph-agent-e2e-base:${RUN_ID}"
export E2E_GRAPHS_IMAGE="langgraph-agent-e2e-graphs:${RUN_ID}"
export E2E_TESTER_IMAGE="langgraph-agent-e2e-tester:${RUN_ID}"
_compose() { docker compose -f "$COMPOSE" --profile tester --profile nodb "$@"; }

# only what this run created: its own project (containers, network, state
# volume) and its three images
cleanup() {
    _compose down -v --remove-orphans > /dev/null 2>&1 || true
    docker image rm "${E2E_BASE_IMAGE}" "${E2E_GRAPHS_IMAGE}" "${E2E_TESTER_IMAGE}" > /dev/null 2>&1 || true
}
trap cleanup EXIT

echo "==> Starting database and agents (${COMPOSE_PROJECT_NAME})..."
# the image under test first: every agent but `agent` runs it as it is
if ! BUILD_LOG=$(docker compose -f "$COMPOSE" build base 2>&1); then
    echo "  FAIL  build of the image under test:"
    echo "${BUILD_LOG}" | tail -60
    exit 1
fi
docker compose -f "$COMPOSE" up -d --build --wait db fake-llm agent agent-secret agent-open agent-llm > /dev/null 2>&1

EXIT=0
docker compose -f "$COMPOSE" run --build --rm tester python -u test_api.py before || EXIT=1

docker compose -f "$COMPOSE" restart agent > /dev/null 2>&1
docker compose -f "$COMPOSE" run --rm tester python -u test_api.py after || EXIT=1

echo "==> E2E: start without database"
docker compose -f "$COMPOSE" --profile nodb up agent-nodb > /dev/null 2>&1
CODE=$(docker compose -f "$COMPOSE" --profile nodb ps -a --format '{{.ExitCode}}' agent-nodb)
LOG=$(docker compose -f "$COMPOSE" --profile nodb logs agent-nodb 2>&1)
if [[ "${CODE}" != "0" && "${LOG}" == *"DATABASE_URI is required"* ]]; then
    echo "  PASS  refuses_to_start_without_database"
else
    echo "  FAIL  refuses_to_start_without_database: exit ${CODE}: ${LOG: -400}"
    EXIT=1
fi

if [[ ${EXIT} -ne 0 ]]; then
    echo "==> agent logs:"
    docker compose -f "$COMPOSE" logs agent agent-secret agent-open agent-llm 2>&1 | tail -120
fi
exit ${EXIT}
