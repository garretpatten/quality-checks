#!/usr/bin/env bats
# Unit tests for .github/scripts/qc-classify-changed.sh.
# shellcheck disable=SC2030,SC2031

setup() {
	load ../helpers/setup
	common_setup
	# shellcheck source=../../.github/scripts/qc-classify-changed.sh
	source "${REPO_ROOT}/.github/scripts/qc-classify-changed.sh"
}

teardown() {
	common_teardown
}

classify_logged() {
	local log="$1"
	shift
	qc_classify_changed "$@" >"${log}"
}

assert_count() {
	local log="$1"
	local list="$2"
	local expected="$3"
	local actual
	actual="$(grep -E "^${list}_count=" "${log}" | cut -d= -f2)"
	assert_equal "${actual}" "${expected}"
}

# Print the <list>_files heredoc body from a classify log.
list_files() {
	local log="$1" list="$2"
	awk -v key="^${list}_files<<" '
		!inside && $0 ~ key { inside = 1; next }
		inside && /^QC_EOF_/ { inside = 0; next }
		inside { print }
	' "${log}"
}

assert_list_contains() {
	local log="$1" list="$2" file="$3"
	if ! list_files "${log}" "${list}" | grep -Fxq -- "${file}"; then
		fail "${list}_files does not contain '${file}':"$'\n'"$(list_files "${log}" "${list}")"
	fi
}

refute_list_contains() {
	local log="$1" list="$2" file="$3"
	if list_files "${log}" "${list}" | grep -Fxq -- "${file}"; then
		fail "${list}_files unexpectedly contains '${file}'"
	fi
}

@test "qc_classify_changed emits zero counts and no heredocs for no paths" {
	local log="${SANDBOX}/out.log"
	classify_logged "${log}"
	assert_equal "$(wc -l <"${log}")" 14
	assert_count "${log}" eslint 0
	assert_count "${log}" actionlint 0
	assert_count "${log}" editorconfig 0
	if grep -q '_files<<' "${log}"; then
		fail 'no paths should emit no heredoc blocks'
	fi
}

@test "qc_classify_changed routes JavaScript to eslint and prettier" {
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" src/app.ts src/lib.mjs
	assert_count "${log}" eslint 2
	assert_count "${log}" prettier 2
	assert_count "${log}" editorconfig 2
	assert_file_contains "${log}" 'src/app.ts'
	assert_file_contains "${log}" 'src/lib.mjs'
	assert_count "${log}" yaml 0
	assert_count "${log}" shell 0
	assert_count "${log}" ruff 0
	assert_count "${log}" toml 0
	assert_count "${log}" docker 0
	assert_count "${log}" go 0
	assert_count "${log}" actionlint 0
	assert_count "${log}" stylua 0
	assert_count "${log}" jq 0
	assert_count "${log}" prose 0
}

@test "qc_classify_changed routes each language to its tools" {
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" \
		README.md \
		notes.markdown \
		.github/workflows/ci.yaml \
		dep.yml \
		run.sh \
		main.py \
		app.toml \
		Dockerfile \
		api/Dockerfile.dev \
		graphql.dockerfile \
		cmd/main.go \
		init.lua \
		package.json \
		styles.scss \
		docs/guide.html \
		notes.txt \
		docs/manual.rst \
		LICENSE \
		vendor/lib/COPYING \
		NOTICE \
		slides.adoc
	assert_count "${log}" eslint 0
	assert_count "${log}" prettier 4 # md, markdown, json, scss
	assert_count "${log}" markdownlint 2
	assert_count "${log}" yaml 2
	assert_count "${log}" actionlint 1
	assert_count "${log}" shell 1
	assert_count "${log}" ruff 1
	assert_count "${log}" toml 1
	assert_count "${log}" docker 3
	assert_count "${log}" go 1
	assert_count "${log}" stylua 1
	assert_count "${log}" jq 1
	assert_count "${log}" prose 9 # md, markdown, html, txt, rst, LICENSE, COPYING, NOTICE, adoc
	assert_count "${log}" editorconfig 21
}

@test "qc_classify_changed detects extensionless scripts by shebang" {
	mkdir -p "${SANDBOX}/bin"
	printf '#!/usr/bin/env bash\nset -euo pipefail\n' \
		>"${SANDBOX}/bin/build"
	printf '#!/bin/sh\necho hi\n' >"${SANDBOX}/hook"
	printf 'plain text\n' >"${SANDBOX}/README"
	local log="${SANDBOX}/out.log"
	cd "${SANDBOX}"
	classify_logged "${log}" bin/build hook README
	assert_count "${log}" shell 2
	assert_file_contains "${log}" 'bin/build'
	assert_file_contains "${log}" 'hook'
}

@test "qc_classify_changed emits one heredoc per non-empty list" {
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" main.py README.md
	local heredocs
	heredocs="$(grep -c '_files<<' "${log}")"
	# ruff (main.py); markdownlint, prettier, prose, editorconfig (README.md)
	assert_equal "${heredocs}" 5
}

@test "qc_classify_changed routes prose alias extensions per file" {
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" page.htm notes.text spec.asciidoc
	assert_count "${log}" prose 3
	assert_list_contains "${log}" prose page.htm
	assert_list_contains "${log}" prose notes.text
	assert_list_contains "${log}" prose spec.asciidoc
	assert_count "${log}" markdownlint 0
	assert_count "${log}" prettier 0
}

@test "qc_classify_changed routes .cts .mts .cjs variants per file" {
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" driver.cts app.mts loader.cjs
	assert_count "${log}" eslint 3
	assert_count "${log}" prettier 3
	assert_list_contains "${log}" eslint driver.cts
	assert_list_contains "${log}" eslint app.mts
	assert_list_contains "${log}" eslint loader.cjs
	assert_list_contains "${log}" prettier driver.cts
	assert_list_contains "${log}" prettier app.mts
	assert_list_contains "${log}" prettier loader.cjs
}

@test "qc_classify_changed routes .github/workflows .yml to actionlint" {
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" \
		.github/workflows/ci.yml \
		.github/workflows/ci.yaml \
		dep.yml \
		dep.yaml
	assert_count "${log}" actionlint 2
	assert_list_contains "${log}" actionlint .github/workflows/ci.yml
	assert_list_contains "${log}" actionlint .github/workflows/ci.yaml
	refute_list_contains "${log}" actionlint dep.yml
	refute_list_contains "${log}" actionlint dep.yaml
	assert_count "${log}" yaml 4
}

@test "qc_classify_changed routes Dockerfile case variants per file" {
	local log="${SANDBOX}/out.log"
	local -a variants=(
		Dockerfile
		dockerfile
		api/Dockerfile
		api/dockerfile
		Dockerfile.dev
		dockerfile.dev
		api/Dockerfile.prod
		graphql.dockerfile
		build.Dockerfile
	)
	classify_logged "${log}" "${variants[@]}"
	assert_count "${log}" docker 9
	local variant
	for variant in "${variants[@]}"; do
		assert_list_contains "${log}" docker "${variant}"
	done
}

@test "qc_classify_changed matches any dotted Dockerfile suffix" {
	# [Dd]ockerfile.* catches every dotted suffix (Dockerfile.j2
	# included); the cost is that dotted near-misses also route to
	# Hadolint — pinning actual behavior.
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" Dockerfile.j2
	assert_count "${log}" docker 1
	assert_list_contains "${log}" docker Dockerfile.j2
}

@test "qc_classify_changed anchors Dockerfile matching on exact names" {
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" \
		Dockerfilex \
		dockerfilez \
		myDockerfile \
		DOCKERFILE \
		Dockerfile.md
	assert_count "${log}" docker 0
	# Undotted suffixes, embedded names, and all-caps do not match; a
	# real extension wins its earlier pattern first.
	assert_count "${log}" markdownlint 1
	assert_list_contains "${log}" markdownlint Dockerfile.md
}

@test "qc_classify_changed routes uppercase extensions to no tool" {
	# Pinned decision (issue #46): extension matching is case-sensitive;
	# .MD/.JS/.YAML route nowhere beyond editorconfig, so odd casing
	# cannot silently enable a linter. Rename the file instead.
	local log="${SANDBOX}/out.log"
	classify_logged "${log}" README.MD app.JS config.YAML
	assert_count "${log}" editorconfig 3
	assert_count "${log}" markdownlint 0
	assert_count "${log}" eslint 0
	assert_count "${log}" prettier 0
	assert_count "${log}" yaml 0
	assert_count "${log}" prose 0
	# editorconfig tracks every file; no other list may start.
	assert_equal "$(grep -c '_files<<' "${log}")" 1
	if ! grep -q '^editorconfig_files<<' "${log}"; then
		fail 'only the editorconfig list may be non-empty'
	fi
}
