#!/usr/bin/env bash
# Ownership contract of tests/stack.sh, tests/run-e2e.sh and tests/with-image.sh,
# with a fake `docker` first in PATH: a stack is changed only when its
# containers were listed and every one carries this checkout's owner label, only
# while the lock of the stack is free; a failed removal at the start stops the
# run before it starts the stack, a stack that does not start runs no test, a
# failed removal of the stack or of an image at the end turns a green run red,
# and a red run keeps its status. The image contract checks a build of this
# checkout under its own tag and takes only the status 127 of docker run as the
# absence of a program. The fake docker records its calls and answers the run
# as its stack would; no stack is started. The rendered compose file comes from
# the real `docker compose config`, which starts nothing.
#
# Usage: tests/stack-ownership.sh

set -uo pipefail
ROOT="$(dirname "$(dirname "$(realpath "$0")")")"
OWNER="$(printf '%s' "${ROOT}" | sha256sum | cut -c1-8)"
STACK=langgraph-agent-e2e
STACK_TAGS=("${STACK}:base-${OWNER}" "${STACK}:graphs-${OWNER}" "${STACK}:tester-${OWNER}")
CHECK_TAG="langgraph-agent:check-${OWNER}"
REAL_DOCKER="$(command -v docker)"
# far above the seconds a run with the fake docker takes, far below a hang
LIMIT=120

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
mkdir "${WORK}/bin"
cat > "${WORK}/bin/docker" << 'FAKE'
#!/usr/bin/env bash
echo "$* [project=${COMPOSE_PROJECT_NAME:-}]" >> "${FAKE_DOCKER_LOG}"
# FAKE_HANG=<words>: the first call whose arguments hold the words waits
# FAKE_HANG_SECONDS (8), the work during which a first signal arrives;
# FAKE_SLOW_CLEANUP=<dir>: the first removal of an image, a container or a stack
# after it takes FAKE_SLOW_SECONDS (10) and leaves the times it started and
# ended in <dir>, so a second signal meets it
if [[ -n "${FAKE_HANG:-}" && " $* " == *" ${FAKE_HANG} "* && ! -e "${FAKE_SLOW_CLEANUP}/hanging" ]]; then
    : > "${FAKE_SLOW_CLEANUP}/hanging"
    sleep "${FAKE_HANG_SECONDS:-8}"
    exit 0
fi
if [[ -n "${FAKE_SLOW_CLEANUP:-}" && -e "${FAKE_SLOW_CLEANUP}/hanging" && ! -e "${FAKE_SLOW_CLEANUP}/started" ]] \
    && [[ "$1 $2" == "image rm" || "$1 $2" == "rm -fv" || ( "$1" == compose && " $* " == *" down "* ) ]]; then
    date +%s%N > "${FAKE_SLOW_CLEANUP}/started"
    sleep "${FAKE_SLOW_SECONDS:-10}"
    date +%s%N > "${FAKE_SLOW_CLEANUP}/ended"
fi
# compose refuses a file whose required variable ${VAR:?message} is unset or empty
if [[ "$1" == compose ]]; then
    previous=""
    for argument in "$@"; do
        if [[ "${previous}" == -f && -f "${argument}" ]]; then
            for required in $(grep -o -E '\$\{[A-Za-z_0-9]+:\?' "${argument}"); do
                required="${required#\$\{}"
                required="${required%:\?}"
                if [[ -z "${!required:-}" ]]; then
                    echo "required variable ${required} is missing a value" >&2
                    exit 1
                fi
            done
        fi
        previous="${argument}"
    done
fi
# late: only once the stack was started, at the cleanup of the end
started() { grep -q -E '^(compose .* up |build )' "${FAKE_DOCKER_LOG}"; }
# the containers of one check run of the image contract
if [[ "$1" == ps && " $* " == *"label=langgraph-agent.check-run="* ]]; then
    case "${FAKE_CHECK_LEFTOVER:-}" in
        fail) exit 1 ;;
        one) printf '%064d\n' 4 ;;
    esac
    exit 0
fi
if [[ "$1" == rm ]]; then
    [[ "${FAKE_CONTAINER_RM:-}" == fail ]] && exit 1
    exit 0
fi
# a probe of the image contract that is still running when the case interrupts it
if [[ "$1" == run && "${FAKE_RUN_STATUS:-}" == hang ]]; then
    sleep 60
    exit 0
fi
# the exit code of agent-nodb: its refusal, a listing that fails, or a container that still runs
if [[ "$1" == compose && " $* " == *" ps -a "* ]]; then
    case "${FAKE_NODB_PS:-}" in
        fail) exit 1 ;;
        running) echo 0 ;;
        *) echo 1 ;;
    esac
    exit 0
fi
# the volumes and networks of the stack, as listed by project label or by name;
# FAKE_VIA=label or name answers only that query, the other one lists nothing;
# substring is a volume or network of another owner that the name filter finds
# because docker matches it anywhere in a name
if [[ "$1 $2" == "volume ls" || "$1 $2" == "network ls" ]]; then
    if [[ "$1" == volume ]]; then mode="${FAKE_VOLUMES:-}" name="${COMPOSE_PROJECT_NAME:-x}_state"; else mode="${FAKE_NETWORKS:-}" name="${COMPOSE_PROJECT_NAME:-x}_default"; fi
    if [[ " $* " == *" label=com.docker.compose.project="* ]]; then query=label; else query=name; fi
    [[ -n "${FAKE_VIA:-}" && "${FAKE_VIA}" != "${query}" ]] && exit 0
    case "${mode}" in
        fail) exit 1 ;;
        own) echo "${name} ${FAKE_OWNER}" ;;
        foreign) echo "${name} ffffffff" ;;
        unlabelled) echo "${name} " ;;
        mixed) echo "${name} ${FAKE_OWNER}"; echo "${name}2 " ;;
        substring) [[ "${query}" == name ]] && echo "backup_${name} ffffffff" ;;
    esac
    exit 0
fi
# a build that is still running when the case interrupts tests/with-image.sh
if [[ "$1" == build && "${FAKE_BUILD:-}" == hang ]]; then
    sleep 60
    exit 0
fi
if [[ "$1" == ps ]]; then
    case "${FAKE_PS:-own}" in
        fail) exit 1 ;;
        own) echo "a1 ${FAKE_OWNER}" ;;
        foreign) echo "a1 ffffffff" ;;
        unlabelled) echo "a1 " ;;
        mixed) echo "a1 ${FAKE_OWNER}"; echo "a2 " ;;
    esac
    exit 0
fi
if [[ "$1" == compose && " $* " == *" down "* ]]; then
    case "${FAKE_DOWN:-}" in
        fail) exit 1 ;;
        second) [[ $(grep -c ' down ' "${FAKE_DOCKER_LOG}") -ge 2 ]] && exit 1 ;;
    esac
    exit 0
fi
if [[ "$1 $2" == "image ls" ]]; then
    case "${FAKE_LS:-}" in
        fail) exit 1 ;;
        late) started && exit 1 ;;
        absent) exit 0 ;;
    esac
    echo "0123456789ab"
    exit 0
fi
if [[ "$1 $2" == "image rm" ]]; then
    [[ "${FAKE_RM:-}" == late ]] && started && exit 1
    exit 0
fi
if [[ "$1" == build ]]; then
    [[ "${FAKE_BUILD:-}" == fail ]] && exit 1
    exit 0
fi
# docker run of the image contract ends with the status the case sets
if [[ "$1" == run ]]; then
    exit "${FAKE_RUN_STATUS:-127}"
fi
# the stack as tests/run-e2e.sh sees it
if [[ "$1" == compose && " $* " == *" up -d "* && "${FAKE_COMPOSE_FAIL:-}" == up ]]; then
    echo "dependency failed to start: container db is unhealthy"
    exit 1
fi
if [[ "$1" == compose && " $* " == *" restart "* && "${FAKE_COMPOSE_FAIL:-}" == restart ]]; then
    echo "Error response from daemon: the container agent could not be restarted"
    exit 1
fi
if [[ "$1" == compose && " $* " == *" run "* && "${FAKE_TESTER:-}" == fail ]]; then
    exit 1
fi
if [[ "$1" == compose && " $* " == *" ps -a "* ]]; then
    echo 1
elif [[ "$1" == compose && " $* " == *" logs "* ]]; then
    echo "DATABASE_URI is required"
fi
exit 0
FAKE
chmod +x "${WORK}/bin/docker"
export PATH="${WORK}/bin:${PATH}"
export FAKE_DOCKER_LOG="${WORK}/docker.log"
export FAKE_OWNER="${OWNER}"
export E2E_LOCK_DIR="${WORK}/locks"
unset FAKE_PS FAKE_DOWN FAKE_LS FAKE_RM FAKE_BUILD FAKE_RUN_STATUS FAKE_COMPOSE_FAIL FAKE_TESTER FAKE_VOLUMES FAKE_NETWORKS \
    FAKE_CHECK_LEFTOVER FAKE_CONTAINER_RM FAKE_NODB_PS FAKE_VIA

# a command of the fake log that changes a stack
_changed() { grep -q -E '^compose .* (down|up|run|build|create|rm|kill|start|restart|exec)( |$)' "${FAKE_DOCKER_LOG}"; }
# a command of the fake log that starts a stack
_started() { grep -q -E '^compose .* (up|run|build|create|start|exec)( |$)' "${FAKE_DOCKER_LOG}"; }
_downs() { grep -c -E '^compose .* down ' "${FAKE_DOCKER_LOG}"; }
_log() { tail -n 20 "${FAKE_DOCKER_LOG}"; }
_end() { tail -c 300 <<< "$1"; }

# _runner: tests/run-e2e.sh with the FAKE_* settings of the caller; sets STATUS and OUTPUT
_runner() {
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(timeout "${LIMIT}" bash "${ROOT}/tests/run-e2e.sh" 2>&1)
    STATUS=$?
}
# _image: npm run test:image as package.json runs it, with the FAKE_* settings of the caller
_image() {
    : > "${FAKE_DOCKER_LOG}"
    local command
    command=$(node -e 'process.stdout.write(require(process.argv[1]).scripts["test:image"])' "${ROOT}/package.json")
    OUTPUT=$(cd "${ROOT}" && timeout "${LIMIT}" bash -c "${command}" 2>&1)
    STATUS=$?
}

echo "==> Ownership contract: tests/stack.sh, tests/run-e2e.sh and tests/with-image.sh"

# the runner keeps a stack it cannot list, or one with a container of another owner or of none
for listing in fail foreign unlabelled mixed; do
    FAKE_PS="${listing}" _runner
    if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"could not be listed"* || "${OUTPUT}" == *"another owner"* ]]; then
        _pass "runner_keeps_the_stack_on_a_${listing}_listing"
    else
        _fail "runner_keeps_the_stack_on_a_${listing}_listing" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi
done

# a stack without containers whose volume or network belongs to another owner,
# to none, to both, or cannot be listed, is kept: nothing is removed and the run
# refuses; found by the project label alone or by the name alone
for kind in VOLUMES NETWORKS; do
    for via in label name; do
        for mode in foreign unlabelled mixed fail; do
            name="runner_keeps_a_stack_with_a_${mode}_${kind,,}"
            name="${name%s}_by_${via}"
            : > "${FAKE_DOCKER_LOG}"
            OUTPUT=$(env FAKE_PS=none "FAKE_${kind}=${mode}" FAKE_VIA="${via}" timeout "${LIMIT}" bash "${ROOT}/tests/run-e2e.sh" 2>&1)
            STATUS=$?
            if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"could not be listed"* || "${OUTPUT}" == *"another owner, or of none"* ]]; then
                _pass "${name}"
            else
                _fail "${name}" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
            fi
        done
    done
    # the name filter of docker also finds backup_<project>_… of another owner,
    # which is no part of the stack: the run removes its stack
    name="${kind,,}"
    name="runner_ignores_a_${name%s}_that_only_contains_the_project_name"
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env FAKE_PS=none "FAKE_${kind}=substring" timeout "${LIMIT}" bash "${ROOT}/tests/run-e2e.sh" 2>&1)
    STATUS=$?
    if [[ ${STATUS} -eq 0 && $(_downs) -eq 2 ]]; then
        _pass "${name}"
    else
        _fail "${name}" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi
done
FAKE_PS=none FAKE_VOLUMES=own FAKE_NETWORKS=own _runner
if [[ ${STATUS} -eq 0 && $(_downs) -eq 2 ]] && grep -q -E "^volume ls --filter name=${STACK}-${OWNER}_ " "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^network ls --filter label=com.docker.compose.project=${STACK}-${OWNER} " "${FAKE_DOCKER_LOG}"; then
    _pass "a_stack_of_own_volumes_and_networks_is_removed"
else
    _fail "a_stack_of_own_volumes_and_networks_is_removed" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi

# tests/with-image.sh interrupted by TERM during the build or the check (timeout
# sends it to the process group of the wrapper): the private tag is removed and
# the status of the interruption stays; 10 s is far above the time the wrapper
# needs to reach its build or its check, and far below the 60 s they hang
mkdir -p "${WORK}/checks"
printf '#!/usr/bin/env bash\nsleep 60\n' > "${WORK}/checks/hang.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "${WORK}/checks/green.sh"
for entry in "FAKE_BUILD=hang:${WORK}/checks/green.sh:build" "FAKE_BUILD=:${WORK}/checks/hang.sh:check"; do
    IFS=: read -r setting check where <<< "${entry}"
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env "${setting}" timeout --preserve-status -s TERM 10 bash "${ROOT}/tests/with-image.sh" "${check}" 2>&1)
    STATUS=$?
    if [[ ${STATUS} -eq 143 ]] && grep -q -F "image rm ${CHECK_TAG} " "${FAKE_DOCKER_LOG}"; then
        _pass "with_image_interrupted_during_the_${where}_removes_its_image_and_exits_143"
    else
        _fail "with_image_interrupted_during_the_${where}_removes_its_image_and_exits_143" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi
done

# a removal that fails at the start stops the run before it starts the stack
FAKE_DOWN=fail _runner
if [[ ${STATUS} -ne 0 && $(_downs) -eq 1 && "${OUTPUT}" == *"nothing starts"* ]] && ! _started; then
    _pass "runner_does_not_start_after_a_failed_removal"
else
    _fail "runner_does_not_start_after_a_failed_removal" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi

# a stack that does not start runs no test: the message and the output of compose, no run, exec or logs
FAKE_COMPOSE_FAIL=up _runner
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL: the stack did not start, so no test runs"* && "${OUTPUT}" == *"container db is unhealthy"* ]] \
    && ! grep -q -E '^compose .* (run|exec|logs|restart) ' "${FAKE_DOCKER_LOG}"; then
    _pass "runner_runs_no_test_when_the_stack_does_not_start"
else
    _fail "runner_runs_no_test_when_the_stack_does_not_start" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi

# an agent that cannot be restarted runs no test after it: the message and the
# output of compose, and no run, exec or logs after the restart
FAKE_COMPOSE_FAIL=restart _runner
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL: the agent could not be restarted, so no test runs"* && "${OUTPUT}" == *"the container agent could not be restarted"* ]] \
    && grep -q -E '^compose .* restart agent ' "${FAKE_DOCKER_LOG}" \
    && ! sed -n '/ restart agent /,$p' "${FAKE_DOCKER_LOG}" | grep -q -E '^compose .* (run|exec|logs) '; then
    _pass "runner_runs_no_test_when_the_agent_does_not_restart"
else
    _fail "runner_runs_no_test_when_the_agent_does_not_restart" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi

# a green run removes its stack at the start and at the end, and its images after it
_runner
REMOVED=yes
for tag in "${STACK_TAGS[@]}"; do
    grep -q -F "image ls --quiet --filter reference=${tag} " "${FAKE_DOCKER_LOG}" && grep -q -F "image rm ${tag} " "${FAKE_DOCKER_LOG}" || REMOVED=""
done
if [[ ${STATUS} -eq 0 && $(_downs) -eq 2 && -n "${REMOVED}" ]] \
    && grep -q -E "^compose -f tests/e2e/docker-compose.yml --profile tester --profile nodb down --volumes --remove-orphans \[project=${STACK}-${OWNER}\]" "${FAKE_DOCKER_LOG}"; then
    _pass "green_run_removes_its_stack_and_its_images"
else
    _fail "green_run_removes_its_stack_and_its_images" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi
FAKE_DOWN=second _runner
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* && "${OUTPUT}" != *"  FAIL  refuses"* ]]; then
    _pass "green_run_fails_when_the_final_removal_fails"
else
    _fail "green_run_fails_when_the_final_removal_fails" "exit ${STATUS}: $(_end "${OUTPUT}")"
fi
for setting in FAKE_RM FAKE_LS; do
    export "${setting}=late"
    _runner
    unset "${setting}"
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* ]]; then
        _pass "green_run_fails_when_${setting#FAKE_}_of_an_image_fails"
    else
        _fail "green_run_fails_when_${setting#FAKE_}_of_an_image_fails" "exit ${STATUS}: $(_end "${OUTPUT}")"
    fi
done
FAKE_LS=absent _runner
if [[ ${STATUS} -eq 0 ]] && grep -q -F "image ls --quiet --filter reference=${STACK_TAGS[0]} " "${FAKE_DOCKER_LOG}" && ! grep -q '^image rm ' "${FAKE_DOCKER_LOG}"; then
    _pass "absent_images_leave_a_green_run_green"
else
    _fail "absent_images_leave_a_green_run_green" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi
FAKE_TESTER=fail FAKE_DOWN=second _runner
if [[ ${STATUS} -eq 1 && "${OUTPUT}" == *"could not be removed"* ]]; then
    _pass "red_run_stays_red_when_the_final_removal_fails"
else
    _fail "red_run_stays_red_when_the_final_removal_fails" "exit ${STATUS}: $(_end "${OUTPUT}")"
fi

# the image contract checks a build of this checkout under its own tag and removes it
_image
if [[ ${STATUS} -eq 0 ]] && grep -q -F "build --quiet --tag ${CHECK_TAG} . " "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^run --rm --pull=never .*--label langgraph-agent.check-run=${OWNER}-[0-9]+ --entrypoint /bin/sh ${CHECK_TAG} " "${FAKE_DOCKER_LOG}" \
    && grep -q -F "image rm ${CHECK_TAG} " "${FAKE_DOCKER_LOG}" && ! grep -q -F "mwaeckerlin/langgraph-agent" "${FAKE_DOCKER_LOG}" \
    && ! grep -q -E '^compose ' "${FAKE_DOCKER_LOG}"; then
    _pass "image_contract_checks_and_removes_a_private_build_and_never_the_product_tag"
else
    _fail "image_contract_checks_and_removes_a_private_build_and_never_the_product_tag" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi
FAKE_RM=late _image
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* ]]; then
    _pass "image_contract_fails_when_its_image_cannot_be_removed"
else
    _fail "image_contract_fails_when_its_image_cannot_be_removed" "exit ${STATUS}: $(_end "${OUTPUT}")"
fi
FAKE_RUN_STATUS=0 FAKE_RM=late _image
if [[ ${STATUS} -eq 1 && "${OUTPUT}" == *"/bin/sh exists"* && "${OUTPUT}" == *"could not be removed"* ]]; then
    _pass "red_image_contract_stays_red_when_its_image_cannot_be_removed"
else
    _fail "red_image_contract_stays_red_when_its_image_cannot_be_removed" "exit ${STATUS}: $(_end "${OUTPUT}")"
fi
FAKE_LS=absent _image
if [[ ${STATUS} -eq 0 ]] && grep -q -F "image ls --quiet --filter reference=${CHECK_TAG} " "${FAKE_DOCKER_LOG}" && ! grep -q '^image rm ' "${FAKE_DOCKER_LOG}"; then
    _pass "image_contract_removes_no_image_that_is_absent"
else
    _fail "image_contract_removes_no_image_that_is_absent" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi
FAKE_BUILD=fail _image
if [[ ${STATUS} -ne 0 ]] && ! grep -q '^run ' "${FAKE_DOCKER_LOG}"; then
    _pass "image_contract_checks_nothing_after_a_failed_build"
else
    _fail "image_contract_checks_nothing_after_a_failed_build" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi

# only the status 127 of docker run shows that a program is absent; 0 means it
# ran, 126 can be a file that exists but cannot be run, 125 is a failure of docker
# the contract ends 0 for 127 alone and non-zero for 126, 125 and 0
for status in 127 126 125 0; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(FAKE_RUN_STATUS="${status}" timeout "${LIMIT}" bash "${ROOT}/tests/image-contract.sh" probe-image 2>&1)
    RESULT=$?
    case "${status}" in
        127) expected="  PASS  probe-image_no_sh"; result_ok=$([[ ${RESULT} -eq 0 ]] && echo yes) ;;
        126|125) expected="  FAIL  probe-image_no_sh: docker run ended with status ${status}"; result_ok=$([[ ${RESULT} -ne 0 ]] && echo yes) ;;
        0) expected="  FAIL  probe-image_no_sh: /bin/sh exists"; result_ok=$([[ ${RESULT} -ne 0 ]] && echo yes) ;;
    esac
    if [[ "${OUTPUT}" == *"${expected}"* && -n "${result_ok}" ]] \
        && [[ $(grep -c -E "^run --rm --pull=never --label claude.machine-run=[^ ]* --label langgraph-agent.e2e-owner=${OWNER} --label langgraph-agent.check-run=${OWNER}-" "${FAKE_DOCKER_LOG}") -eq 4 ]]; then
        _pass "image_contract_reads_status_${status}_of_docker_run_correctly_and_exits_${RESULT}"
    else
        _fail "image_contract_reads_status_${status}_of_docker_run_correctly" "exit ${RESULT}: $(_end "${OUTPUT}")"
    fi
done
# a probe left by an interruption is found by the owner and the check run and
# removed by its id; the contract keeps the status of the interruption, and a
# listing or removal that fails turns a green contract red; 10 s is far above the
# time the contract needs to reach its first probe, far below the 60 s it hangs
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(FAKE_RUN_STATUS=hang FAKE_CHECK_LEFTOVER=one timeout --preserve-status -s TERM 10 bash "${ROOT}/tests/image-contract.sh" probe-image 2>&1)
RESULT=$?
if [[ ${RESULT} -eq 143 ]] && grep -q -E "^ps -a --no-trunc --quiet --filter label=langgraph-agent.e2e-owner=${OWNER} --filter label=langgraph-agent.check-run=${OWNER}-" "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^rm -fv $(printf '%064d' 4) " "${FAKE_DOCKER_LOG}"; then
    _pass "image_contract_interrupted_removes_its_probe_by_id_and_exits_143"
else
    _fail "image_contract_interrupted_removes_its_probe_by_id_and_exits_143" "exit ${RESULT}: $(_end "${OUTPUT}"); $(_log)"
fi
for setting in FAKE_CHECK_LEFTOVER=fail "FAKE_CHECK_LEFTOVER=one FAKE_CONTAINER_RM=fail"; do
    OUTPUT=$(env FAKE_RUN_STATUS=127 ${setting} timeout "${LIMIT}" bash "${ROOT}/tests/image-contract.sh" probe-image 2>&1)
    RESULT=$?
    name="green_image_contract_fails_when_${setting// /_}"
    name="${name//[^A-Za-z0-9_]/_}"
    if [[ ${RESULT} -eq 1 && "${OUTPUT}" == *"Image contract results: 4 passed, 0 failed"* && "${OUTPUT}" == *"FAIL  probe_containers_removed"* ]]; then
        _pass "${name}"
    else
        _fail "${name}" "exit ${RESULT}: $(_end "${OUTPUT}")"
    fi
done

# the refusal of agent-nodb counts only from an exit code and a log that could
# be read, with an exit code other than 0; the expected failure of its `up` stays
for entry in ":PASS" "fail:FAIL" "running:FAIL"; do
    FAKE_NODB_PS="${entry%%:*}" _runner
    if [[ "${OUTPUT}" == *"  ${entry#*:}  refuses_to_start_without_database"* ]] && grep -q -E '^compose .* --profile nodb up agent-nodb ' "${FAKE_DOCKER_LOG}"; then
        _pass "refusal_without_database_${entry%%:*}_listing_is_${entry#*:}"
    else
        _fail "refusal_without_database_${entry%%:*}_listing_is_${entry#*:}" "exit ${STATUS}: $(grep refuses_to_start <<< "${OUTPUT}")"
    fi
done

# the lock of a stack is held: no script of that stack touches docker
mkdir -p "${E2E_LOCK_DIR}"
for entry in run-e2e:${STACK} image:langgraph-agent-check; do
    exec 8> "${E2E_LOCK_DIR}/langgraph-agent-e2e-${entry#*:}-${OWNER}.lock"
    flock -n 8
    if [[ "${entry%%:*}" == image ]]; then _image; else _runner; fi
    if [[ ${STATUS} -ne 0 && ! -s "${FAKE_DOCKER_LOG}" && "${OUTPUT}" == *"another command of the stack ${entry#*:}"* ]]; then
        _pass "${entry%%:*}_changes_nothing_while_the_lock_is_held"
    else
        _fail "${entry%%:*}_changes_nothing_while_the_lock_is_held" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi
    exec 8>&-
done

# the rendered stack: every service carries the owner label and the label of
# the machine queue, and every service runs unprivileged. An explicit user
# decides alone and is neither 0, 0:<group>, root nor root:<group>; only a
# service without one inherits the USER of the final stage of its Dockerfile,
# inline or from the repository, which is not root either, or is one of the
# images under test, which start from the unprivileged mwaeckerlin/python.
# _final_user <Dockerfile>: the USER of its final stage, empty where that stage
# sets none or the file cannot be read
_final_user() {
    local line user=""
    while IFS= read -r line; do
        if [[ "${line}" =~ ^[[:space:]]*FROM[[:space:]] ]]; then
            user=""
        elif [[ "${line}" =~ ^[[:space:]]*USER[[:space:]]+([^[:space:]]+) ]]; then
            user="${BASH_REMATCH[1]}"
        fi
    done < "$1"
    printf '%s' "${user}"
}
# _root <user>: the user is root, by name or by id, with any group
_root() { [[ "$1" == root || "$1" == root:* || "$1" == 0 || "$1" == 0:* ]]; }
# _measured: prints what the rendered stack on stdin breaks of the contract, one
# finding per line; fails when a measurement of its JSON fails, so a missing or
# broken jq counts as no measurement and never as no finding
_measured() {
    local rendered findings finding user
    rendered=$(cat)
    if ! findings=$(jq -r --arg owner "${OWNER}" '
        def root: . == "root" or . == "0" or startswith("0:") or startswith("root:");
        def final_user: split("\n") | ((map(test("^\\s*FROM\\s"; "i")) | indices(true) | last) // -1) as $from
            | .[($from + 1):] | map(capture("^\\s*USER\\s+(?<u>\\S+)"; "i").u // empty) | last // "";
        (.services | to_entries[] | .key as $name | .value |
        (if .labels["claude.machine-run"] != "probe-run" or .labels["langgraph-agent.e2e-owner"] != $owner then "\($name): without both labels" else empty end),
        (if .user != null then
            (if ((.user | tostring) as $u | $u != "" and ($u | root | not)) then empty else "\($name): user «\(.user)» is root" end)
         elif (.image == "probe:base" or .image == "probe:graphs") then empty
         elif .build.dockerfile_inline != null then
            ((.build.dockerfile_inline | final_user) as $u
             | if $u != "" and ($u | root | not) then empty else "\($name): the final stage of its inline Dockerfile has USER «\($u)»" end)
         elif .build.context != null then "build:\(.build.context)/\(.build.dockerfile // "Dockerfile")"
         else "\($name): runs \(.image) without a user of its own" end)),
        (["volumes", "networks"][] as $kind | .[$kind] // {} | to_entries[]
         | select(.value.labels["langgraph-agent.e2e-owner"] != $owner or .value.labels["claude.machine-run"] != "probe-run") | "\($kind)/\(.key): without both labels")' <<< "${rendered}"); then
        echo "the rendered stack could not be measured"
        return 1
    fi
    # a service without a user built from a Dockerfile of the repository
    while IFS= read -r finding; do
        [[ -z "${finding}" ]] && continue
        if [[ "${finding}" == build:* ]]; then
            user=$(_final_user "${finding#build:}" 2> /dev/null)
            if [[ -z "${user}" ]] || _root "${user}"; then
                echo "${finding#build:}: the final stage has USER «${user}»"
            fi
        else
            echo "${finding}"
        fi
    done <<< "${findings}"
}
# _rendered: _measured on tests/e2e/docker-compose.yml as compose renders it,
# which declares the volume state and the network default
_rendered() {
    local rendered kinds
    if ! rendered=$(env E2E_OWNER="${OWNER}" E2E_IMAGE_BASE=probe:base E2E_IMAGE_GRAPHS=probe:graphs E2E_IMAGE_TESTER=probe:tester PACTA_LOCK_HOLDER_MACHINE=probe-run \
            "${REAL_DOCKER}" compose -f "${ROOT}/tests/e2e/docker-compose.yml" --profile tester --profile nodb config --format json 2> /dev/null); then
        echo "docker compose config failed on tests/e2e/docker-compose.yml"
        return 1
    fi
    if ! kinds=$(jq -r '[(.volumes | keys | join(",")), (.networks | keys | join(","))] | join(" ")' <<< "${rendered}"); then
        echo "the volumes and networks of the rendered stack could not be measured"
        return 1
    fi
    [[ "${kinds}" == "state default" ]] || echo "volumes and networks: ${kinds}, expected the volume state and the network default"
    _measured <<< "${rendered}"
}
if ! FINDINGS=$(_rendered); then
    _fail "every_service_volume_and_network_carries_both_labels_and_every_service_runs_unprivileged" "${FINDINGS}"
elif [[ -n "${FINDINGS}" ]]; then
    _fail "every_service_volume_and_network_carries_both_labels_and_every_service_runs_unprivileged" "$(paste -sd ';' <<< "${FINDINGS}")"
else
    _pass "every_service_volume_and_network_carries_both_labels_and_every_service_runs_unprivileged"
fi
# a jq that fails without output is no measurement: the contract fails
mkdir -p "${WORK}/broken-jq"
printf '#!/usr/bin/env bash\nexit 5\n' > "${WORK}/broken-jq/jq"
chmod +x "${WORK}/broken-jq/jq"
if FINDINGS=$(PATH="${WORK}/broken-jq:${PATH}" _rendered); then
    _fail "rendered_contract_fails_when_jq_fails" "the contract passed with «${FINDINGS}»"
else
    _pass "rendered_contract_fails_when_jq_fails"
fi
# the user rule on rendered stacks of one service: helper Dockerfiles whose final
# stage runs as 1000:1000, ends with USER root after USER app, or sets no USER
# in its final stage after an earlier stage set one
mkdir -p "${WORK}/helper" "${WORK}/helper-late-root" "${WORK}/helper-stages"
printf 'FROM alpine\nUSER 1000:1000\n' > "${WORK}/helper/Dockerfile"
printf 'FROM alpine\nUSER app\nRUN true\nUSER root\n' > "${WORK}/helper-late-root/Dockerfile"
printf 'FROM alpine AS build\nUSER app\nFROM alpine\nRUN true\n' > "${WORK}/helper-stages/Dockerfile"
_fixture() {
    jq -n --arg owner "${OWNER}" --argjson service "$1" '{services: {probe: ($service + {labels: {"claude.machine-run": "probe-run", "langgraph-agent.e2e-owner": $owner}})}}'
}
for entry in \
    "red|explicit_0:0_over_a_non_root_helper|{\"image\":\"probe:helper\",\"user\":\"0:0\",\"build\":{\"context\":\"${WORK}/helper\"}}" \
    "red|explicit_root_on_the_image_under_test|{\"image\":\"probe:graphs\",\"user\":\"root\"}" \
    "red|inline_USER_root:100|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper\",\"dockerfile_inline\":\"FROM alpine\\nUSER root:100\\n\"}}" \
    "red|inline_later_final_USER_root|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper\",\"dockerfile_inline\":\"FROM alpine\\nUSER app\\nUSER root\\n\"}}" \
    "red|Dockerfile_later_final_USER_root|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper-late-root\"}}" \
    "red|Dockerfile_final_stage_without_USER|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper-stages\"}}" \
    "red|foreign_image_without_user|{\"image\":\"alpine\"}" \
    "green|explicit_non_root_user|{\"image\":\"alpine\",\"user\":\"1000:1000\"}" \
    "green|explicit_non_root_user_over_a_root_helper|{\"image\":\"probe:helper\",\"user\":\"app\",\"build\":{\"context\":\"${WORK}/helper-late-root\"}}" \
    "green|inherited_non_root_Dockerfile_USER|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper\"}}" \
    "green|inherited_non_root_inline_USER|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper\",\"dockerfile_inline\":\"FROM alpine\\nUSER app\\n\"}}" \
    "green|image_under_test_without_user|{\"image\":\"probe:graphs\"}"; do
    IFS='|' read -r expected name service <<< "${entry}"
    name="user_rule_${name//:/_}_is_${expected}"
    if ! FINDINGS=$(_fixture "${service}" | _measured); then
        _fail "${name}" "no measurement: ${FINDINGS}"
    elif [[ ( "${expected}" == red && -n "${FINDINGS}" ) || ( "${expected}" == green && -z "${FINDINGS}" ) ]]; then
        _pass "${name}"
    else
        _fail "${name}" "findings «${FINDINGS}»"
    fi
done

# _second_signal <name> <hang words> [--no-lock] <command>…: TERM reaches the
# command at SIGNAL_FIRST (5 s) while the fake call with the hang words waits
# (FAKE_HANG_SECONDS, 8 s), and its whole process group at SIGNAL_SECOND (12 s)
# while the first removal after that call runs (FAKE_SLOW_SECONDS, 10 s);
# FAKE_HANG and FAKE_SLOW_CLEANUP of the fake. The inner timeout, with
# --foreground, sends the first TERM to the command alone; the outer one owns
# the group and sends the second, as a timeout that has signalled its group
# passes no further signal on. The margins cover a slow start of the command on
# a loaded machine. The case passes when the second TERM changed nothing: the
# removal ran when it came, the lock of the command is held during the removal
# (not checked with --no-lock, for a command without a lock), the removal ends,
# the command ends with 143 after it, and the lock is free afterwards
_second_signal() {
    local name="$1" hang="$2" marks="${WORK}/signal-$1" locks="${WORK}/signal-locks-$1" pid status lock held="" start ended=no
    local first="${SIGNAL_FIRST:-5}" second="${SIGNAL_SECOND:-12}" locking=yes
    shift 2
    if [[ "${1:-}" == --no-lock ]]; then
        locking=""
        shift
    fi
    mkdir -p "${marks}" "${locks}"
    : > "${FAKE_DOCKER_LOG}"
    start=$(date +%s%N)
    (cd "${ROOT}" && exec env FAKE_HANG="${hang}" FAKE_SLOW_CLEANUP="${marks}" E2E_LOCK_DIR="${locks}" \
        timeout --preserve-status -s TERM "${second}" timeout --foreground --preserve-status -s TERM "${first}" "$@") > "${marks}/output" 2>&1 &
    pid=$!
    for _ in $(seq 1 $(( second * 10 ))); do
        [[ -e "${marks}/started" ]] && break
        sleep 0.1
    done
    lock=$(printf '%s\n' "${locks}"/*.lock)
    if [[ -z "${locking}" ]]; then
        held=unchecked
    elif [[ -e "${marks}/started" && ! -e "${marks}/ended" ]] && ! flock -n "${lock}" true; then
        held=yes
    fi
    wait "${pid}"
    status=$?
    [[ -e "${marks}/ended" ]] && ended=yes
    if [[ -n "${held}" && "${ended}" == yes && ${status} -eq 143 ]] \
        && (( $(< "${marks}/started") - start < second * 1000000000 && $(< "${marks}/ended") - start > second * 1000000000 )) \
        && { [[ -z "${locking}" ]] || flock -n "${lock}" true; }; then
        _pass "${name}_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal"
    else
        _fail "${name}_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal" \
            "exit ${status}, lock held during the removal: ${held:-no}, removal ended: ${ended}; $(tail -c 300 "${marks}/output")"
    fi
}
# with-image.sh while it builds, the audit while its image is built, the image
# contract while a probe runs with a probe container left, and run-e2e.sh while
# its stack starts
_second_signal with-image "build --quiet --tag" bash tests/with-image.sh tests/image-contract.sh
_second_signal audit "--build-context" env FAKE_RUN_STATUS=0 bash tests/with-image.sh tests/audit.sh
_second_signal image-contract "--entrypoint /bin/sh" env FAKE_CHECK_LEFTOVER=one bash tests/with-image.sh tests/image-contract.sh
_second_signal run-e2e "up -d" bash tests/run-e2e.sh

echo ""
echo "==> Ownership contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
