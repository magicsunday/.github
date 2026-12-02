#!/usr/bin/env bash
# Pins the concurrency shape of commit-lint.yml, the copy-template of the
# commit convention gate. The group of a pull request stays the workflow and the
# pull request number, so a title edited by a person still cancels the older run
# and only the newest title is judged. A pull request that Renovate opened gets
# the run id appended, so the push and the edit that Renovate makes against one
# head commit never cancel each other and no cancelled run is left on the head.
#
# The test reads the text of the group line. What the line does at runtime is
# proven on a real pull request of Renovate, not here.
#
# Run via run-tests.sh.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/harness.sh
source "${SCRIPT_DIR}/lib/harness.sh"

REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)" || exit 1
WORKFLOW_FILE="${REPO_ROOT}/.github/workflows/commit-lint.yml"

require_files_or_bail "commit-lint concurrency test" "${WORKFLOW_FILE}"

group_line="$(grep -E '^ +group:' "${WORKFLOW_FILE}")"
cancel_line="$(grep -E '^ +cancel-in-progress:' "${WORKFLOW_FILE}")"

assert_nonempty "${group_line}" "found no group: line in ${WORKFLOW_FILE}"
assert_nonempty "${cancel_line}" "found no cancel-in-progress: line in ${WORKFLOW_FILE}"

assert_contains "the group keeps the workflow and the pull request number" \
    "${group_line}" '${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}'
assert_contains "the group of a Renovate pull request carries the run id" \
    "${group_line}" "github.event.pull_request.user.login == 'renovate[bot]' && format('-{0}', github.run_id) || ''"
assert_eq "a title edit of a person still cancels the older run" \
    '    cancel-in-progress: true' "${cancel_line}"

report_and_exit "commit-lint concurrency test"
