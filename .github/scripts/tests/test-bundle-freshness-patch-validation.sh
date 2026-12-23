#!/usr/bin/env bash
# Runs the decisions of the bundle push in bundle-freshness.yml for real. The
# build job runs package scripts, so the patch it hands to the job that holds
# the write token is untrusted, and the checks here are what stands between a
# forged patch and the push. A text pin cannot see a check that is still in
# the file but lets a case through, a run can.
#
# Each decision is cut from the real step, so a change that moves or drops it
# fails here instead of passing unseen:
#   - the validation of the patch, in the step "Commit the rebuilt bundle and
#     push it", from the comment on the untrusted patch to the comment that
#     opens the commit identity. It applies the patch to an index of its
#     own and checks the result,
#   - the check that the branch still is the head commit of the run, in the
#     same step, from the remote line to the comment on the loop guard,
#   - the loop guard, which refuses to push on top of the rebuild commit of
#     this job, up to the comment on the validation,
#   - the creation of the commit, from the comment that opens the commit
#     identity to the end of the step. A stub of the GitHub CLI answers with the
#     objects of the test repository, so the result is a real commit,
#   - the token check, the step "Check that a push token is present", which
#     writes its result to the output file that the later steps of the push
#     job test,
#   - the hand-over of the patch, in the step "Rebuild the bundle and assert
#     it is up to date", from its comment to the error line.
# The conditions that select a pull request are Actions expressions that no
# shell runs, so they are compared in full as text. The dependencies of the
# push job steps are read from the parsed workflow.
#
# Run via run-tests.sh. Needs PyYAML, which lint.yml's shell-tests job
# installs.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/harness.sh
source "${SCRIPT_DIR}/lib/harness.sh"

REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)" || exit 1
WORKFLOW_FILE="${REPO_ROOT}/.github/workflows/bundle-freshness.yml"

require_files_or_bail "bundle freshness push test" "${WORKFLOW_FILE}"

WORK_DIR="$(mktemp -d)" || exit 1
trap 'rm -rf "${WORK_DIR}"' EXIT

PUSH_STEP="Commit the rebuilt bundle and push it"
BUILD_STEP="Rebuild the bundle and assert it is up to date"

workflow_step_run "${WORKFLOW_FILE}" "${PUSH_STEP}" >"${WORK_DIR}/push-step.sh" || exit 1
workflow_step_run "${WORKFLOW_FILE}" "${BUILD_STEP}" >"${WORK_DIR}/build-step.sh" || exit 1

awk '/^# The build ran package scripts/ {on = 1} /^# The commit is made as/ {on = 0} on' "${WORK_DIR}/push-step.sh" >"${WORK_DIR}/validation.sh"
awk '/^remote=/ {on = 1} /^# (A rebuild that never converges|The build ran package scripts)/ {on = 0} on' "${WORK_DIR}/push-step.sh" >"${WORK_DIR}/moved-check.sh"
awk '/^# A rebuild that never converges/ {on = 1} /^# The build ran package scripts/ {on = 0} on' "${WORK_DIR}/push-step.sh" >"${WORK_DIR}/loop-guard.sh"
awk '/^# Hand the change to the push job/ {on = 1} /^echo "::error::The committed/ {on = 0} on' "${WORK_DIR}/build-step.sh" >"${WORK_DIR}/handover.sh"
# A workflow without this step must fail an assertion below and not stop the test here.
workflow_step_run "${WORKFLOW_FILE}" "Check that a push token is present" >"${WORK_DIR}/token-check.sh" 2>/dev/null || : >"${WORK_DIR}/token-check.sh"
# The validation writes the list of changes that the creation of the commit reads.
{
    grep -E '^ *git diff .*/changes"$' "${WORK_DIR}/validation.sh"
    awk '/^# The commit is made as/ {on = 1} on' "${WORK_DIR}/push-step.sh"
} >"${WORK_DIR}/commit.sh"
cat "${WORK_DIR}/validation.sh" <(awk '/^# The commit is made as/ {on = 1} on' "${WORK_DIR}/push-step.sh") >"${WORK_DIR}/validation-and-commit.sh"
assert_nonempty "$(cat "${WORK_DIR}/commit.sh")" "commit creation cut from the step"
assert_nonempty "$(cat "${WORK_DIR}/validation.sh")" "validation cut from the step"
assert_nonempty "$(cat "${WORK_DIR}/moved-check.sh")" "branch check cut from the step"
assert_nonempty "$(cat "${WORK_DIR}/handover.sh")" "hand-over cut from the step"
assert_nonempty "$(cat "${WORK_DIR}/loop-guard.sh")" "loop guard cut from the step"
assert_nonempty "$(cat "${WORK_DIR}/token-check.sh")" "token check step"

REPO_DIR="${WORK_DIR}/repo"
git init -q "${REPO_DIR}" || exit 1
cd "${REPO_DIR}" || exit 1
git config user.email test@example.invalid
git config user.name test
git config advice.addEmbeddedRepo false
mkdir -p resources/js other
echo one >resources/js/main.min.js
echo one >other/file.txt
ln -s ../../other/file.txt resources/js/existing-link.min.js
git add -A
git commit -q -m "Add base files" || exit 1

reset_tree() {
    git reset -q --hard
    git clean -q -ffd
}

# Writes the staged state as a patch the way the build job does. The second
# argument is the rename handling and the third an optional copy detection.
make_patch() {
    git add -A
    git diff --cached --binary "$2" ${3:+"$3"} >"${WORK_DIR}/$1.patch"
    reset_tree
}

# Runs the validation on one patch, leaving rc, output and the changes that stay
# in the checkout for the asserts.
validate() {
    output="$(
        BUNDLE_DIR="${2:-resources/js}" RUNNER_TEMP="${WORK_DIR}" bash -c "set -euo pipefail; $(sed "s#\${PATCH_DIR}/bundle.patch#${WORK_DIR}/$1.patch#" "${WORK_DIR}/validation.sh")" 2>&1
    )"
    rc=$?
    leftover="$(git status --porcelain)"
    reset_tree
}

echo two >resources/js/main.min.js
echo new >resources/js/extra.min.js
make_patch good --no-renames
validate good
assert_eq "change inside the bundle directory: accepted" "0" "${rc}"

# The name of a bundle can hold a version, hyphens, underscores and capitals.
for built_file in fan-chart-3.9.3-dev.min.js Fan_Chart.min.js; do
    echo new >"resources/js/${built_file}"
    make_patch name --no-renames
    validate name
    assert_eq "name of a built file, ${built_file}: accepted" "0" "${rc}"
done

# A whitespace error makes git print the line of the patch. The patch is
# untrusted, so its text stays out of the log.
echo '::notice::from the patch ' >resources/js/main.min.js
make_patch whitespace --no-renames
validate whitespace
assert_eq "change with trailing whitespace: accepted" "0" "${rc}"
assert_eq "change with trailing whitespace: no line of the patch in the log" "" "${output}"

# A patch that does not apply makes git print the name from the patch. An
# escaped newline in the name puts the rest of it at the start of a log line.
cat >"${WORK_DIR}/unapplicable.patch" <<'PATCH'
diff --git "a/x\n::notice::from the name" "b/x\n::notice::from the name"
--- "a/x\n::notice::from the name"
+++ "b/x\n::notice::from the name"
@@ -1 +1 @@
-one
+two
PATCH
validate unapplicable
assert_eq "patch that does not apply: refused" "1" "${rc}"
assert_eq "patch that does not apply: only the fixed message in the log" "::error::The rebuilt patch cannot be applied to the head commit or its changes cannot be listed, so it is not pushed." "${output}"

# A patch that applies can add settings that git reads afterwards. Git prints an
# invalid value of them, here one with an escaped newline.
cat >"${WORK_DIR}/settings.patch" <<'PATCH'
diff --git a/.gitmodules b/.gitmodules
new file mode 100644
--- /dev/null
+++ b/.gitmodules
@@ -0,0 +1,4 @@
+[submodule "s"]
+	path = sub
+	url = https://example.invalid/s
+	ignore = "x\n::notice::from the settings"
diff --git a/sub b/sub
new file mode 160000
--- /dev/null
+++ b/sub
@@ -0,0 +1 @@
+Subproject commit 1111111111111111111111111111111111111111
PATCH
validate settings
assert_eq "patch with an invalid git setting: refused" "1" "${rc}"
assert_eq "patch with an invalid git setting: only the fixed message in the log" "::error::The rebuilt patch changes something other than built files of the bundle directory, so it is not pushed." "${output}"
assert_eq "patch with an invalid git setting: nothing of it stays in the checkout" "" "${leftover}"

# A list of changes that cannot be written reads as empty, and an empty list
# would pass the check of the paths.
rm -f "${WORK_DIR}/changes"
mkdir "${WORK_DIR}/changes"
validate good
rmdir "${WORK_DIR}/changes"
assert_eq "list of changes that cannot be written: refused" "1" "${rc}"
assert_eq "list of changes that cannot be written: only the fixed message in the log" "::error::The rebuilt patch cannot be applied to the head commit or its changes cannot be listed, so it is not pushed." "${output}"

# An executable regular file is a regular file, and a bundle-dir with a
# trailing slash names the same directory.
echo run >resources/js/runner.min.js
chmod +x resources/js/runner.min.js
make_patch executable --no-renames
validate executable
assert_eq "executable regular file inside the bundle directory: accepted" "0" "${rc}"

echo two >resources/js/main.min.js
make_patch slash --no-renames
validate slash "resources/js/"
assert_eq "bundle directory spelled with a trailing slash: accepted" "0" "${rc}"

git rm -q resources/js/main.min.js
make_patch delete --no-renames
validate delete
assert_eq "deletion inside the bundle directory: accepted" "0" "${rc}"

# A rebuild may rename a bundle file inside the directory. The result is read
# without rename detection, so the move is a deletion plus an addition.
git mv resources/js/main.min.js resources/js/main.renamed.min.js
make_patch inner-rename --no-renames
validate inner-rename
assert_eq "rename inside the bundle directory: accepted" "0" "${rc}"

echo two >other/file.txt
make_patch outside --no-renames
validate outside
assert_eq "path outside the bundle directory: refused" "1" "${rc}"
assert_contains "path outside: names the reason" "${output}" "other than built files of the bundle directory"

# The whole path is the name of a built file, so only the test of the directory
# refuses it.
echo x >main.min.js
make_patch root --no-renames
validate root
assert_eq "built file name in the root directory: refused" "1" "${rc}"
assert_contains "built file name in the root directory: names the reason" "${output}" "other than built files of the bundle directory"

# The bundle directory of a caller also holds the sources that the bundle is
# built from. A package script can change them, and the next run would build
# from the changed source and pass.
for source_file in resources/js/modules/chart.js resources/js/modules/chart.min.js resources/js/admin.js resources/js/world-map.geojson resources/js/main.min.js.txt resources/js/.min.js resources/js/main.min-js 'resources/js/main.min.js ' resources/js-evil.min.js other/resources/js/main.min.js; do
    mkdir -p "$(dirname "${source_file}")"
    echo x >"${source_file}"
    make_patch source --no-renames
    validate source
    assert_eq "file that is no built file of the bundle, ${source_file}: refused" "1" "${rc}"
    assert_contains "${source_file}: names the reason" "${output}" "other than built files of the bundle directory"
done

# A normal rebuild can carry a changed source along. The accepted file comes
# first, so a check that ends at the first entry misses the second.
echo two >resources/js/main.min.js
mkdir -p resources/js/modules
echo x >resources/js/modules/chart.js
make_patch mixed --no-renames
validate mixed
assert_eq "built file and a source changed together: refused" "1" "${rc}"
assert_contains "built file and a source: names the reason" "${output}" "other than built files of the bundle directory"

echo x >"resources/js/a b.min.js"
make_patch space --no-renames
validate space
assert_eq "name with a space: refused" "1" "${rc}"
assert_contains "name with a space: names the reason" "${output}" "other than built files of the bundle directory"

# A newline in a name must not split the record, or the part after it is read as
# the next record and hides the real name.
for source_file in $'resources/js/a.min.js\nx 100644 /evil.php' $'resources/js/a.min.js\nx 100644 evil.php' $'resources/js/a\nb.min.js'; do
    mkdir -p "$(dirname "${source_file}")"
    echo x >"${source_file}"
    make_patch newline --no-renames
    validate newline
    assert_eq "name with a newline, ${source_file@Q}: refused" "1" "${rc}"
    assert_contains "${source_file@Q}: names the reason" "${output}" "other than built files of the bundle directory"
done

mkdir -p .github/workflows
echo x >.github/workflows/evil.yml
make_patch workflow --no-renames
validate workflow
assert_eq "workflow file: refused" "1" "${rc}"
assert_contains "workflow file: names the reason" "${output}" "other than built files of the bundle directory"

mkdir -p resources/js-evil
echo x >resources/js-evil/a
make_patch prefix --no-renames
validate prefix
assert_eq "sibling directory sharing the name prefix: refused" "1" "${rc}"
assert_contains "sibling directory: names the reason" "${output}" "other than built files of the bundle directory"

# The validation reads the move as a deletion outside the bundle directory plus
# an addition inside it, and the deletion is what it refuses.
git mv other/file.txt resources/js/moved.min.js
make_patch rename -M
validate rename
assert_eq "rename from outside into the bundle directory: refused" "1" "${rc}"
assert_contains "rename: names the reason" "${output}" "other than built files of the bundle directory"

# With rename detection this move is one record that starts with the accepted
# name, and the target follows as a third field.
git mv resources/js/main.min.js evil.php
make_patch rename-out --no-renames
validate rename-out
assert_eq "built file moved out of the bundle directory: refused" "1" "${rc}"
assert_contains "built file moved out: names the reason" "${output}" "other than built files of the bundle directory"

# A copy only reads its source and adds a regular file inside the bundle
# directory, which is a plain addition.
cp other/file.txt resources/js/copied.min.js
make_patch copy -M --find-copies-harder
validate copy
assert_eq "copy into the bundle directory: accepted as an addition" "0" "${rc}"

# A patch whose old and new names differ without any rename header still
# removes the old path, so the text of the patch does not show the deletion.
cat >"${WORK_DIR}/forged-rename.patch" <<'PATCH'
diff --git a/other/file.txt b/resources/js/forged.min.js
--- a/other/file.txt
+++ b/resources/js/forged.min.js
@@ -1 +1 @@
-one
+evil
PATCH
validate forged-rename
assert_eq "forged rename without a rename header: refused" "1" "${rc}"
assert_contains "forged rename: names the reason" "${output}" "other than built files of the bundle directory"

ln -s ../../other/file.txt resources/js/link.min.js
make_patch symlink --no-renames
validate symlink
assert_eq "new symlink inside the bundle directory: refused" "1" "${rc}"
assert_contains "new symlink: names the reason" "${output}" "other than built files of the bundle directory"

# The mode line of the same patch in spellings that the patch format accepts
# and a text pattern does not match.
sed 's/^new file mode 120000$/new file mode 120000 /' "${WORK_DIR}/symlink.patch" >"${WORK_DIR}/symlink-space.patch"
validate symlink-space
assert_eq "symlink with a trailing space in the mode line: refused" "1" "${rc}"
assert_contains "symlink with a trailing space: names the reason" "${output}" "other than built files of the bundle directory"
sed 's/^new file mode 120000$/new file mode 0120000/' "${WORK_DIR}/symlink.patch" >"${WORK_DIR}/symlink-zero.patch"
validate symlink-zero
assert_eq "symlink with a leading zero in the mode: refused" "1" "${rc}"
assert_contains "symlink with a leading zero: names the reason" "${output}" "other than built files of the bundle directory"

# A symlink that is already committed keeps its mode, so the patch has no mode
# line of its own, only the index line names the mode.
rm resources/js/existing-link.min.js
ln -s ../../other/other-target.txt resources/js/existing-link.min.js
make_patch retarget --no-renames
validate retarget
assert_eq "retargeting an existing symlink: refused" "1" "${rc}"
assert_contains "retargeting a symlink: names the reason" "${output}" "other than built files of the bundle directory"

# A nested repository is staged as a submodule entry.
git init -q resources/js/submodule.min.js
git -C resources/js/submodule.min.js config user.email test@example.invalid
git -C resources/js/submodule.min.js config user.name test
git -C resources/js/submodule.min.js commit -q --allow-empty -m "Add nothing"
make_patch submodule --no-renames
validate submodule
assert_eq "submodule inside the bundle directory: refused" "1" "${rc}"
assert_contains "submodule: names the reason" "${output}" "other than built files of the bundle directory"

# The hand-over of the build job. The step stages everything before it runs
# this part, so each case stages its change first.
run_handover() {
    command rm -rf "${WORK_DIR}/tmp" "${WORK_DIR}/out"
    mkdir -p "${WORK_DIR}/tmp"
    : >"${WORK_DIR}/out"
    AUTO_PUSH="$1" BUNDLE_DIR="resources/js" RUNNER_TEMP="${WORK_DIR}/tmp" GITHUB_OUTPUT="${WORK_DIR}/out" \
        bash -c "set -euo pipefail; $(cat "${WORK_DIR}/handover.sh")" >/dev/null 2>&1
    rc=$?
    handed_over="$(cat "${WORK_DIR}/out")"
    if [ -s "${WORK_DIR}/tmp/bundle.patch" ]; then patch_written=yes; else patch_written=no; fi
}

echo two >resources/js/main.min.js
git add -A
run_handover true
assert_eq "bot pull request, change inside the bundle directory: handed over" "patchable=true" "${handed_over}"
assert_eq "bot pull request, change inside: patch written" "yes" "${patch_written}"
assert_contains "handed over patch holds the bundle file" "$(cat "${WORK_DIR}/tmp/bundle.patch")" "resources/js/main.min.js"
reset_tree

echo two >resources/js/main.min.js
git add -A
run_handover false
assert_eq "not a bot pull request, change inside: not handed over" "" "${handed_over}"
assert_eq "not a bot pull request: no patch written" "no" "${patch_written}"
reset_tree

echo two >resources/js/main.min.js
echo two >other/file.txt
git add -A
run_handover true
assert_eq "bot pull request, change also outside: not handed over" "" "${handed_over}"
assert_eq "change also outside: no patch written" "no" "${patch_written}"
reset_tree

for source_file in resources/js/modules/chart.js resources/js/modules/chart.min.js resources/js/admin.js resources/js/world-map.geojson; do
    echo two >resources/js/main.min.js
    mkdir -p "$(dirname "${source_file}")"
    echo x >"${source_file}"
    git add -A
    run_handover true
    assert_eq "bot pull request, change also to ${source_file}: not handed over" "" "${handed_over}"
    reset_tree
done

# A binary file in the bundle directory must survive the hand-over, so the
# written patch has to apply to a clean tree.
printf '\000\001\002' >resources/js/binary.min.js
git add -A
run_handover true
assert_eq "binary file in the bundle directory: handed over" "patchable=true" "${handed_over}"
reset_tree
git apply --check "${WORK_DIR}/tmp/bundle.patch"
assert_eq "binary file: the written patch applies to a clean tree" "0" "$?"

# The loop guard. A head commit that is the rebuild commit of the bot stops
# the push, any other head commit lets the step go on.
run_loop_guard() {
    guard="$(cat "${WORK_DIR}/loop-guard.sh")"
    output="$(bash -c "set -euo pipefail; ${guard:-:}; echo CONTINUED" 2>&1)"
    rc=$?
}

run_loop_guard
assert_eq "head commit of a person: the push goes on" "0" "${rc}"
assert_contains "head commit of a person: the step continues" "${output}" "CONTINUED"

git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" commit -q --allow-empty -m "Rebuild the bundle after the dependency update"
run_loop_guard
assert_eq "head commit is the rebuild of the bot: the push stops" "1" "${rc}"
assert_contains "rebuild commit: names the reason" "${output}" "does not converge"
git reset -q --hard HEAD~1

git commit -q --allow-empty -m "Rebuild the bundle after the dependency update"
run_loop_guard
assert_eq "same subject by a person: the push goes on" "0" "${rc}"
git reset -q --hard HEAD~1

git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" commit -q --allow-empty -m "Update the build tooling"
run_loop_guard
assert_eq "other commit of the bot: the push goes on" "0" "${rc}"
git reset -q --hard HEAD~1

# The check that the branch still is the head commit of the run. A stub git
# answers the remote query, and a line after the cut shows whether the step
# goes on.
mkdir -p "${WORK_DIR}/shim"
cat >"${WORK_DIR}/shim/git" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = "ls-remote" ]; then
    printf '%s\trefs/heads/%s\n' "${REMOTE_SHA}" "${HEAD_REF}"
    exit 0
fi
exec /usr/bin/env -i PATH="${REAL_PATH}" git "$@"
STUB
chmod +x "${WORK_DIR}/shim/git"

run_moved_check() {
    output="$(
        env "REAL_PATH=${PATH}" "PATH=${WORK_DIR}/shim:${PATH}" "REMOTE_SHA=$1" GH_TOKEN=token REPOSITORY=owner/repo \
            HEAD_REF=feature HEAD_SHA=aaaaaaaa \
            bash -c "set -euo pipefail; $(cat "${WORK_DIR}/moved-check.sh"); echo CONTINUED" 2>&1
    )"
    rc=$?
}

run_moved_check aaaaaaaa
assert_eq "branch at the head commit: ends successfully" "0" "${rc}"
assert_contains "branch at the head commit: the step goes on" "${output}" "CONTINUED"

run_moved_check bbbbbbbb
assert_eq "branch moved on: ends successfully" "0" "${rc}"
assert_contains "branch moved on: names the reason" "${output}" "branch moved on"
case "${output}" in
    *CONTINUED*) _harness_fail "branch moved on: the step stops" "${output}" ;;
    *) echo "PASS: branch moved on: the step stops" ;;
esac

# The creation of the commit. The stub stores each object in the test
# repository, notes the token of each call and keeps the body of the commit
# request and the arguments of the branch move. It refuses a move of the branch
# that is no PATCH or that does not pass `force` as a typed value, and it prints
# the whole answer when the call does not select the hash.
mkdir -p "${WORK_DIR}/gh-shim"
cat >"${WORK_DIR}/gh-shim/gh" <<'STUB'
#!/usr/bin/env python3
import base64
import json
import os
import subprocess
import sys

log = os.environ["GH_STUB_DIR"]
arguments = sys.argv[1:]
path = [a for a in arguments if a.startswith("repos/")][0]
if arguments[0] != "api" or not path.startswith("repos/owner/repo/"):
    sys.exit("unexpected call: " + " ".join(arguments))
endpoint = path.split("/", 3)[3]
kind = endpoint.split("/")[1]


def git(*command, stdin=None, env=None):
    result = subprocess.run(["git", *command], input=stdin, env=env, check=True, stdout=subprocess.PIPE)
    return result.stdout.decode().strip()


def answer(sha):
    print(sha if arguments[-2:] == ["--jq", ".sha"] else json.dumps({"sha": sha}))


with open(os.path.join(log, "calls"), "a", encoding="utf-8") as calls:
    calls.write(f"{kind} {os.environ['GH_TOKEN']}\n")
if os.environ.get("GH_STUB_FAIL") == kind:
    print('{"message":"Server Error"}')
    sys.exit(1)
if kind == "refs":
    if arguments[1:3] != ["-X", "PATCH"] or arguments[arguments.index("force=false") - 1] != "-F":
        sys.exit("unexpected move of the branch: " + " ".join(arguments))
    with open(os.path.join(log, "ref"), "w", encoding="utf-8") as ref:
        ref.write("\n".join([endpoint] + sorted(a for a in arguments if "=" in a)))
    sys.exit(0)
body = json.load(sys.stdin) if "--input -" in " ".join(arguments) else {}
if kind == "blobs":
    content = body["content"].encode()
    if body.get("encoding") == "base64":
        content = base64.b64decode(content)
    answer(git("hash-object", "-w", "--stdin", stdin=content))
elif kind == "trees":
    env = dict(os.environ, GIT_INDEX_FILE=os.path.join(log, "stub-index"))
    git("read-tree", body["base_tree"], env=env)
    for entry in body["tree"]:
        if os.environ.get("GH_STUB_DROP") == entry["path"]:
            continue
        if entry["sha"] is None:
            git("rm", "-q", "--cached", "--", entry["path"], env=env)
        else:
            git("update-index", "--add", "--cacheinfo", f"{entry['mode']},{entry['sha']},{entry['path']}", env=env)
    answer(git("write-tree", env=env))
elif kind == "commits":
    with open(os.path.join(log, "commit.json"), "w", encoding="utf-8") as commit:
        json.dump(body, commit)
    parents = [argument for parent in body["parents"] for argument in ("-p", parent)]
    answer(git("commit-tree", body["tree"], *parents, "-m", body["message"]))
STUB
chmod +x "${WORK_DIR}/gh-shim/gh"

# Runs the commit creation on the staged state. The first argument names a path
# that the created tree drops, the second a kind of call that fails and the third
# another script to run.
run_commit() {
    command rm -rf "${WORK_DIR}/gh-log"
    mkdir -p "${WORK_DIR}/gh-log"
    output="$(
        env "PATH=${WORK_DIR}/gh-shim:${PATH}" "GH_STUB_DIR=${WORK_DIR}/gh-log" "GH_STUB_DROP=${1:-}" "GH_STUB_FAIL=${2:-}" \
            BUNDLE_DIR=resources/js "PATCH_DIR=${WORK_DIR}/patch" \
            GH_TOKEN=run-token TOKEN=push-token REPOSITORY=owner/repo HEAD_REF=renovate/a#b \
            "HEAD_SHA=$(git rev-parse HEAD)" "RUNNER_TEMP=${WORK_DIR}/gh-log" \
            bash -c "set -euo pipefail; $(cat "${WORK_DIR}/${3:-commit.sh}")" 2>&1
    )"
    rc=$?
}

echo gone >resources/js/gone.min.js
git add -A
git commit -q -m "Add a file that the rebuild deletes" || exit 1
echo two >resources/js/main.min.js
printf '\000\001\377' >resources/js/font.bin
echo named >"resources/js/a name.min.js"
echo run >resources/js/runner.sh
chmod +x resources/js/runner.sh
git rm -q resources/js/gone.min.js
git add -A
expected_tree="$(git write-tree)"
head_sha="$(git rev-parse HEAD)"
run_commit
assert_eq "commit creation: ends successfully" "0" "${rc}"
new_commit="$(sed -n 's/^sha=//p' "${WORK_DIR}/gh-log/ref")"
assert_eq "commit creation: the commit holds exactly the validated change" "${expected_tree}" "$(git rev-parse "${new_commit}^{tree}")"
assert_eq "commit creation: the head of the pull request is the only parent" "${head_sha}" "$(git log -1 --format=%P "${new_commit}")"
assert_eq "commit creation: the subject is the one the loop guard reads" "Rebuild the bundle after the dependency update" "$(git log -1 --format=%s "${new_commit}")"
assert_contains "commit creation: the message carries the sign-off of the bot" "$(git log -1 --format=%b "${new_commit}")" "Signed-off-by: github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>"
assert_eq "commit creation: the request names no author, committer or signature, so GitHub signs it" "message parents tree" "$(jq -r 'keys | join(" ")' "${WORK_DIR}/gh-log/commit.json")"
assert_eq "commit creation: the token of the run creates the objects and the push token moves the branch" \
    "$(printf 'blobs run-token\ncommits run-token\nrefs push-token\ntrees run-token')" "$(sort -u "${WORK_DIR}/gh-log/calls")"
assert_eq "commit creation: the branch of the pull request moves without force, its name encoded" \
    "$(printf 'git/refs/heads/renovate/a%%23b\nforce=false\nsha=%s' "${new_commit}")" "$(cat "${WORK_DIR}/gh-log/ref")"

run_commit "resources/js/font.bin"
assert_eq "tree of the API differs from the validated one: refused" "1" "${rc}"
assert_contains "tree differs: names the reason" "${output}" "differs from the validated"
assert_eq "tree differs: the branch does not move" "no" "$([ -e "${WORK_DIR}/gh-log/ref" ] && echo yes || echo no)"

for failing in blobs trees commits; do
    run_commit "" "${failing}"
    assert_eq "failed call for ${failing}: the step fails" "1" "${rc}"
    assert_eq "failed call for ${failing}: the branch does not move" "no" "$([ -e "${WORK_DIR}/gh-log/ref" ] && echo yes || echo no)"
done
run_commit "" refs
assert_eq "refused move of the branch: the step fails" "1" "${rc}"
reset_tree

# The validation applies the patch to an index of its own, and the commit has to
# be compared with that one, so both parts run in one shell here.
echo joined >resources/js/main.min.js
git rm -q resources/js/gone.min.js
git add -A
expected_tree="$(git write-tree)"
make_patch joined --no-renames
mkdir -p "${WORK_DIR}/patch"
cp "${WORK_DIR}/joined.patch" "${WORK_DIR}/patch/bundle.patch"
run_commit "" "" validation-and-commit.sh
assert_eq "validation and commit in one run: ends successfully" "0" "${rc}"
new_commit="$(sed -n 's/^sha=//p' "${WORK_DIR}/gh-log/ref")"
assert_eq "validation and commit in one run: the commit holds exactly the change of the patch" "${expected_tree}" "$(git rev-parse "${new_commit}^{tree}")"

# The push job names the secret and ends without a push when it is empty. The
# step writes its result to the output file that the later steps test.
run_token_check() {
    : >"${WORK_DIR}/token-out"
    output="$(
        TOKEN="$1" GITHUB_OUTPUT="${WORK_DIR}/token-out" \
            bash -c "set -euo pipefail; $(cat "${WORK_DIR}/token-check.sh")" 2>&1
    )"
    rc=$?
    token_output="$(cat "${WORK_DIR}/token-out")"
}

run_token_check "a-token"
assert_eq "token present: the later steps are enabled" "present=true" "${token_output}"
run_token_check ""
assert_eq "token empty: the later steps stay disabled" "" "${token_output}"
assert_eq "token empty: the step ends successfully" "0" "${rc}"
assert_contains "token empty: names the reason" "${output}" "the rebuilt bundle is not pushed"

# The conditions that select a pull request are Actions expressions.
expressions="$(python3 - "${WORKFLOW_FILE}" <<'PY'
import sys
import yaml

jobs = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]
build_step = [s for s in jobs["bundle-freshness"]["steps"] if s.get("id") == "rebuild"][0]
print("BUILD=" + build_step["env"]["AUTO_PUSH"])
print("PUSH=" + jobs["push-rebuild"]["if"])
PY
)"
build_expression="$(printf '%s\n' "${expressions}" | sed -n 's/^BUILD=//p')"
push_expression="$(printf '%s\n' "${expressions}" | sed -n 's/^PUSH=//p')"
expected_build=$'${{ github.event_name == \'pull_request\' && github.event.pull_request.user.login == inputs.bot-login && github.event.pull_request.head.repo.full_name == github.repository }}'
expected_push=$'${{ !cancelled() && needs.bundle-freshness.outputs.patchable == \'true\' && github.event_name == \'pull_request\' && github.event.pull_request.user.login == inputs.bot-login && github.event.pull_request.head.repo.full_name == github.repository }}'
assert_eq "build gate: pull request event, bot author and this repository, and no secret" "${expected_build}" "${build_expression}"
assert_eq "push gate: output of the build, pull request event, bot author and this repository" "${expected_push}" "${push_expression}"

dependencies="$(python3 - "${WORKFLOW_FILE}" <<'PY'
import re
import sys
import yaml

jobs = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]
condition = "${{ steps.token.outputs.present == 'true' }}"
for step in jobs["push-rebuild"]["steps"]:
    if step.get("id") != "token":
        print("GATED" if step.get("if") == condition else "OPEN " + step.get("name", ""))
build = yaml.safe_dump(jobs["bundle-freshness"])
print("BUILD_NAMES_SECRET" if re.search(r"\bsecrets\b", build) else "BUILD_CLEAN")
for step in jobs["push-rebuild"]["steps"]:
    if "secrets" in yaml.safe_dump(step):
        print("SECRET " + step["name"])
push_env = [s for s in jobs["push-rebuild"]["steps"] if s.get("name") == "Commit the rebuilt bundle and push it"][0]["env"]
print("TOKENS " + push_env["GH_TOKEN"] + push_env["TOKEN"])
checkout = [s for s in jobs["push-rebuild"]["steps"] if s.get("name") == "Checkout the pull request head"][0]["with"]
print("CHECKOUT " + checkout["ref"] + " " + repr(checkout["persist-credentials"]))
print("HEAD " + push_env["HEAD_SHA"] + push_env["HEAD_REF"])
print("PERMISSIONS " + repr(jobs["bundle-freshness"]["permissions"]) + repr(jobs["push-rebuild"]["permissions"]))
upload = [s for s in jobs["bundle-freshness"]["steps"] if s.get("name") == "Keep the patch for the push job"][0]
print("UPLOAD_OVERWRITES" if upload["with"].get("overwrite") is True else "UPLOAD_KEEPS")
PY
)"
assert_eq "every later step of the push job depends on the token check, the build job names no secret, the checkout does without it, the token of the run creates the commit, the commit is built on the checked out head of the pull request, only the push job may write and the patch upload overwrites on a re-run" \
    "$(printf "GATED\nGATED\nGATED\nBUILD_CLEAN\nSECRET Check that a push token is present\nSECRET Commit the rebuilt bundle and push it\nTOKENS \${{ github.token }}\${{ secrets.push_token }}\nCHECKOUT \${{ github.event.pull_request.head.sha }} False\nHEAD \${{ github.event.pull_request.head.sha }}\${{ github.event.pull_request.head.ref }}\nPERMISSIONS {'contents': 'read'}{'contents': 'write'}\nUPLOAD_OVERWRITES")" "${dependencies}"

report_and_exit "bundle freshness push tests"
