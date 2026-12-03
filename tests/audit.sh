#!/usr/bin/env bash
# Audit of the Python packages with pip-audit in a throwaway container:
#
#   - requirements.txt, unpinned, as pip resolves it at the time of the audit
#   - every package the built image carries, listed from the image itself
#
# The test stack installs nothing with pip: its tester runs on the standard
# library of python:3.12-slim. The image comes from tests/with-image.sh:
# `npm run test:audit`. build/audit/ keeps the complete JSON report of each
# audit, its messages and its exit status, and the package list of the image.
# The audit image has a tag of this checkout and is removed at the end, also
# after INT or TERM; a removal that fails turns a passed audit red, a failed
# audit keeps its status.
# Usage: tests/audit.sh <image>
set -uo pipefail
cd "$(dirname "$0")/.."
source tests/stack.sh

IMAGE="${1:?usage: tests/audit.sh <image>, run through npm run test:audit}"
AUDIT_IMAGE="langgraph-agent:audit-${E2E_OWNER}"
OUT=build/audit
# the containers of the audit carry the label of the check run of tests/with-image.sh
LABELS=(--label "claude.machine-run=${PACTA_LOCK_HOLDER_MACHINE:-}" --label "${E2E_LABEL}=${E2E_OWNER}"
    --label "langgraph-agent.check-run=${E2E_CHECK_RUN:?run the audit through npm run test:audit}")

finish() {
    local status="$1"
    # no second run of finish, and a further INT or TERM neither ends the
    # cleanup nor frees the lock before it ended
    trap - EXIT
    trap '' INT TERM
    if ! check_run_down "${E2E_CHECK_RUN}"; then
        echo "==> Audit results: the containers of the check run ${E2E_CHECK_RUN} could not be removed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    if ! images_down "${AUDIT_IMAGE}"; then
        echo "==> Audit results: the audit image ${AUDIT_IMAGE} could not be removed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    exit "${status}"
}
trap 'finish $?' EXIT
trap 'finish 130' INT
trap 'finish 143' TERM

mkdir -p "${OUT}"
rm -f "${OUT}"/*.json "${OUT}"/*.log "${OUT}"/*.status "${OUT}/installed.txt"
echo "==> Audit: pip-audit over requirements.txt and the packages of ${IMAGE}"
# the metadata lists them, because the image carries no pip; the image of
# mwaeckerlin/python has an empty PATH and its interpreter at /usr/bin/python
if ! docker run --rm "${LABELS[@]}" --network none --entrypoint /usr/bin/python "${IMAGE}" -c \
    'import importlib.metadata as m; print("\n".join(sorted({d.metadata["Name"] + "==" + d.version for d in m.distributions()})))' \
    > "${OUT}/installed.txt"; then
    echo "==> Audit results: the packages of ${IMAGE} could not be listed"
    exit 1
fi
echo "        packages in the image: $(wc -l < "${OUT}/installed.txt")"
if ! docker build --quiet --build-context main=. --build-context installed="${OUT}" \
        -f tests/audit/Dockerfile -t "${AUDIT_IMAGE}" tests/audit > /dev/null; then
    echo "==> Audit results: the audit image could not be built"
    exit 1
fi

# audit <name> <pip-audit argument>…: build/audit/<name>.json, .log and .status
STATUS=0
audit() {
    local name="$1" status skipped
    shift
    docker run --rm "${LABELS[@]}" "${AUDIT_IMAGE}" pip-audit --format json --progress-spinner off "$@" \
        > "${OUT}/${name}.json" 2> "${OUT}/${name}.log"
    status=$?
    echo "${status}" > "${OUT}/${name}.status"
    # pip-audit ends with 1 where it found a vulnerability; a report counts only when it is JSON
    if ! jq -e '.dependencies | type == "array"' "${OUT}/${name}.json" > /dev/null 2>&1; then
        echo "  FAIL  ${name}: no report, pip-audit ended with ${status}: $(tail -c 400 "${OUT}/${name}.log")"
        STATUS=1
    elif [[ ${status} -ne 0 ]]; then
        echo "  FAIL  ${name}: $(jq -r '[.dependencies[] | select(.vulns | length > 0) | "\(.name) \(.version): \([.vulns[].id] | join(","))"] | join("; ")' "${OUT}/${name}.json")"
        STATUS=1
    # a package pip-audit skipped, such as one it could not find, was not audited
    elif ! skipped=$(jq -r '[.dependencies[] | select(has("skip_reason")) | "\(.name): \(.skip_reason)"] | join("; ")' "${OUT}/${name}.json"); then
        echo "  FAIL  ${name}: the report could not be read"
        STATUS=1
    elif [[ -n "${skipped}" ]]; then
        echo "  FAIL  ${name}: not audited: ${skipped}"
        STATUS=1
    else
        echo "  PASS  ${name}: $(jq '.dependencies | length' "${OUT}/${name}.json") packages without a known vulnerability"
    fi
}
audit requirements -r requirements.txt
# the packages of the image are exact versions already, so nothing is resolved
audit installed --no-deps --disable-pip -r installed.txt

echo "==> Audit results in ${OUT}/"
exit "${STATUS}"
