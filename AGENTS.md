# AGENTS.md

Conventions for AI agents and contributors working in this repository — the
`magicsunday` account's shared community-health files and reusable CI workflows.

## What this repo is

This is the `magicsunday` account's `.github` repository. It holds two kinds
of files, with **account-wide blast radius**:

- **Community-health defaults** (`CODE_OF_CONDUCT.md`, `CONTRIBUTING.md`,
  `SECURITY.md`, `pull_request_template.md`, `.github/ISSUE_TEMPLATE/`) are inherited
  by every `magicsunday/*` repo that lacks its own. Editing one here changes the
  default for **all** repositories — review accordingly.
- **Reusable workflows** in `.github/workflows/` are called by sibling repos via
  `workflow_call`. A change on `main` reaches every consumer pinned to `@main` on its
  next run.
The public profile page at `github.com/magicsunday` is **not** rendered from here —
`magicsunday` is a user account, so its profile lives in the separate
`magicsunday/magicsunday` repository's root `README.md` (an org account would use
`profile/README.md` here instead).

## Rules

- **4-space indentation in every YAML file.** No tabs, never 2 spaces. The `lint.yml`
  job dogfoods `yamllint.yml` against this repo's own workflows and will fail on drift.
  A naive 2→4 conversion breaks sequence items (`- ` is two chars; the body aligns to
  the dash *content*) — reindent by structure, then verify.
- **Reusable-workflow permission cap.** A called workflow's `GITHUB_TOKEN` is capped by
  the **calling job's `permissions:`** when it declares one — a job-level block
  replaces the caller's top-level block rather than merging with it — otherwise the
  caller's top-level block, otherwise the repository default. A job-level grant inside the reusable
  workflow does not survive the move. A caller that grants less than a called job asks
  for gets a startup failure, so raise the callers before the workflow. When you add a
  scope a workflow needs, note it as
  a *caller* requirement in that workflow's own header comment (as the existing
  workflows do) — do not assume the job-level grant is enough.
- **The `needs` list of `all-security-checks` names every other job of its caller.**
  The gate job in `templates/security.yml` (the canonical caller for the
  repositories) and in `.github/workflows/security.yml` (this repository's own)
  passes or fails on the results of the jobs it depends on, so a job that is not
  listed can fail without failing the gate. Add a job and its `needs` entry in the
  same change. The job name `All security checks` is the status check that branch
  protections require, so renaming it leaves those repositories waiting for a check
  that never reports. `.github/scripts/tests/test-security-gate.sh` pins the list,
  the name and the pass and fail results for both files. The `README.md` section
  "Security gate" describes the gate and the branch protection notes.
- **Pin every tool a workflow installs, in `.github/requirements/`.** An unpinned
  install re-resolves on every run, so a new upstream release changes the behaviour of
  a gate across the whole account with nothing here having changed — and `yamllint` is
  a required check. Renovate is set up to track these files through its `pip-compile`
  manager, which `renovate.json` points at the `.txt` files of this directory. An
  inline `pip install <tool>` in a `run:` block is invisible to it, pinned or not.
  The manager reads the compile command from the header that `pip-compile` writes
  into each `.txt`, so keep that header as `pip-compile` writes it, with the
  default header and every source file named in the command.
  The automerge rules of the Renovate preset cover GitHub Actions updates, npm,
  Composer and `pip-compile` patch and minor updates, the digest, the first pin of a
  digest and the patch and minor updates of the tag of Docker images (the minor and
  major updates of the php image excepted) and the weekly lock file refresh, the
  refresh of the `pip-compile` closures included. A major bump of a tool or of a
  Docker tag stays with a person. (The rule is
  about what a workflow installs *itself*: a SHA-pinned action that brings its own
  binary, as `zizmor.yml` does, already has its version tracked by the
  `github-actions` manager.)
  Before merging a major bump by hand:
  - Read the release notes of the bumped tool, looking for a changed default or a
    removed option the gate relies on.
  - Check that the jobs installing the bumped closure passed on the pull request.
    List the installing steps with `grep -n "<name>.txt" .github/workflows/*.yml`
    and read the job each hit sits in. A reusable workflow in that list runs under
    the job that calls it, which
    `grep -nF 'uses: $/.github/workflows/<file>' .github/workflows/*.yml` finds.
    A workflow without a `pull_request` trigger did not run on the pull request.
    A green `pip-closures-fresh` only shows that each `.txt` still matches its
    `.in`, unless the bump is `pip-tools` itself.
  - For a `semgrep` bump, also check that the scan-completeness gate still holds
    against the new engine. Compare the skip reasons of the old and the new engine
    with the `SkipReason` pipeline in the comment above the allow list in
    `semgrep-report-check.sh`, run in a container that has the closure installed.
    A reason the new engine adds needs the decision that the allow list rule in the
    scan report bullet below describes.
- **Each `.txt` here is a hash-locked closure, compiled from the matching `.in`.**
  Pinning only the direct requirement (the version line in `semgrep.in`) still
  lets `pip install -r` re-resolve every transitive dependency live on each
  run — the direct pin
  stops an upstream release from changing the tool version, but not from changing
  what it depends on. Bump the version in the `.in` file, then regenerate matching
  the runner these tools actually install on. Re-derive which Python version and
  runner that is (both currently `'3.14'` on `ubuntu-latest`, i.e. linux/amd64):

  ```bash
  grep -h "python-version:\|runs-on:" .github/workflows/code-scanning.yml .github/workflows/yamllint.yml .github/workflows/lint.yml
  ```

  Pin the container platform explicitly, or a Docker host on a
  different architecture (e.g. Apple Silicon) resolves different wheels/hashes
  than the runner installs and `--only-binary=:all:` then fails the install rather
  than silently degrading:
  `docker run --rm --platform linux/amd64 -v "$PWD/.github/requirements:/work" -w /work python:3.14 bash -c "pip install --only-binary=:all: --require-hashes -r pip-tools.txt && pip-compile --allow-unsafe --generate-hashes --output-file=<name>.txt <name>.in"`
  (run from the repo root — the mount source is relative to the caller's `$PWD`).
  Pinning the `pip-tools` version too avoids tool-version-driven hash churn
  between two regenerations of the same `.in`, so a genuine dependency change
  doesn't hide inside noise from an unrelated `pip-tools` bump — it does not by
  itself guarantee byte-identical output across time, since pip-compile still
  resolves transitive versions against whatever the live index currently serves.
  When the compile ends in `ResolutionImpossible` because the committed `.txt` holds
  pins that the bumped tool no longer allows, add `--upgrade-package <package>` to the
  `pip-compile` call for each package whose pin is in the way. The error output may
  not name all of them, so include the related packages of the `.txt` as well. Read
  the diff of the `.txt` afterwards for version changes of any other package.
  For a bump of `pip-tools` itself, compile `pip-tools.txt` first and run that compile
  a second time, because the first run still uses the old version.
  Verify the result installs before committing, in the same container so the
  platform and Python version actually match what CI installs against (run
  from the repo root, same as the regenerate command above):
  `docker run --rm --platform linux/amd64 -v "$PWD/.github/requirements:/work" -w /work python:3.14 pip install --only-binary=:all: --require-hashes -r <name>.txt`.
  The header that `pip-compile` writes into a `.txt` records the command that
  produced it, and the freshness check below compares it byte for byte, so a
  `pip-tools` bump can change every header without changing any pin. Regenerate
  all closures then, not only the one whose `.in` changed. Never
  hand-edit a `.txt` — the next compile overwrites
  it, and a hand-added line carries no hash. The install steps pass
  `--require-hashes` together with `--only-binary=:all:`, so a resolved package
  lacking a wheel for that platform, or a hash mismatch, fails the install rather
  than resolving to something unverified. `pip-tools.txt` is the same kind of
  hash-locked closure, compiled from `pip-tools.in` the same way — it exists so
  the `pip-tools` version the CI freshness check below installs itself comes from
  a pinned, Renovate-tracked file rather than a bare inline `pip install`,
  which the "Pin every tool a workflow installs" rule above forbids. `lint.yml`'s
  `pip-closures-fresh` job installs `pip-tools` from that closure, checks every
  committed `.txt` has a matching `.in` (an orphan of either fails the job), then
  for every `.in` file present regenerates the matching `.txt`, stages it, and
  diffs the STAGED copy against the committed one (`git add` then
  `git diff --cached --exit-code`) — plain `git diff` is silent on an untracked
  path, so this also catches a new `.in` whose `.txt` was never committed at
  all, not only a stale one. It runs on every pull request and on every push to
  `main`/`master` (`lint.yml`'s own triggers), so a bumped `.in` with a
  forgotten regeneration no longer stays green. This relies on `pip-compile`
  treating an already-committed output file as its resolution baseline (no
  `--upgrade`), the same baseline-reuse behaviour — and the same caveat about
  it — described above.
- **Read the effect of a change to `renovate-config.json` with the Renovate dry run,
  not with the preset test.** `test-renovate-preset.sh` and `test-renovate-automerge.sh`
  pin the content of the rules, and only a Renovate run shows what the rules do to a repository that uses
  the preset. `renovate-dry-run.yml` starts by hand, runs Renovate with the dry run
  set to full against one repository of the account and writes no pull request,
  no branch and no commit. Its last step reads the report and fails when Renovate
  would propose any update for the shared workflows, which the preset keeps
  unpinned, or when the report never saw them. `renovate-dry-run.sh` carries that
  evaluation, and `test-renovate-dry-run-report.sh` and `test-renovate-dry-run.sh`
  pin it and the properties that keep the workflow harmless (a start only by hand,
  a read-only token, no secret, a pinned action). A workflow that starts by hand
  can be started only once it exists on the default branch, so a change to the
  preset runs against the dry run after its merge, and the next run is the check.
- **A scan report is only uploaded once the report itself says it is complete.**
  Code scanning reads what an uploaded report omits as *fixed*, so a scan that
  quietly covered less than the tree retires real alerts, and an exit code does not
  carry that. `code-scanning.yml` sources `.github/scripts/lib/semgrep-report-check.sh`
  to check a skip inventory; its comments hold the mechanics
  and the commands that re-derive them. `lint.yml`'s `semgrep-smoke` job sources the
  separate `.github/scripts/lib/semgrep-smoke-helpers.sh` for its own
  `build_minified_fixture()` and `assert_absent_from_json_array()` helpers — split out
  because neither is a dependency of the production completeness gate (issue #99).
  Two prohibitions before you edit `semgrep-report-check.sh`: do not
  drop the flags it calls load-bearing, and do not turn its allow list of tolerated
  skip reasons into a deny list — widen that list only for a reason meaning the
  file was never a scan target or its content cannot carry a finding any rule
  could make, and only against the
  engine's own definition. `minified` was carried as a tolerated exception to both
  grounds until issue #50 verified against the pinned engine that it cannot occur
  through this workflow's invocation — it is not on the list. The same
  function also compares the caller's git-tracked SYMLINKS and
  GITLINKS/submodules (never the whole `git ls-files` tree — an earlier
  version did, and false-positived on an ordinary tracked binary asset that
  Semgrep itself never enumerates either, see the script's own comment)
  against `.paths.scanned ∪ .paths.skipped` when the caller passes its
  checkout root — the confirmed gap this closes is a git-tracked symlink,
  which the pinned engine neither scans nor lists as skipped, so it leaves
  no trace in the inventory for the reason-based check above to catch
  (issue #49). A repository that legitimately keeps one declares its path
  through this workflow's `excludes` input — a caller-configured exclusion,
  distinct from the workflow's own hardcoded `--exclude '*.min.js'` flag,
  though both reach the same tolerated `cli_exclude_flags_match` skip
  reason. The same file's `warn_tracked_archives()` is a separate, purely
  informational check called right after: it names every git-tracked path
  whose extension marks it as an archive/container format (`.zip`, `.jar`,
  `.tar`, ...) — content the pinned engine is opaque to the same way it is to
  an ordinary tracked binary asset — as a `::notice::`, and it never fails
  the job (issue #90). Unlike the completeness check above, it has no
  `excludes`-based way to quiet a specific path; the notice recurs on every
  run for as long as the archive stays tracked.
- **When to harden the scan-completeness gate further — the stopping rule.** The
  gate (`semgrep-report-check.sh` and the libs it sources) has been hardened through
  a long run of issues, several of them follow-ons that an earlier round introduced
  (#65's stderr suppression caused #69's swallowed diagnostic). The threshold those
  issues actually applied, written down so the next "this could theoretically fail
  too" report is a lookup rather than a fresh debate (issue #105). A gap here is
  fleet-wide. Every consumer repository uploads through this one gate, and a report
  that silently covered less retires real alerts (see the bullet above). So the
  default stays to reproduce a concern against the pinned engine first, with one
  exception. A case is a report together with the tree it is checked against. Its
  verdict is the return value of the check function itself, read in a shell
  without errexit.
  - A change that can only turn previously passing cases into failures, using only
    report or repository state the gate already consults and the outcome of
    evaluating it, may land on a plausible but unreproduced theory that those
    cases should fail. It must show the following. A regression test fails on the
    old code and passes with the change. A known-good case exercises the changed
    check and stays accepted (real pinned-engine output or a fixture derived from
    it). The existing tests for rejected cases still pass. An issue or code
    comment names the invariant the gate already holds that the new failure
    enforces, and says why no previously rejected case can become accepted. A
    failure that rests on a new assumption about valid output or tree contents
    does not qualify, and neither does a change that also changes what the
    report covers. #65 is the precedent. Its check only makes the function
    itself fail on a report it could not evaluate, where a caller without active
    errexit saw success. It was fixed although its own text says the crash is
    "currently **not reachable through Semgrep's real output**".
  - A change that starts consulting report or repository state and thereby changes
    which cases pass, lets any previously rejected case pass (a new skip reason
    tolerated, or a parser path or fallback that lets more cases pass), or changes
    what the report covers (a workflow flag that narrows the scan), needs a
    reproduction against the pinned engine first. Record it in the issue or the
    code comment, together with the command that re-derives it. A change that
    alters which cases pass without meeting the first bullet belongs to this one.
    #92 is the precedent. It is labelled `wontfix` and was never implemented,
    because it would have consulted the `.errors` field for a state that "could not
    be reproduced" against the pinned engine.
  - Neither rule covers a change that keeps both the set of passing cases and what
    the report covers the same, since that is no hardening. Ordinary regression
    evidence must support that claim, and existing tests suffice only where they
    cover the changed behavior. A report that only restates an existing guarantee
    in new words is closed with a pointer to the check that already holds it.
  This is a rule for this gate only, because of that blast radius; everywhere else
  the general "reproduce first" default stands.
  A single-language (Python) rewrite of the gate was evaluated and **deferred**
  (issue #108). The bug class it targeted — the same escaping written twice, in
  bash and in jq, kept in parity by hand (#78, #80, #83) — was already closed
  structurally by #91: `sanitize_for_annotation()` itself runs jq, and every
  bash/jq site interpolates the one `ANNOTATION_SANITIZE_JQ_FILTER` constant, so
  those sites are identical by construction. The remaining second copy is
  Python-side (`find_workflow_call_targets.py`, pinned by
  `test-sanitize-stderr-parity.sh`), and a rewrite would not remove it, because
  `commit-convention.yml` would still need the bash sanitizer. Against that, a
  rewrite means replacing the whole gate and its tests, which #108 judged to carry
  real migration risk. Revisit it when one of these happens: a divergence between
  two sanitizer implementations reaches `main` despite the parity tests; a
  pinned-engine bump needs the gate's jq report filters re-derived anyway; or the
  gate needs a change that the second bullet above governs and that bash cannot
  express without a second escaping path.
- **When a reusable workflow's `run:` block grows real logic (argument
  construction, report assertions — a bare exit-code check is usually too small to
  be worth this) worth pinning against regression, put it in `.github/scripts/lib/*.sh`,
  sourced by the workflow rather than duplicated into it,** with a matching
  `.github/scripts/tests/test-*.sh` that sources the SAME file. `lint.yml`'s
  `shell-tests` job runs every `test-*.sh` on push to main/master and on every pull
  request, so a regression in that logic fails CI before it reaches a caller — a
  workflow-only copy could drift silently, since nothing else re-checks a `run:`
  block. `code-scanning.yml` is migrated this way (`semgrep-excludes.sh`,
  `semgrep-report-check.sh`, `semgrepignore-guard.sh`,
  `annotation-sanitize.sh`, `retry.sh`, `semgrep-prune-dirs.sh`), as is
  `ai-issue-labeler.yml` (`ai-issue-labeler.sh` — request construction,
  label-set filtering and response parsing) and `zizmor.yml` (`canonical-file-guard.sh` — the
  caller's `.github/zizmor.yml` against the canonical copy this reusable
  workflow checks out via `job.workflow_repository`/`job.workflow_sha`).
  `canonical-drift.yml` — this repository's own scheduled, account-wide
  sweep for canonical files listed in `.github/canonical-files.json`, not a
  reusable workflow (issue #87) — keeps its logic in `canonical-drift.sh`
  the same way, with `gh` replaced by a fixture-serving function in
  `test-canonical-drift.sh`. Its manifest also holds `template_sets`, whose
  canonical content is a directory of another repository's default branch
  read at sweep time, with the identity lines of the PHP files rendered from
  each module's `Make/module.mk`, so a change to the manifest keys needs
  `assert_canonical_manifest_valid` and its tests updated together.
  `lint.yml`'s own `semgrep-smoke` job follows the same pattern
  (`semgrep-smoke-helpers.sh`, split out of `semgrep-report-check.sh` per the
  scan-report-completeness bullet above). `lint.yml`'s `workflow-catalog-fresh`
  job takes a related but different shape: `workflow_catalog.py` —
  cross-checking every `workflow_call`-declaring file under
  `.github/workflows/` against the catalog, issue #101, every catalog
  entry back against those files, issue #116, and README.md's committed
  text against `render_table()`'s output — is a plain Python module invoked directly
  from `lint.yml`, not a bash wrapper sourced the way the examples above
  are. Getting the reverse direction right took many review rounds and
  several full rewrites — bash/`sed`/regex, then a real per-row Python
  tokenizer, then two GFM-block-precedence-aware designs, then rendering
  README.md through cmark-gfm and reading a real `<table>` element back
  out of the HTML — each closing one bypass class while a PR-controlled
  README.md's markdown/HTML kept offering a new one to exploit, because a
  human-editable document has no structure the checker can trust without
  re-deriving it every time. `workflow_catalog.py` instead moves the
  source of truth to `.github/workflow-catalog.json` — a plain JSON object
  mapping each workflow filename to its `purpose`/`permissions` — and
  generates README.md's catalog table from it. README.md's `<!--
  workflow-catalog:start -->`/`<!-- workflow-catalog:end -->` markers wrap
  the exact text `render_table()` must produce; the freshness check
  (`check_freshness()`) is a plain string comparison against that text,
  never a parse of it, and its error message names the `--write` command
  to regenerate it (`python3 .github/scripts/lib/workflow_catalog.py
  --write README.md .github/workflow-catalog.json`). This removes the
  "does the automated check see the same table a human does" question the
  earlier designs kept re-litigating for README.md's own committed bytes
  — there is no longer a table for the checker to interpret there, only a
  string it can compare — but it does not make
  `.github/workflow-catalog.json`'s VALUES trustworthy content: that file
  is exactly as PR-controlled as README.md ever was. `render_table()`
  therefore renders a raw HTML `<table>` with every value passed through
  `html.escape()`, rather than markdown pipe-table syntax with a
  hand-picked list of forbidden characters (successive review rounds each
  found one more markdown/HTML metacharacter the previous round's
  denylist missed) — see `_reject_unsafe_cell_text()`'s own comment for
  what escaping does and does not cover, and why a Unicode control,
  format, separator, or combining-mark character stays a hard rejection
  regardless. `_find_marker_span()` requires exactly one marker pair,
  closing a bypass where a duplicated pair elsewhere in the file was
  never compared to anything. It still imports
  `find_workflow_call_targets.py` directly into the same process (no
  subprocess/temp-file handoff, since both halves are Python) — pinned
  via `.github/requirements/pyyaml.in`/`pyyaml.txt` the same way
  `semgrep.in`/`yamllint.in` are, and unit-tested directly by
  `test_workflow_catalog.py` and `test_find_workflow_call_targets.py`
  (each run through its own `test-*.sh` wrapper, since `run-tests.sh`'s own
  glob only picks up `test-*.sh`, not `test_*.py`). `find_workflow_call_targets.py`'s
  own stderr-diagnostic sanitizer is a second, Python-side transcription of
  `annotation-sanitize.sh`'s escape-then-fold algorithm (a Python process
  cannot import a bash `readonly` constant the way `semgrep-report-check.sh`
  does) — `workflow_catalog.py` reuses that same function directly
  rather than carrying a third copy, kept from silently drifting apart by
  `test-sanitize-stderr-parity.sh`, a value-based drift guard run over a
  shared fixture list, mirroring `test-annotation-sanitize-jq-parity.sh`'s
  role for the bash-only call sites.
  `yamllint.yml` and `i18n.yml` carry comparable inline
  `run:` logic that was deliberately left un-migrated when this convention was
  introduced (GH-47) — extending it to those is a separate decision, not something
  this bullet already claims is done. A **reusable, `workflow_call`-only**
  workflow never has its own repository in the workspace, so it cannot source a
  local `.github/scripts/lib/*.sh` file directly — `commit-convention.yml`
  checks this repository out at the executing workflow's own revision first
  (the `job.workflow_repository`/`job.workflow_sha` shape the "Read a reusable
  workflow's own files with the `job` context" bullet below prescribes) and
  sources `annotation-sanitize.sh` from that checkout, rather than duplicating
  the sanitizer inline (GH-127). Its subject predicate follows the same route
  (`commit-subject-predicate.sh`, issue #107): the decision table that pins it,
  `test-commit-subject-predicate.sh`, runs in `shell-tests` like every other
  test here AND is run again by `commit-convention.yml` from that same
  checkout on the consumer's runner, so the one table also guards the
  consumer's effective locale — a single code path, not an inline copy.
- **The core overlap job of `i18n.yml` compares module catalogues with webtrees core.**
  webtrees merges a module's compiled catalogue over its own, so a filled entry
  replaces the core text in the whole installation. The job fails on any
  non-empty translation of a text that core translates in the same locale (the
  key is context, msgid and plural msgid, so a singular entry never shadows a
  core plural). An empty entry is fine because it is not compiled. So is a
  fuzzy module entry and a module plural entry with an empty first form, which
  the module build leaves out. On the core side a fuzzy entry and a plural entry
  with any filled form still count as translated. Each explicit tag is checked
  against the release list, and the German catalogue of every release must
  exist, so a mistyped tag or a changed layout of the core repository never
  reads as clean while a module with only locales that core lacks passes. The
  job is on by default, because the webtrees modules are the only callers of
  `i18n.yml`, and a repository that is no webtrees module sets
  `check-core-overlap: false`. The logic is `scripts/lib/i18n_core_overlap.py`,
  which reads the catalogues through `polib` (hash-locked in
  `requirements/polib.txt`) and is unit-tested by `test_i18n_core_overlap.py`
  through its `test-*.sh` wrapper. The script also lists the module locales
  (`locales` subcommand) and is the one place that refuses a catalogue
  directory name that is no locale tag, because the workflow step builds its
  request URLs from that list. The release tags come from the caller's
  `fisharebest/webtrees` constraint, or from `core-tags` when the constraint
  uses syntax the script does not resolve. A pull request can only create an
  overlap by changing a catalogue, that constraint or the `core-tags` input
  of a caller workflow, so a separate `core-overlap-scope` job lists the
  changed files and the check job runs only when one of them is below
  `lang-dir`, is the root `composer.json` or is a workflow file. Every
  other event, a pull request whose changed files cannot be listed and a
  failed scope job run the check. The check job keeps its name, so a repository can require it, and
  `test-i18n-core-overlap-scope.sh` pins both directions.
- **The source copies job of `i18n.yml` rejects catalogue entries that repeat their own source text.**
  The message ids of a module are its source texts, so a translation equal to
  its message id carries nothing and an empty entry shows the same text through
  the gettext fallback. A singular entry is a copy when its translation equals
  the message id. A plural entry is a copy only when every form is filled and
  each one equals the message id or the plural message id, because a plural
  entry in which one form differs from both source texts is a real translation.
  A fuzzy and an obsolete entry are not looked at. Every locale below
  `lang-dir` is checked, `en-GB` included, since a British catalogue holds only
  the British variants. The job is on by default for the same reason as the
  core overlap job and a repository that is no webtrees module sets
  `check-source-copies: false`. The logic is `scripts/lib/i18n_source_copies.py`,
  which shares the catalogue reading and the annotation escaping of
  `i18n_core_overlap.py` and is unit-tested by `test_i18n_source_copies.py`
  through its `test-*.sh` wrapper. The job needs no scope job, because it reads
  only the catalogues and costs little.
- **The pipeline freshness job of `i18n.yml` does not fail on moved source references.**
  The `#: src/File.php:LINE` lines of a catalogue shift with every unrelated code
  change, and a contributor without the pipeline cannot refresh them. The job
  stages the result of `make lang` and passes when the staged diff consists of
  those lines alone. Any other change fails it: an entry that is added, removed
  or changed, a compiled catalogue that differs, and a file that is created,
  deleted, renamed or changed in mode. The decision is
  `i18n_only_references_changed` in `scripts/lib/i18n-freshness.sh`, which the job
  sources from a checkout of this repository made after the staging, so that the
  checkout stays out of the staged diff. `test-i18n-freshness.sh` pins both
  directions against real staged changes, and `test-i18n-freshness-step.sh` runs
  the step itself, extracted from the workflow, for each of its outcomes.
- **The `p/*` Semgrep rule packs `code-scanning.yml` scans with cannot be pinned or
  vendored.** The Semgrep Rules License v. 1.0 forbids distributing the rules or
  making them available to others as a service, which a commit to this public,
  account-wide repository would be; and `semgrep scan --config` has no versioned or
  digest-addressed form of a registry entry — `p/<name>` is a mutable alias with no
  pinned variant (verified 2026-08-28 against `semgrep scan --help`'s `--config`
  section, and against the still-open upstream feature request for offline/cached
  rulesets; issue #44 has the full chain — re-check both before trusting this claim
  past that date). What the workflow does instead is retry the scan once, via
  `.github/scripts/lib/retry.sh`'s `run_with_retry()`, so a transient registry
  outage does not fail a run that a moment later would have succeeded — this
  narrows the failure window, it does not pin the policy. A renamed or removed rule
  pack is a permanent failure and simply fails the same way on the retry.
- **Read a reusable workflow's own files with the `job` context, never the `github`
  one.** A reusable workflow's `actions/checkout` fetches the **caller's** repository,
  so this repository's files are not in the workspace. Check them out separately with
  `repository: ${{ job.workflow_repository }}` and `ref: ${{ job.workflow_sha }}` —
  the revision of the workflow being executed, so a file always matches the workflow
  reading it — then remove that checkout before the job inspects the tree. Check
  first that the path is free: that removal is unconditional, so a caller that
  happens to keep a path of that name would have it dropped from the workspace,
  and with it from whatever the job goes on to lint or scan — without anything
  being reported as missing. Fail with a message naming the path instead.
  The guard exists only for a job that also checks the caller out —
  `ai-issue-labeler.yml` and `commit-convention.yml` never do, so they skip
  it (nothing can collide). `commit-convention.yml` also skips the removal:
  no later step there inspects the workspace.
  `github.job_workflow_sha` looks like the right property and is **not**: it exists
  only as an OIDC claim and interpolates to an empty string here, which
  `actions/checkout` silently treats as "default branch". Measured on the remote
  call shape and on the workspace-relative `./` shape, which did not cover the
  self-repository form below. Because that failure is silent, assert both values are
  non-empty before using them. This
  repository's own callers use GitHub's self-repository form,
  `uses: $/.github/workflows/...`, which GitHub documents as resolving to the
  repository and commit of the running workflow
  (https://github.blog/changelog/2026-07-30-reference-same-repository-actions-with-self-repository-syntax/).
  `job.workflow_*` is unavailable on GitHub Enterprise Server.
  That is irrelevant for this account, which is github.com-hosted.
  The checkout runs on the **caller's** `GITHUB_TOKEN`, so it resolves only while this
  repository is public — making it private would red `yamllint`, a required check in
  several repositories.
- **Validate a workflow-file change before merge.** A reusable workflow cannot be
  exercised as a consumer calls it from a PR on this repo alone, because this
  repository's own PR-triggered callers use the self-repository form and so run the
  PR's copy, not the `@main` ref. For a consumer-shaped check, point one consumer
  caller at `@<branch>`, let its real CI run, confirm green, then flip back to `@main`.
  **That does not work for a caller triggered by an `issues` event**, nor for any other
  event that GitHub documents as running the default branch's copy of the workflow
  file (the `issues` row of its "Events that trigger workflows" page lists the last
  commit on the default branch): a caller changed on a branch is never executed, and
  changing a consumer's default branch is no way to try a change. Re-derive it by
  checking that the `headSha` of the newest run from
  `gh run list -R <owner>/<repo> --event issues --limit 1 --json headSha` is a commit
  of the default branch and never one that exists only on the branch under test.
  Validate such a caller this way instead, always on a commit pinned with
  `git rev-parse <ref>`, and only for your own branch or for a commit whose `run:` text
  and sourced library you have read in full (a fork PR must be fetched into a local ref
  first), because step 2 runs that code with your own credentials:
  1. Create a throwaway issue in this repository, which calls the AI issue labeler
     through its own caller, with a unique title, a type label and a `priority:` label.
     Its real run is only the baseline, because it uses the default branch's copy of the
     workflow. Wait for the run whose `displayTitle` equals that title
     (`gh run list --event issues --json databaseId,displayTitle,status` carries the
     issue title for these events), because the real labeler runs on every issue created
     and the run of another issue is no baseline. After that run has finished, note the
     issue's labels as the starting set, and confirm with `gh issue view <n> --json title`
     that the number you will use is this issue, since every later run and the label
     removals act on it.
  2. Read the step by its name (for the labeler, "Classify and label the issue") from
     the workflow file at the pinned commit (`git show <commit>:<path>`, then the
     matching entry under `jobs.<job>.steps`) and run its `run:` text with `bash`. Set
     the variables its `env:` block names (`REPO`, `ISSUE_NUMBER`, `ISSUE_TITLE`,
     `ISSUE_BODY`, `SCRIPT_LIB` pointing at a directory that holds the library copied
     from the same commit, and `ANTHROPIC_API_KEY` set to any dummy value, because the
     script runs under `set -u` and expands it before the stub is reached), and leave
     `gh` on its own credentials. Replace only `curl` with an executable earlier on
     `PATH` that prints the fixed model response and then the HTTP status line the step
     reads. The response must offer a label that exercises the changed path (for a
     change to the exclusive-kind guard, a different repository label of a kind the
     starting set already carries, absent from the starting set), otherwise no run can
     show a difference. Use the same stub for every run.
  3. Run the same step from the base commit (`git merge-base origin/<default-branch>
     <commit>` after `git fetch origin <default-branch>`, with the pinned commit from
     step 2) as the control, with the library from the base commit as well. Before every
     manual run, the first one included, repeat the title check from step 1 and restore
     the issue's labels to the starting set by removing the labels the earlier run added,
     one at a time through `DELETE repos/<owner>/<repo>/issues/<n>/labels/<name>` with
     the name URL-encoded. Use this one issue for all runs, so every run starts from the
     same labels. Compare the final labels and the step's log line of each run. The
     control must reproduce the behaviour the change alters, otherwise the check proves
     nothing.
  4. Close the throwaway issue as not planned afterwards.

  The check does not cover the outgoing request or the Actions plumbing (permissions,
  secrets), so confirm once on a real event after the merge and note that confirmation
  as an open item on the PR.
- **Least privilege.** Every workflow declares the narrowest `permissions:` it needs.
  Do not widen a scope without a concrete reason.
- **No secrets passing.** The workflows run on the caller's `GITHUB_TOKEN`. Do not
  declare a NEW `on: workflow_call: secrets:` input on a reusable workflow unless it
  genuinely needs a non-default token. The exceptions are the workflows that the
  command below prints.
  `ai-issue-labeler.yml` calls the Anthropic API, which needs its own key, and this
  account has no org-wide secret inheritance to source it from. Every consuming
  repository configures its own `ANTHROPIC_API_KEY` and passes it through explicitly
  (see that workflow's own header comment for the exact shape).
  `bundle-freshness.yml` takes the optional secret `push_token`, because a push with
  the token of the workflow run creates checks that wait for the approval of a person.
  The secret only moves the branch. The commit itself is created through the API with
  the token of the workflow run, because GitHub then signs it, so every caller
  grants `contents: write`. Without the secret the workflow only reports. Re-derive per-file, since a
  plain `grep -rl "^\s*secrets:"` also matches a caller job's `secrets:` block that
  PASSES a value into such a workflow — a different YAML shape for a different
  purpose, e.g. `issue-labels.yml`'s own caller job — rather than a reusable
  workflow DECLARING one. This command MUST stay in a fenced code block, not an
  inline span: an agent reads this file's raw text, where markdown's soft-wrap
  reflow never happens, and a multi-line shell command split across bare
  prose lines without line-continuations silently becomes several disconnected
  statements instead of one — reproduced live, it hangs waiting on stdin rather
  than failing loudly.

  ```bash
  for f in .github/workflows/*.yml; do
      awk -v f="$f" '
          /^on:/ {inon=1}
          inon && /workflow_call:/ {wc=1}
          inon && wc && /^[[:space:]]*secrets:/ {print f; exit}
          /^jobs:/ {exit}
      ' "$f"
  done
  ```

  Should print only `.github/workflows/ai-issue-labeler.yml` and
  `.github/workflows/bundle-freshness.yml`.
- **A `pull_request` run gives the PR real influence over execution — that is the model,
  not a leak — though the reach differs by shape.** In the same repo as the PR (this
  repo's own `lint.yml`, triggered directly), GitHub takes the workflow file itself from
  the PR's merge commit — the PR *is* the check. Called via `workflow_call` from a sibling
  repo (`bundle-freshness.yml`, `php-quality.yml`), the PR cannot rewrite that reusable
  workflow's content — but it fully controls its own repo's *caller* file, including
  whether to invoke the check at all, and the manifest/lockfile content any invoked
  package-manager step resolves. Either way, no gate declared inside a reusable workflow
  here can be trusted to bind an unwilling fork PR — package-manager-level hardening (a
  resolver flag, a lockfile content check) is theatre once the PR can just skip the step
  that runs it. One relevant control here is the *consumer repository's*
  fork-PR-contributor-approval setting (GitHub also offers separate workflow-execution
  protections beyond it — out of scope for this bullet): re-derive with
  `gh api repos/OWNER/REPO/actions/permissions/fork-pr-contributor-approval` (substitute
  the real owner/repo — a literal `<owner>`/`<repo>` is shell redirection syntax).
  `all_external_contributors` requires approval from a collaborator with write access for
  every external run; `first_time_contributors` (this account's observed default, across
  its untouched repos) requires it only until the contributor has one commit or PR merged
  into the repo — a returning contributor, or their later-compromised account, then runs
  unapproved; a third, more permissive value, `first_time_contributors_new_to_github`,
  additionally requires the contributor to be new to GitHub itself. All claims here about
  GitHub's own platform behaviour verified 2026-09-02 against GitHub's Actions-trigger and
  Actions-settings docs — re-check before trusting them past that date.
- **Harden Runner.** `ai-issue-labeler.yml` is the first workflow in this account to
  add a `step-security/harden-runner` step, in `audit` (not `block`) mode — it is also
  the first to call an external service (the Anthropic API) while holding a repository
  secret, which is the shape Harden Runner exists to audit. Re-derive before trusting
  this: `grep -rl "harden-runner" .github/workflows/` should return only that file; the
  moment a second workflow adds one, this "no other reusable workflow here carries one"
  claim is stale and adding it elsewhere is a separate decision, not a convention this
  bullet already claims is universal.

## Commits

- Subject line: enforced by `.github/workflows/commit-convention.yml`, whose header
  holds the normative definition. A subject starting with `GH-` must match
  `^GH-\d+: <capital>`; every other subject must start with a capital. No
  conventional-commit prefixes and no path-like starts, whatever their case.
  `Merge …` / `Revert …` subjects git writes itself are exempt. The gate does NOT
  enforce that commits on a `GH-<N>` branch carry the prefix — it is keyed on the
  subject alone, so that the rule stays decidable for commits already on `main`,
  where the branch no longer exists.
  Do not restate the rule as "optionally prefixed `GH-<N>: `" — that folds the two
  branches into one optional group, which enforces nothing after the prefix,
  because the group can be skipped and the `G` of `GH-` then satisfies the capital
  on its own.
- One concern per commit; keep style/lint fixes separate from content changes.
- **No** `Co-Authored-By:` trailer or other AI attribution.
- Commit only after the relevant lint/CI is green.
