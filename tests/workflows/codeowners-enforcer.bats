#!/usr/bin/env bats
# Minimal structural tests for .github/workflows/codeowners-enforcer.yaml
# (issue #46). The enforcer is PR-blocking but its shell only runs in CI,
# so pin the contract that makes it safe: minimal permissions, the
# expected job shape, full-SHA action pinning, and always-run cleanup.
# shellcheck disable=SC2030,SC2031

setup() {
	load ../helpers/setup
	common_setup
	COE_WF="${REPO_ROOT}/.github/workflows/codeowners-enforcer.yaml"
	export COE_WF
}

teardown() {
	common_teardown
}

@test "codeowners enforcer triggers only on pull_request" {
	run sed -n 's/^on: //p' "${COE_WF}"
	assert_success
	assert_output "pull_request"
}

@test "codeowners enforcer declares minimal permissions" {
	# Commenting on the PR needs pull-requests: write; nothing more.
	run awk '
		BEGIN { take = 0 }
		/^permissions:/ { take = 1; next }
		take && /^  [a-z-]+:/ { print }
		take && !/^  / { take = 0 }
	' "${COE_WF}"
	assert_success
	assert_equal "${output}" \
		"$(printf '  contents: read\n  pull-requests: write')"
}

@test "codeowners enforcer runs the expected PR-blocking job" {
	assert_file_contains "${COE_WF}" '  enforce-codeowners:'
	assert_file_contains "${COE_WF}" "    name: 'Enforce Code Owners'"
	assert_file_contains "${COE_WF}" '    timeout-minutes: 5'
	assert_file_contains "${COE_WF}" '    container:'
	# Dependabot PRs and forks are exempt; same-repo PRs are enforced.
	# (\[...\] escapes the ERE character class in the literal text.)
	assert_file_contains "${COE_WF}" "github.actor != 'dependabot\\[bot\\]'"
	local step
	for step in \
		'Compute changed and deleted paths' \
		'Enforce CODEOWNERS' \
		'Comment on PR' \
		'Fail Check if Codeowners Enforcer Fails'; do
		assert_file_contains "${COE_WF}" "      - name: ${step}"
	done
}

@test "codeowners enforcer cleans the runner even when steps fail" {
	local cleanup
	for cleanup in 'Container Cleanup' 'Final Runner Cleanup'; do
		if ! grep -A1 -- "- name: ${cleanup}$" "${COE_WF}" |
			grep -q 'if: always()'; then
			fail "${cleanup} must run with if: always()"
		fi
	done
}

@test "codeowners enforcer pins every action to a full commit SHA" {
	run grep -E '^[[:space:]]+uses: ' "${COE_WF}"
	assert_success
	local count=0 line
	while IFS= read -r line; do
		count=$((count + 1))
		if ! [[ "${line}" =~ @[0-9a-f]{40}$ ]]; then
			fail "action not pinned to a full SHA: ${line}"
		fi
	done < <(grep -E '^[[:space:]]+uses: ' "${COE_WF}")
	# checkout, codeowners-enforcer, github-script (comment + skipped).
	assert_equal "${count}" 4
	assert_file_contains "${COE_WF}" 'uses: actions/checkout@'
	assert_file_contains "${COE_WF}" 'uses: garretpatten/codeowners-enforcer@'
	assert_file_contains "${COE_WF}" 'uses: actions/github-script@'
}
