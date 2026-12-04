#!/usr/bin/env bats
# Consistency between the detect pipeline and the reusable workflows
# (issue #46). Every output the classify/collect scripts emit must be
# declared in detect.outputs, gated on by a tool job's `if:`, and that
# job must appear in summary.needs. A misspelled count output makes an
# `if:` evaluate true (empty string != '0'), silently running the job
# with an empty file list — a silent-inversion failure class. These
# tests pin the chain so that drift fails CI instead.
# shellcheck disable=SC2030,SC2031

setup() {
	load ../helpers/setup
	common_setup
	QC_WF="${REPO_ROOT}/.github/workflows/quality-checks.yaml"
	A11Y_WF="${REPO_ROOT}/.github/workflows/accessibility-checks.yaml"
	CLASSIFY="${REPO_ROOT}/.github/scripts/qc-classify-changed.sh"
	COLLECT="${REPO_ROOT}/.github/scripts/qc-collect-audit-targets.sh"
	export QC_WF A11Y_WF CLASSIFY COLLECT
}

teardown() {
	common_teardown
}

@test "quality-checks detect outputs, job gates, and summary stay in sync" {
	run python3 - "${QC_WF}" "${CLASSIFY}" <<'PY'
import re
import sys
from pathlib import Path

wf_path, classify_path = sys.argv[1], sys.argv[2]
errors = []

text = Path(classify_path).read_text()
m = re.search(r"for tool in (.*?); do", text, re.S)
if not m:
    print(f"{classify_path}: cannot find the tool list loop")
    sys.exit(1)
tools = m.group(1).replace("\\", " ").split()
if not tools:
    print(f"{classify_path}: empty tool list")
    sys.exit(1)

wf = Path(wf_path).read_text()
jm = re.search(r"^jobs:\n", wf, re.M)
if not jm:
    print(f"{wf_path}: no jobs: key")
    sys.exit(1)
body = wf[jm.end():]
it = list(re.finditer(r"^  ([A-Za-z0-9_-]+):\n", body, re.M))
jobs = {}
for i, match in enumerate(it):
    end = it[i + 1].start() if i + 1 < len(it) else len(body)
    jobs[match.group(1)] = body[match.start():end]

for required in ("detect", "summary"):
    if required not in jobs:
        print(f"{wf_path}: missing {required} job")
        sys.exit(1)

detect = jobs["detect"]
summary = jobs["summary"]

sm = re.search(r"needs:\n((?:      - [A-Za-z0-9_-]+\n)+)", summary)
if not sm:
    print(f"{wf_path}: cannot parse summary.needs")
    sys.exit(1)
summary_needs = re.findall(r"- ([A-Za-z0-9_-]+)", sm.group(1))

for tool in tools:
    for key in (f"{tool}_count", f"{tool}_files"):
        expected = f"{key}: ${{{{ steps.classify.outputs.{key} }}}}"
        if expected not in detect:
            errors.append(f"detect.outputs missing {key}")
    gating = [
        name
        for name, block in jobs.items()
        if f"needs.detect.outputs.{tool}_count" in block
    ]
    if not gating:
        errors.append(f"no job gates on {tool}_count")
    for name in gating:
        if name not in summary_needs:
            errors.append(
                f"job {name} gates on {tool}_count but is missing"
                " from summary.needs"
            )

referenced = set(re.findall(r"needs\.detect\.outputs\.([a-z_]+)_count", wf))
unknown = referenced - set(tools)
if unknown:
    errors.append(f"jobs gate on unknown detect counts: {sorted(unknown)}")

for name in summary_needs:
    if name in ("detect", "summary"):
        continue
    block = jobs.get(name)
    if block is None:
        errors.append(f"summary.needs lists unknown job {name}")
    elif not re.search(r"needs\.detect\.outputs\.[a-z_]+_count", block):
        errors.append(f"summary job {name} does not gate on a detect count")

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("ok")
PY
	assert_success
	assert_output "ok"
}

@test "accessibility detect outputs, job gates, and summary stay in sync" {
	# Unlike the linter workflow, the lighthouse job gates on the urls
	# input rather than a detect count, so only the count-gated chain
	# is asserted here.
	run python3 - "${A11Y_WF}" "${COLLECT}" <<'PY'
import re
import sys
from pathlib import Path

wf_path, collect_path = sys.argv[1], sys.argv[2]
errors = []

text = Path(collect_path).read_text()
counts = re.findall(r"printf '([a-z_]+)_count=%s\\n'", text)
lists = re.findall(r"printf '([a-z_]+)<<%s\\n'", text)
if not counts or not lists:
    print(f"{collect_path}: cannot parse emitted output names")
    sys.exit(1)

wf = Path(wf_path).read_text()
jm = re.search(r"^jobs:\n", wf, re.M)
if not jm:
    print(f"{wf_path}: no jobs: key")
    sys.exit(1)
body = wf[jm.end():]
it = list(re.finditer(r"^  ([A-Za-z0-9_-]+):\n", body, re.M))
jobs = {}
for i, match in enumerate(it):
    end = it[i + 1].start() if i + 1 < len(it) else len(body)
    jobs[match.group(1)] = body[match.start():end]

for required in ("detect", "summary"):
    if required not in jobs:
        print(f"{wf_path}: missing {required} job")
        sys.exit(1)

detect = jobs["detect"]
summary = jobs["summary"]

sm = re.search(r"needs:\n((?:      - [A-Za-z0-9_-]+\n)+)", summary)
if not sm:
    print(f"{wf_path}: cannot parse summary.needs")
    sys.exit(1)
summary_needs = re.findall(r"- ([A-Za-z0-9_-]+)", sm.group(1))

for key in [f"{count}_count" for count in counts] + lists:
    expected = f"{key}: ${{{{ steps.targets.outputs.{key} }}}}"
    if expected not in detect:
        errors.append(f"detect.outputs missing {key}")

for count in counts:
    gating = [
        job
        for job, block in jobs.items()
        if f"needs.detect.outputs.{count}_count" in block
    ]
    if not gating:
        errors.append(f"no job gates on {count}")
    for job in gating:
        if job not in summary_needs:
            errors.append(
                f"job {job} gates on {count} but is missing"
                " from summary.needs"
            )

referenced = set(re.findall(r"needs\.detect\.outputs\.([a-z_]+)_count", wf))
unknown = referenced - set(counts)
if unknown:
    errors.append(f"jobs gate on unknown detect counts: {sorted(unknown)}")

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("ok")
PY
	assert_success
	assert_output "ok"
}

@test "detect diff pipelines do not swallow failures" {
	# Issue #46: `git diff ... || true` inside mapfile yields empty
	# lists, every count becomes 0, every job skips, and the summary
	# reports a false pass. Run blocks that diff must fail loudly.
	run python3 - "${QC_WF}" "${A11Y_WF}" <<'PY'
import re
import sys
from pathlib import Path

errors = []
for path in sys.argv[1:]:
    lines = Path(path).read_text().splitlines()
    i = 0
    while i < len(lines):
        m = re.match(r"^(\s+)run: \|\s*$", lines[i])
        if not m:
            i += 1
            continue
        indent = len(m.group(1))
        block = []
        j = i + 1
        while j < len(lines) and (
            lines[j].strip() == ""
            or len(lines[j]) - len(lines[j].lstrip()) > indent
        ):
            block.append(lines[j])
            j += 1
        body = "\n".join(block)
        if "git diff" in body and "|| true" in body:
            errors.append(
                f"{path}: a run block swallows git-diff failures"
                " with '|| true'"
            )
        i = j

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("ok")
PY
	assert_success
	assert_output "ok"
}
