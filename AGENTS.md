# Agent guide — quality-checks

Reusable GitHub Actions for **Linters** and **Accessibility Audits** on pull-request
diffs. Tools are **auto-detected** from the PR diff, **PR-scoped**, and third-party
actions are **pinned to commit SHAs**.

## Repository standards

[garretpatten/github-standards](https://github.com/garretpatten/github-standards) is the
**canonical source of truth** for how every `garretpatten` repository must be structured
and maintained: license, security policy, contributing, community files, README
branding, CODEOWNERS, branch protection, pull requests, signed commits, Dependabot,
dependency hygiene, secret hygiene, workflow permissions, action pinning, repository
metadata, CI and quality, and exceptions.

- **Before starting any task**, read the current standards from the source of truth
  rather than from memory or a cached copy — they change over time. The standards index
  is at <https://github.com/garretpatten/github-standards#standards-files>; fetch raw
  files from
  `https://raw.githubusercontent.com/garretpatten/github-standards/master/<standard>.md`
  (via web fetch, `curl`, or `gh api`) and read every standard relevant to the task.
- **While working**, apply the standards to every change: workflows, dependency files,
  community files, repository metadata, and commit practices must conform to the
  standards as they exist at the time of the change.
- **When you detect drift** — this repository lagging behind a standard that changed —
  bring the repository back in line as part of normal work and call it out in your
  summary. If an update would be large or ambiguous, propose it instead of applying it
  silently.
- **Before finishing**, confirm the work satisfies the
  [verification](https://github.com/garretpatten/github-standards/blob/master/verification.md)
  standard and that local checks pass.
- For a full compliance review, use the `github-audit` skill, which audits a repository
  against these standards and reports numbered findings.

## Repository layout

| Path                                          | Purpose                                                          |
| --------------------------------------------- | ---------------------------------------------------------------- |
| `.github/workflows/quality-checks.yaml`       | Reusable linter workflow (detect → tool jobs → summary)          |
| `.github/workflows/accessibility-checks.yaml` | Reusable axe + Lighthouse workflow                               |
| `.github/workflows/test-workflow.yaml`        | Self-test on PRs, pushes, and a weekly schedule                  |
| `.github/scripts/qc-classify-changed.sh`      | Classify changed paths into per-tool lists (detect job)          |
| `.github/scripts/qc-collect-audit-targets.sh` | Collect axe/Lighthouse targets (a11y detect job)                 |
| `.github/scripts/qc-resolve-base.sh`          | Shared diff-base resolution (auto-detect + warning fallbacks)    |
| `.github/scripts/qc-*.sh`                     | Shared helpers (path filter, typo args, axe setup, output write) |
| `scripts/lint-changed.sh`                     | Run local linters matching changed files                         |
| `scripts/install-bats.sh`                     | Install bats-core and helper libraries                           |
| `tests/`                                      | bats unit tests for the helper scripts                           |
| `docs/assets/`                                | Branding (logo SVG)                                              |
| `docs/fixtures/a11y-sample.html`              | axe self-test fixture                                            |
| `docs/fixtures/lint-samples/`                 | Clean per-language fixtures that force each linter's real path   |

## Workflow conventions

1. **Pin actions** to full commit SHAs; let Dependabot open bump PRs.
2. **Reusable workflow inputs** must stay documented in **README.md**; breaking
   renames need a migration note.
3. **Shell in workflows**: quote variables, use `env:` for `${{ inputs.* }}`,
   `needs.*.outputs.*`, and `steps.*.outputs.*` in `run:` steps (never
   interpolate untrusted or output values directly into shell).
4. **Detection pattern**: the `detect` job (via `.github/scripts/qc-classify-changed.sh`
   for linters, `.github/scripts/qc-collect-audit-targets.sh` for a11y) is the single
   place that resolves the diff base, applies the vendor filter, and classifies paths.
   Tool jobs gate on `needs.detect.outputs.<list>_count`
   and receive file lists through `env:` — do not add per-job diff logic, and never
   swallow a failed `git diff` (the run must fail, not report a false pass). The
   detect → outputs → job gates → `summary.needs` chain is pinned by
   `tests/workflows/detect-output-consistency.bats`.
5. **Pinned tool versions** live in one `QC_*_VERSION` env block at the top of
   each workflow; bump them deliberately via PRs (Dependabot does not manage
   `run:`-step installs).
6. **Reusable workflow helpers**: jobs that need `.github/scripts/qc-*.sh` must
   check out this repository at `${{ job.workflow_sha }}` into `.qc-tooling`
   (`persist-credentials: false`) and source helpers from `QC_SCRIPTS`. Never
   source `.github/scripts/` from the caller workspace — that path only exists
   when quality-checks is the caller.
7. **Line length**: `.yamllint` max 80 columns; `# yamllint disable-line` only for
   long action SHAs and required-check `if:` expressions.

Do not commit unless the user asks.

## Linter ownership (avoid conflicts)

These three tools are canonical; others must not fight them:

| Tool             | Owns                                   | Does not run on                                            |
| ---------------- | -------------------------------------- | ---------------------------------------------------------- |
| **Prettier**     | Markdown, JSON, HTML, JS/TS, CSS       | `*.yaml` / `*.yml` (see `.prettierignore`)                 |
| **markdownlint** | Markdown structure and semantics       | Line length, raw HTML badges (`MD013`/`MD033`/`MD041` off) |
| **yamllint**     | All YAML under `.github/`, config YAML | —                                                          |

Run **Prettier before markdownlint** on Markdown. Never run Prettier on YAML in this
repo. **typos** runs on Markdown/plain-text/docs only (not YAML, code, or JSON) and
loads the repo’s `typos.toml` when present (see `.github/scripts/qc-typos-args.sh`).
Optional tools (**editorconfig**, **shfmt**) must not rewrite Markdown or YAML.

## Verify before you finish (required)

**You must run Prettier and markdownlint on every task in this repository**, even when
you only changed workflows or scripts. Tables and README badges drift easily; CI always
checks all Markdown.

### 1. Format and lint Markdown (always)

From the repository root:

```bash
npm install
npm run fix:docs
```

`fix:docs` runs `prettier --write` on all `**/*.md`, then `markdownlint-cli2`. To check
without writing:

```bash
npm run lint:docs
```

### 2. Other linters for files you touched

```bash
./scripts/lint-changed.sh
```

Or the full Linters pass:

```bash
npm run lint
```

`lint-changed.sh` ends with the same Prettier + markdownlint gate on all Markdown.

Override the git base for changed-file detection:

```bash
LINT_BASE=origin/main ./scripts/lint-changed.sh
```

### If you edited … also run …

| Paths you changed                                                                  | Additional checks                                                        |
| ---------------------------------------------------------------------------------- | ------------------------------------------------------------------------ |
| `.github/workflows/*.yaml`, `test-workflow.yaml`                                   | `npm run lint:yaml`                                                      |
| `.github/ISSUE_TEMPLATE/**`, `dependabot.yaml`, `.yamllint`, `.markdownlint*.yaml` | `npm run lint:yaml`                                                      |
| `.github/scripts/*.sh`, `scripts/*.sh`                                             | `npm run lint:shell` (`shfmt` + `shellcheck -x` on all scripts)          |
| `tests/**`                                                                         | `npm run lint:shell` and `npm run test:shell` (`bats --recursive tests`) |
| `*.html`                                                                           | axe via `lint-changed.sh` (optional locally) or CI Accessibility Audits  |
| Workflow inputs / README tables                                                    | Keep **README.md** and workflow `inputs` in sync                         |

### Workflow mapping (CI vs local)

| Workflow                 | CI workflow                                   | Local equivalent                                                                                                      |
| ------------------------ | --------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| **Linters**              | `test-workflow` → `quality-checks.yaml`       | `npm run lint` (includes `lint:docs`)                                                                                 |
| **Unit tests**           | `test-workflow` → `unit-tests` job            | `npm run test:shell` (`bats --recursive tests`)                                                                       |
| **Accessibility Audits** | `test-workflow` → `accessibility-checks.yaml` | axe on changed `.html` via `lint-changed.sh`; Lighthouse needs deployed `urls` (CI only unless you pass URLs locally) |

### Tool install (if a script reports “skipped”)

| Tool                            | Install                                                                                                     |
| ------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| **yamllint**                    | `pip install yamllint`                                                                                      |
| **shfmt**                       | `brew install shfmt`                                                                                        |
| **shellcheck**                  | `brew install shellcheck`                                                                                   |
| **typos**                       | `brew install typos-cli`                                                                                    |
| **editorconfig-checker** (`ec`) | [releases](https://github.com/editorconfig-checker/editorconfig-checker/releases) (`ec-linux-amd64` binary) |
| **axe-core CLI**                | `source .github/scripts/qc-axe-setup.sh` (syncs Chrome + ChromeDriver)                                      |
| **bats-core**                   | `./scripts/install-bats.sh` (release tarballs into `.tools/`)                                               |

### Checklist before handoff

- [ ] **`npm run fix:docs`** exits 0 (or `npm run lint:docs` if you did not need to write)
- [ ] **`npm run lint:shell`** exits 0 when you changed `.github/scripts/*.sh`, `scripts/*.sh`, or
      `tests/**` (use `shellcheck -x` so sourced helpers and bats files are analyzed)
- [ ] **`npm run test:shell`** exits 0 when you changed helper scripts or tests
- [ ] **`npm run lint`** or **`./scripts/lint-changed.sh`** exits 0 when you changed workflows, shell, or config
- [ ] If workflows or inputs changed, README tables updated
- [ ] New third-party actions use full commit SHAs
- [ ] No secrets or personal data in logs or fixtures

## Making changes

| Task                              | Edit                                                                                 |
| --------------------------------- | ------------------------------------------------------------------------------------ |
| Linter job / detection mapping    | `.github/scripts/qc-classify-changed.sh`, `quality-checks.yaml`, README              |
| Accessibility job / input         | `.github/workflows/accessibility-checks.yaml`, `qc-collect-audit-targets.sh`, README |
| Self-test                         | `.github/workflows/test-workflow.yaml`                                               |
| Shell unit tests                  | `tests/`, `scripts/install-bats.sh`, `test-workflow.yaml`                            |
| Workflow structure contracts      | `tests/workflows/` (helper paths, detect-output consistency, enforcer)               |
| Tool version pins                 | `QC_*_VERSION` env blocks in the workflow files                                      |
| Agent / contributor lint guidance | `AGENTS.md`, `CONTRIBUTING.md`, `scripts/lint-changed.sh`                            |
| Community files                   | `SECURITY.md`, `CODE_OF_CONDUCT.md`, issue templates                                 |

## License

MIT — see [LICENSE](./LICENSE).
