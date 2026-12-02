#!/usr/bin/env bash
# Pins the package rules of renovate-config.json that keep the PHP version out
# of Renovate's reach. The PHP requirement of a composer.json is the supported
# range of a package, and Renovate replaces such a range by the newest release,
# so a person has to move it. The Docker tag of the php image decides the
# runtime a repository tests against, so major and minor moves stay with a
# person as well, while digests and patch updates stay with Renovate.
# RENOVATE_PRESET_FILE points the test at another copy of the preset and
# defaults to the file of this repository. Run via run-tests.sh.
#
# No `set -e`, because a failing assertion must be counted and not abort the run.
set -uo pipefail

SCRIPT_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd)" || exit 1
# shellcheck source=lib/harness.sh
source "${SCRIPT_DIR}/lib/harness.sh"

REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)" || exit 1
PRESET="${RENOVATE_PRESET_FILE:-${REPO_ROOT}/renovate-config.json}"

require_files_or_bail "renovate php rule tests" "${PRESET}"

composer_php_rules="$(jq '[.packageRules[]
    | select(((.matchManagers // []) == ["composer"]) and ((.matchDepNames // []) == ["php"]) and (.enabled == false))] | length' "${PRESET}")"
assert_eq "exactly one rule switches off the php requirement of the composer manager" 1 "${composer_php_rules}"

docker_php_rules="$(jq -c '[.packageRules[]
    | select(((.matchDatasources // []) == ["docker"]) and ((.matchPackageNames // []) == ["php"]) and (.enabled == false))
    | (.matchUpdateTypes // [])] | first // null' "${PRESET}")"
assert_eq "the rule for the php Docker image switches off major and minor updates only" '["major","minor"]' "${docker_php_rules}"

# A rule that switches off a whole manager or every Docker image would also stop
# the dependencies that Renovate is meant to keep current.
broad_rules="$(jq '[.packageRules[]
    | select(.enabled == false
        and ((((.matchManagers // []) | index("composer")) != null and ((.matchDepNames // []) | length) == 0)
            or (((.matchDatasources // []) | index("docker")) != null and ((.matchPackageNames // []) | length) == 0)))] | length' "${PRESET}")"
assert_eq "no rule switches off all composer dependencies or all Docker images" 0 "${broad_rules}"

report_and_exit "renovate php rule tests"
