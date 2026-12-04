#!/usr/bin/env bats
# Unit tests for .github/scripts/qc-collect-audit-targets.sh.
# shellcheck disable=SC2030,SC2031

setup() {
	load ../helpers/setup
	common_setup
	# shellcheck source=../../.github/scripts/qc-collect-audit-targets.sh
	source "${REPO_ROOT}/.github/scripts/qc-collect-audit-targets.sh"
}

teardown() {
	common_teardown
}

# Create a repo at ${SANDBOX}/repo whose HEAD commit adds the given
# files on top of the two-commit base from init_git_repo, then point
# BASE_REF at HEAD~1 so the diff covers exactly the third commit.
repo_with_changes() {
	init_git_repo "${SANDBOX}/repo" main
	cd "${SANDBOX}/repo"
	local file dir
	for file in "$@"; do
		dir="$(dirname "${file}")"
		[[ "${dir}" == "." ]] || mkdir -p "${dir}"
		printf '<html></html>\n' >"${file}"
	done
	git add -A
	git commit -q --allow-empty -m "changes"
	BASE_REF="HEAD~1"
}

collect_logged() {
	local log="$1"
	qc_collect_audit_targets >"${log}"
}

assert_count() {
	local log="$1" list="$2" expected="$3"
	local actual
	actual="$(grep -E "^${list}_count=" "${log}" | cut -d= -f2)"
	assert_equal "${actual}" "${expected}"
}

# Print the <name> heredoc body from a collect log.
target_list() {
	local log="$1" name="$2"
	awk -v key="^${name}<<" '
		!inside && $0 ~ key { inside = 1; next }
		inside && /^QC_EOF_/ { inside = 0; next }
		inside { print }
	' "${log}"
}

assert_target() {
	local log="$1" name="$2" value="$3"
	if ! target_list "${log}" "${name}" | grep -Fxq -- "${value}"; then
		fail "${name} does not contain '${value}':"$'\n'"$(target_list "${log}" "${name}")"
	fi
}

@test "qc_collect_audit_targets requires BASE_REF" {
	cd "${SANDBOX}"
	run qc_collect_audit_targets
	assert_failure
	assert_output --partial 'source qc-resolve-base.sh'
}

@test "qc_collect_audit_targets parses urls and drops blank lines" {
	repo_with_changes
	QC_URLS="$(printf 'https://a.example/x\n\n   \nhttps://b.example/y')"
	local log="${SANDBOX}/out.log"
	collect_logged "${log}"
	assert_count "${log}" remote 2
	# Content lines are preserved verbatim, in input order.
	assert_equal "$(target_list "${log}" remote_urls)" \
		"$(printf 'https://a.example/x\nhttps://b.example/y')"
	assert_count "${log}" html 0
}

@test "qc_collect_audit_targets emits counts only when nothing matches" {
	repo_with_changes
	local log="${SANDBOX}/out.log"
	collect_logged "${log}"
	assert_count "${log}" remote 0
	assert_count "${log}" html 0
	if grep -q '<<QC_EOF_' "${log}"; then
		fail 'empty lists should emit no heredoc blocks'
	fi
}

@test "qc_collect_audit_targets keeps only existing local_html_paths" {
	repo_with_changes
	mkdir -p "${SANDBOX}/repo/docs"
	printf '<html></html>\n' >"${SANDBOX}/repo/docs/page.html"
	QC_LOCAL_HTML_PATHS="$(printf 'docs/page.html\nmissing.html')"
	local log="${SANDBOX}/out.log"
	collect_logged "${log}"
	assert_count "${log}" html 1
	assert_target "${log}" html_paths docs/page.html
	assert_count "${log}" remote 0
}

@test "qc_collect_audit_targets collects changed .html and .htm only" {
	repo_with_changes \
		page.html \
		deep/nested.htm \
		notes.mdx \
		forms.htmlx \
		readme.txt \
		vendor/skip.html \
		dist/skip.htm
	local log="${SANDBOX}/out.log"
	collect_logged "${log}"
	assert_count "${log}" html 2
	assert_target "${log}" html_paths page.html
	assert_target "${log}" html_paths deep/nested.htm
	if target_list "${log}" html_paths | grep -Fxq 'vendor/skip.html'; then
		fail 'vendor paths must be filtered out'
	fi
	if target_list "${log}" html_paths | grep -Fxq 'dist/skip.htm'; then
		fail 'build-output paths must be filtered out'
	fi
}

@test "qc_collect_audit_targets ignores deleted HTML" {
	repo_with_changes page.html
	git rm -q page.html
	git commit -q -m "remove page"
	local log="${SANDBOX}/out.log"
	collect_logged "${log}"
	assert_count "${log}" html 0
	if grep -q 'html_paths<<' "${log}"; then
		fail 'deleted paths must not be collected'
	fi
}

@test "qc_collect_audit_targets merges local paths with changed HTML" {
	repo_with_changes page.html
	mkdir -p "${SANDBOX}/repo/manual"
	printf '<html></html>\n' >"${SANDBOX}/repo/manual/extra.html"
	QC_LOCAL_HTML_PATHS="manual/extra.html"
	local log="${SANDBOX}/out.log"
	collect_logged "${log}"
	assert_count "${log}" html 2
	assert_target "${log}" html_paths manual/extra.html
	assert_target "${log}" html_paths page.html
}

@test "qc_collect_audit_targets fails loudly when the diff fails" {
	repo_with_changes
	BASE_REF="no-such-ref"
	run --separate-stderr qc_collect_audit_targets
	assert_failure 1
	# shellcheck disable=SC2154 # $stderr is set by run --separate-stderr
	assert_stderr --partial '::error::git diff against no-such-ref failed'
}
