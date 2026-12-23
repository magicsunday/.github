#!/usr/bin/env bash
# Pins which updates the shared Renovate preset (renovate-config.json) lets
# Renovate merge by itself and which stay with a person. The preset is read by
# Renovate, not by this repository's own code, so the test reads the JSON and
# works out the verdict per update the way Renovate merges package rules: every
# rule whose matchers all hold applies, a missing matcher matches anything, and
# the last matching rule that sets automerge wins, unless the last matching rule
# that sets enabled switches the update off. A verdict is a decision of
# the preset, so each case names the update it stands for. The model reads the
# rules of this file and its lock file refresh and nothing else. Settings of an
# inherited preset are out of its reach, so the list of presets that this file
# extends is pinned and a change of it is a decision. RENOVATE_PRESET_FILE points
# the test at another copy of the preset and defaults to the file of this
# repository. Run via run-tests.sh.
#
# No `set -e`, because a failing assertion must be counted and not abort the run.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
# shellcheck source=lib/harness.sh
source "${SCRIPT_DIR}/lib/harness.sh"

REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)" || exit 1
PRESET="${RENOVATE_PRESET_FILE:-${REPO_ROOT}/renovate-config.json}"
TOOLING_IMAGE="ghcr.io/magicsunday/webtrees-docker-module-base"
CHART_LIB="@magicsunday/webtrees-chart-lib"
CODING_STANDARD="@magicsunday/coding-standard"
CONSUMER="magicsunday/webtrees-statistics"

require_files_or_bail "renovate automerge tests" "${PRESET}"

# The verdict of a preset for one update, true or false. An update without a
# matching rule that sets automerge is not merged by Renovate, and neither is an
# update that the last matching rule that sets enabled switches off, because
# Renovate opens no pull request for it.
verdict() {
    local preset="$1" manager="$2" update_type="$3" dep_name="$4" datasource="${5:-}" repository="${6:-${CONSUMER}}"

    jq -r --arg manager "${manager}" --arg type "${update_type}" --arg dep "${dep_name}" \
        --arg datasource "${datasource}" --arg repository "${repository}" '
        def listed($key; $value):
            (.[$key] // null) as $list | ($list == null) or (($list | index($value)) != null);
        def applies:
            listed("matchManagers"; $manager)
            and listed("matchUpdateTypes"; $type)
            and listed("matchDepNames"; $dep)
            and listed("matchPackageNames"; $dep)
            and listed("matchDatasources"; $datasource)
            and listed("matchRepositories"; $repository);
        # The switch of the lock file refresh, enabled and automerge together, is the
        # base of that update type, a package rule that sets automerge overrides it.
        # The refresh is off unless the block switches it on, and `//` would turn a
        # false into the default, so the key is tested.
        (if $type == "lockFileMaintenance"
            then ((.lockFileMaintenance // {}) | (if has("enabled") then .enabled else false end) and (.automerge // false))
            else false end) as $base
        | [.packageRules[] | select(applies) | select(has("automerge")) | .automerge] as $set
        | [.packageRules[] | select(applies) | select(has("enabled")) | .enabled] as $enabled
        | if (($enabled | length) > 0) and ($enabled[-1] == false) then false
          elif ($set | length) > 0 then $set[-1] else $base end
    ' "${preset}"
}

# Each case: manager, update type, dependency, datasource, expected verdict and
# the update it stands for. A repository other than the consumer is the sixth
# argument of verdict().
check() {
    local expected="$1" manager="$2" update_type="$3" dep_name="$4" datasource="$5" what="$6"

    assert_eq "${what}: merged by Renovate is ${expected}" "${expected}" \
        "$(verdict "${PRESET}" "${manager}" "${update_type}" "${dep_name}" "${datasource}")"
}

# GitHub Actions: all but majors merge by themselves.
check true github-actions patch actions/checkout github-tags "a patch update of a GitHub Action"
check true github-actions minor actions/checkout github-tags "a minor update of a GitHub Action"
check true github-actions digest actions/checkout github-tags "a digest update of a GitHub Action"
check true github-actions pin actions/checkout github-tags "a pin update of a GitHub Action"
check true github-actions pinDigest actions/checkout github-tags "a pinned digest update of a GitHub Action"
check false github-actions major actions/checkout github-tags "a major update of a GitHub Action"

# npm: patch and minor merge by themselves, majors do not.
check true npm patch rollup npm "a patch update of an npm package"
check true npm minor rollup npm "a minor update of an npm package"
check false npm major rollup npm "a major update of an npm package"

# The packages pinned by git tag are npm updates like the others: patch and
# minor merge by themselves, majors do not.
check true npm minor "${CODING_STANDARD}" github-tags "a minor update of the coding standard pin"
check false npm major "${CODING_STANDARD}" github-tags "a major update of the coding standard pin"
check true npm minor "${CHART_LIB}" github-tags "a minor update of the chart library pin"
check false npm major "${CHART_LIB}" github-tags "a major update of the chart library pin"

# Docker images: a new digest, the first pin of a digest and a patch or minor update
# of a tag merge by themselves, a major update of a tag does not. The php image
# merges on a patch update only.
check true docker digest "${TOOLING_IMAGE}" docker "a new digest of the tooling image"
check true docker pinDigest "${TOOLING_IMAGE}" docker "a pinned digest update of the tooling image"
check true docker patch "${TOOLING_IMAGE}" docker "a patch update of the tooling image"
check true docker minor "${TOOLING_IMAGE}" docker "a minor update of the tooling image"
check false docker major "${TOOLING_IMAGE}" docker "a major update of the tooling image"
check false docker pin "${TOOLING_IMAGE}" docker "a pin update of the tooling image"
check true docker digest mysql docker "a new digest of another image"
check true docker pinDigest mysql docker "a pinned digest update of another image"
check true docker patch mysql docker "a patch update of another image"
check true docker minor mysql docker "a minor update of another image"
check false docker major mysql docker "a major update of another image"
check true docker digest php docker "a new digest of the php image"
check true docker patch php docker "a patch update of the php image"
check false docker minor php docker "a minor update of the php image"
check false docker major php docker "a major update of the php image"

# Composer: patch and minor merge by themselves, majors do not.
check true composer patch vendor/package packagist "a patch update of a Composer package"
check true composer minor vendor/package packagist "a minor update of a Composer package"
check false composer major vendor/package packagist "a major update of a Composer package"

# The pinned tools of the pip closures: patch and minor merge by themselves, majors do not.
check true pip-compile patch semgrep pypi "a patch update of a pip-compile closure"
check true pip-compile minor semgrep pypi "a minor update of a pip-compile closure"
check false pip-compile major semgrep pypi "a major update of a pip-compile closure"

# The pins that a custom regex manager reads from a workflow file are updates of
# the same image, so the Docker rules apply whatever the manager is.
check true custom.regex digest "${TOOLING_IMAGE}" docker "a digest of the tooling image in a workflow file"
check true custom.regex patch "${TOOLING_IMAGE}" docker "a patch update of the tooling image in a workflow file"
check false custom.regex major "${TOOLING_IMAGE}" docker "a major update of the tooling image in a workflow file"

# The repository of the shared workflows follows the same rules for the tooling image,
# whichever manager reads the pin.
for shared_manager in docker custom.regex; do
    for shared_update in digest pinDigest patch minor; do
        assert_eq "a ${shared_update} update of the tooling image read by ${shared_manager} in the shared workflow repository: merged by Renovate is true" true \
            "$(verdict "${PRESET}" "${shared_manager}" "${shared_update}" "${TOOLING_IMAGE}" docker "magicsunday/.github")"
    done
    assert_eq "a major update of the tooling image read by ${shared_manager} in the shared workflow repository: merged by Renovate is false" false \
        "$(verdict "${PRESET}" "${shared_manager}" major "${TOOLING_IMAGE}" docker "magicsunday/.github")"
done

# The weekly lock file refresh has its own switch, which the closures of pip follow
# like the others.
check true npm lockFileMaintenance "" "" "the weekly refresh of an npm lock file"
check true composer lockFileMaintenance "" "" "the weekly refresh of a Composer lock file"
check true pip-compile lockFileMaintenance "" "" "the weekly refresh of the pip-compile closures"

# The cases above only mean something if the checker can see a rule go missing.
# A copy without the npm rule must lose the merge of an npm patch update.
mutated_preset="$(mktemp)" || exit 1
trap 'rm -f "${mutated_preset}"' EXIT
# Writes a copy of the preset without the package rules whose matchers equal the
# given JSON object. A matcher that the rule leaves out counts as an empty list.
drop_rule() {
    jq --argjson match "$1" '.packageRules |= map(select(
        . as $rule | ($match | to_entries | all(.[]; ($rule[.key] // []) == .value)) | not))' \
        "${PRESET}" >"${mutated_preset}"
}

drop_rule '{"matchManagers": ["npm"], "matchUpdateTypes": ["patch", "minor"]}'
assert_eq "without the npm rule an npm patch update is not merged by Renovate" false \
    "$(verdict "${mutated_preset}" npm patch rollup npm)"

drop_rule '{"matchManagers": ["composer"], "matchUpdateTypes": ["patch", "minor"]}'
assert_eq "without the Composer rule a Composer patch update is not merged by Renovate" false \
    "$(verdict "${mutated_preset}" composer patch vendor/package packagist)"

# The Docker digest rule names no package, so the rule of the tooling image stays.
drop_rule '{"matchDatasources": ["docker"], "matchUpdateTypes": ["digest", "pinDigest", "patch", "minor"], "matchPackageNames": []}'
assert_eq "without the Docker digest rule a digest of the php image is not merged by Renovate" false \
    "$(verdict "${mutated_preset}" docker digest php docker)"
assert_eq "without the Docker digest rule a digest of the tooling image is still merged by Renovate" true \
    "$(verdict "${mutated_preset}" docker digest "${TOOLING_IMAGE}" docker)"

# The presets that this file extends were reviewed for automerge settings of their
# own, which the model cannot see, so a further one is a decision.
assert_eq "the presets in extends are the reviewed ones" \
    '["config:recommended","docker:pinDigests","helpers:pinGitHubActionDigests",":disableDependencyDashboard"]' \
    "$(jq -c '.extends' "${PRESET}")"

# The commit of the bundle job on a Renovate branch must not count as a manual
# edit, so its author is listed. The list is pinned exactly, because a further
# author would let that person's commits through unnoticed.
assert_eq "the authors whose commits do not hold back a merge are the bundle job only" \
    '["41898282+github-actions[bot]@users.noreply.github.com"]' \
    "$(jq -c '.gitIgnoredAuthors' "${PRESET}")"

# The refresh of a lock file is off unless its block switches it on.
jq --indent 4 '.lockFileMaintenance.enabled = false' "${PRESET}" >"${mutated_preset}"
assert_eq "a switched off refresh of an npm lock file is not merged by Renovate" false \
    "$(verdict "${mutated_preset}" npm lockFileMaintenance "" "")"
jq --indent 4 'del(.lockFileMaintenance.enabled)' "${PRESET}" >"${mutated_preset}"
assert_eq "a refresh of an npm lock file without an enabled switch is not merged by Renovate" false \
    "$(verdict "${mutated_preset}" npm lockFileMaintenance "" "")"

report_and_exit "renovate automerge tests"
