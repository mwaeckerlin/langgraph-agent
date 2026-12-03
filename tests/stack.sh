# Sourced by tests/run-e2e.sh and tests/with-image.sh: every compose stack and
# every image of a test belongs to the checkout. The project name of a stack
# carries the hash of the path of the checkout, each of its containers carries
# that hash as the label langgraph-agent.e2e-owner and the run of the machine
# queue as claude.machine-run, one command of a stack runs at a time under its
# flock, and a stack is removed only after its containers were listed and every
# one of them carries this checkout; a listing that fails keeps the stack. The
# images of a stack carry tags of the stack and the checkout.

STACK_ROOT="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
E2E_OWNER="$(printf '%s' "${STACK_ROOT}" | sha256sum | cut -c1-8)"
export E2E_OWNER
E2E_LABEL="langgraph-agent.e2e-owner"
STACK_IMAGES=()

# stack_lock <name>: the lock of <name> of this checkout, held until the script ends
stack_lock() {
    local lock="${E2E_LOCK_DIR:-${TMPDIR:-/tmp}}/langgraph-agent-e2e-$1-${E2E_OWNER}.lock"
    mkdir -p "$(dirname "${lock}")"
    exec 9> "${lock}"
    if ! flock -n 9; then
        echo "FAIL  another command of the stack $1 of this checkout runs"
        exit 1
    fi
}

# stack_use <name> <image>…: the project, the lock and the images of the stack
# <name> of this checkout; E2E_IMAGE_<IMAGE> names the tag <name>:<image>-<owner>
stack_use() {
    local name="$1" image variable
    shift
    export COMPOSE_PROJECT_NAME="${name}-${E2E_OWNER}"
    STACK_IMAGES=()
    for image in "$@"; do
        variable="E2E_IMAGE_${image^^}"
        printf -v "${variable}" '%s' "${name}:${image}-${E2E_OWNER}"
        export "${variable}"
        STACK_IMAGES+=("${!variable}")
    done
    stack_lock "${name}"
}

# owned_rows <what> <listing>: every line of a listing of "<id or name> <owner
# label>" carries the owner of this checkout; an empty label is none
owned_rows() {
    local line
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        if [[ "${line}" != *" "* || "${line#* }" != "${E2E_OWNER}" ]]; then
            echo "the stack ${COMPOSE_PROJECT_NAME} holds a $1 of another owner, or of none (${line%% *}), and stays" >&2
            return 1
        fi
    done <<< "$2"
}

# stack_prefixed <listing>: the lines whose name starts with the project name
# and "_"; docker matches the filter name=<project>_ anywhere in a name, so
# backup_<project>_data is found as well and is no part of the stack
stack_prefixed() {
    local line
    while IFS= read -r line; do
        if [[ "${line}" == "${COMPOSE_PROJECT_NAME}_"* ]]; then
            printf '%s\n' "${line}"
        fi
    done <<< "$1"
}

# stack_owned: the containers, volumes and networks of the stack were listed,
# and every one carries the owner label of this checkout; an empty listing
# counts as empty only after a successful listing. Volumes and networks are
# listed by the project label of compose and by the name prefix of the project,
# so one that compose would take as its own without that label counts too.
stack_owned() {
    local listing kind filter
    if ! listing=$(docker ps -a --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" --format "{{.ID}} {{.Label \"${E2E_LABEL}\"}}"); then
        echo "the containers of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
        return 1
    fi
    owned_rows container "${listing}" || return 1
    for kind in volume network; do
        for filter in "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" "name=${COMPOSE_PROJECT_NAME}_"; do
            if ! listing=$(docker "${kind}" ls --filter "${filter}" --format "{{.Name}} {{.Label \"${E2E_LABEL}\"}}"); then
                echo "the ${kind}s of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
                return 1
            fi
            if [[ "${filter}" == name=* ]]; then
                listing=$(stack_prefixed "${listing}")
            fi
            owned_rows "${kind}" "${listing}" || return 1
        done
    done
    return 0
}

# check_run_down <run>: removes the containers of one run of the image contract,
# found by the owner and the label langgraph-agent.check-run of that run alone,
# by their ids; a listing that fails, a line that is no id, and a removal that
# fails all fail
check_run_down() {
    local ids id
    if ! ids=$(docker ps -a --no-trunc --quiet --filter "label=${E2E_LABEL}=${E2E_OWNER}" --filter "label=langgraph-agent.check-run=$1"); then
        echo "the containers of the check run $1 could not be listed" >&2
        return 1
    fi
    for id in ${ids}; do
        if [[ ! "${id}" =~ ^[0-9a-f]{64}$ ]]; then
            echo "the listing of the check run $1 printed «${id}», which is no container id" >&2
            return 1
        fi
        docker rm -fv "${id}" > /dev/null || return 1
    done
}

# images_down <tag>…: removes the images that exist; an image is absent only
# when the listing succeeded and printed nothing, so a failed listing and a
# failed removal both fail
images_down() {
    local image listing
    for image in "$@"; do
        if ! listing=$(docker image ls --quiet --filter "reference=${image}"); then
            echo "the image ${image} could not be looked up, so it stays" >&2
            return 1
        fi
        if [[ -n "${listing}" ]]; then
            docker image rm "${image}" > /dev/null || return 1
        fi
    done
    return 0
}

# stack_down: removes the stack of STACK_COMPOSE with its volumes and then the
# images of the stack, when the stack is this checkout's; a failed stack
# removal keeps the images, and a failed removal of the stack or of an image is
# the result
stack_down() {
    stack_owned || return 1
    "${STACK_COMPOSE[@]}" down --volumes --remove-orphans || return 1
    images_down "${STACK_IMAGES[@]}"
}

# stack_start: removes what an earlier run of this checkout left of the stack;
# when that fails, nothing starts
stack_start() {
    if ! stack_down; then
        echo "FAIL  the stack ${COMPOSE_PROJECT_NAME} could not be removed before the start, so nothing starts"
        exit 1
    fi
}

# stack_exit: the EXIT trap of a runner; it removes the stack, a failed cleanup
# turns a green run red, and a red run keeps its status
stack_exit() {
    local status=$? output
    # a further INT or TERM neither ends the removal nor frees the lock before it ended
    trap - EXIT
    trap '' INT TERM
    if ! output=$(stack_down 2>&1); then
        echo "FAIL  the test stack ${COMPOSE_PROJECT_NAME} of this checkout could not be removed: ${output}" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    exit "${status}"
}
