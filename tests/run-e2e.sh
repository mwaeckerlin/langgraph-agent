#!/usr/bin/env bash
# E2E tests for mwaeckerlin/langgraph-agent: API, authentication, graphs,
# threads with PostgreSQL checkpoints, persistence across a restart, and the
# refusal to start without a database.
# Usage: bash tests/run-e2e.sh
set -uo pipefail

cd "$(dirname "$0")/.."
COMPOSE="tests/e2e/docker-compose.yml"

# the project, the images and the lock of this checkout (tests/stack.sh); two
# checkouts share no project, volume, network or image
source tests/stack.sh
stack_use langgraph-agent-e2e base graphs tester
STACK_COMPOSE=(docker compose -f "$COMPOSE" --profile tester --profile nodb)
stack_start
# the stack and its images are removed at the end, also when the run failed; a
# removal that fails fails a successful run
trap stack_exit EXIT

echo "==> Starting database and agents (${COMPOSE_PROJECT_NAME})..."
# the image under test first: every agent but `agent` runs it as it is
if ! BUILD_LOG=$(docker compose -f "$COMPOSE" build base 2>&1); then
    echo "  FAIL  build of the image under test:"
    echo "${BUILD_LOG}" | tail -60
    exit 1
fi
if ! UP_LOG=$(docker compose -f "$COMPOSE" up -d --build --wait db fake-llm agent agent-secret agent-open agent-llm 2>&1); then
    echo "FAIL: the stack did not start, so no test runs"
    echo "${UP_LOG}"
    exit 1
fi

EXIT=0
docker compose -f "$COMPOSE" run --build --rm tester python -u test_api.py before || EXIT=1

if ! RESTART_LOG=$(docker compose -f "$COMPOSE" restart agent 2>&1); then
    echo "FAIL: the agent could not be restarted, so no test runs"
    echo "${RESTART_LOG}"
    exit 1
fi
docker compose -f "$COMPOSE" run --rm tester python -u test_api.py after || EXIT=1

echo "==> E2E: start without database"
docker compose -f "$COMPOSE" --profile nodb up agent-nodb > /dev/null 2>&1
# the refusal counts only from an exit code and a log that could be read, and an
# exit code that is a number other than 0
if ! CODE=$(docker compose -f "$COMPOSE" --profile nodb ps -a --format '{{.ExitCode}}' agent-nodb 2>&1); then
    echo "  FAIL  refuses_to_start_without_database: the exit code of agent-nodb could not be read: ${CODE}"
    EXIT=1
elif ! LOG=$(docker compose -f "$COMPOSE" --profile nodb logs agent-nodb 2>&1); then
    echo "  FAIL  refuses_to_start_without_database: the log of agent-nodb could not be read: $(tail -c 400 <<< "${LOG}")"
    EXIT=1
elif [[ "${CODE}" =~ ^[0-9]+$ && "${CODE}" != "0" && "${LOG}" == *"DATABASE_URI is required"* ]]; then
    echo "  PASS  refuses_to_start_without_database"
else
    echo "  FAIL  refuses_to_start_without_database: exit «${CODE}»: $(tail -c 400 <<< "${LOG}")"
    EXIT=1
fi

if [[ ${EXIT} -ne 0 ]]; then
    echo "==> agent logs:"
    docker compose -f "$COMPOSE" logs agent agent-secret agent-open agent-llm 2>&1 | tail -120
fi
exit ${EXIT}
