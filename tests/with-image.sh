#!/usr/bin/env bash
# Runs a check script against an image built for this checkout alone.
#
# The image contract runs the image it gets. The product tag
# mwaeckerlin/langgraph-agent is shared by every checkout and every build on
# this machine, so another build could replace it between the build and the
# check. This script builds the Dockerfile of the checkout under the tag
# langgraph-agent:check-<owner> (tests/stack.sh), hands that tag to the check
# script as its argument, and removes it afterwards, also after INT or TERM; a
# removal that fails turns a passed check red, a failed or interrupted check
# keeps its status. One check of a checkout runs at a time, under the lock
# langgraph-agent-check, from the build to the end of the removal. The build
# for publication (`npm run build`) is not touched.
#
# Usage: tests/with-image.sh <check script>

set -uo pipefail
cd "$(dirname "$0")/.."
SCRIPT="${1:?usage: tests/with-image.sh <check script>}"
source tests/stack.sh
TAG="langgraph-agent:check-${E2E_OWNER}"
# the id of this check run: the check labels its containers with it (tests/image-contract.sh)
export E2E_CHECK_RUN="${E2E_OWNER}-$$"

# finish <status>: removes the image and exits; a removal that fails turns
# status 0 into 1, every other status stays
finish() {
    local status="$1"
    # no second run of finish, and a further INT or TERM neither ends the
    # cleanup nor frees the lock before it ended
    trap - EXIT
    trap '' INT TERM
    if ! check_run_down "${E2E_CHECK_RUN}"; then
        echo "FAIL  the containers of the check run ${E2E_CHECK_RUN} could not be removed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    if ! images_down "${TAG}"; then
        echo "FAIL  the image ${TAG} could not be removed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    exit "${status}"
}

stack_lock langgraph-agent-check
# registered before the build, so an interrupted build or check removes the image too
trap 'finish $?' EXIT
trap 'finish 130' INT
trap 'finish 143' TERM
if ! docker build --quiet --tag "${TAG}" . > /dev/null; then
    echo "FAIL  the image ${TAG} of this checkout could not be built"
    exit 1
fi
bash "${SCRIPT}" "${TAG}"
exit $?
