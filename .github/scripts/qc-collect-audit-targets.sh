#!/usr/bin/env bash
# Collect axe/Lighthouse audit targets for the a11y detect job
# (issue #46). Prints GITHUB_OUTPUT fragments to stdout — one
# "<name>_count=n" line per list plus a heredoc block for each
# non-empty list, exactly like qc-classify-changed.sh. The caller
# redirects stdout into $GITHUB_OUTPUT.
#
# Usage: qc_collect_audit_targets   (run with cwd at the repo root)
# Requires:
#   BASE_REF              resolved by sourcing qc-resolve-base.sh first
#   QC_URLS               newline-separated URLs (urls workflow input)
#   QC_LOCAL_HTML_PATHS   newline-separated repo-relative HTML paths
#                         (local_html_paths workflow input)
# Emits:
#   remote_urls / remote_count   URLs to audit remotely
#   html_paths  / html_count    existing HTML files to audit locally
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=qc-write-multiline-output.sh
source "${script_dir}/qc-write-multiline-output.sh"

qc_collect_audit_targets() {
	: "${BASE_REF:?source qc-resolve-base.sh before calling}"

	local -a remote_urls=() extra_html=() changed_html=() html_paths=()

	mapfile -t remote_urls < <(
		printf '%s\n' "${QC_URLS:-}" |
			sed '/^[[:space:]]*$/d'
	)

	mapfile -t extra_html < <(
		printf '%s\n' "${QC_LOCAL_HTML_PATHS:-}" |
			sed '/^[[:space:]]*$/d'
	)

	# A failed diff must fail loudly: swallowing it would emit zero
	# counts, skip every audit job, and report a false pass (issue #46).
	local changed_raw
	if ! changed_raw="$(
		git diff --name-only --diff-filter=ACMR "${BASE_REF}"...HEAD
	)"; then
		echo "::error::git diff against ${BASE_REF} failed;" \
			"cannot collect audit targets." >&2
		return 1
	fi
	mapfile -t changed_html < <(
		printf '%s\n' "${changed_raw}" |
			grep -E '\.html?$' |
			"${script_dir}/qc-filter-changed-paths.sh"
	)

	local path
	for path in ${extra_html[@]+"${extra_html[@]}"} \
		${changed_html[@]+"${changed_html[@]}"}; do
		[[ -z "${path}" ]] && continue
		[[ -f "${path}" ]] || continue
		html_paths+=("${path}")
	done

	local delim
	printf 'remote_count=%s\n' "${#remote_urls[@]}"
	if [[ ${#remote_urls[@]} -gt 0 ]]; then
		delim="$(qc_multiline_delimiter)"
		printf 'remote_urls<<%s\n' "${delim}"
		printf '%s\n' "${remote_urls[@]}"
		printf '%s\n' "${delim}"
	fi
	printf 'html_count=%s\n' "${#html_paths[@]}"
	if [[ ${#html_paths[@]} -gt 0 ]]; then
		delim="$(qc_multiline_delimiter)"
		printf 'html_paths<<%s\n' "${delim}"
		printf '%s\n' "${html_paths[@]}"
		printf '%s\n' "${delim}"
	fi
}

# Executed directly: collect targets for the current repository.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	qc_collect_audit_targets
fi
