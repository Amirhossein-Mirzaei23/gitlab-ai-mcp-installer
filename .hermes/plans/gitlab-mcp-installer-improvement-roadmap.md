# GitLab MCP Installer Improvement Roadmap

## Goal

Make the installer safe to rerun, testable without touching a real home directory, explicit about compatibility, and easier to operate across the five supported AI clients. Preserve the current core contract: one shared stdio wrapper, no token value written by the installer, and configuration through environment-variable path overrides.

This is a planning document only. It does not change the installer or generated user configuration.

## Current Repository Context

Observed repository state:

- The repository contains two tracked files: `install-gitlab-mcp.sh` and `README.md`.
- `install-gitlab-mcp.sh` writes a wrapper, updates three JSON files, edits Hermes YAML and Codex TOML, and appends token declarations to both shell startup files.
- `python3`, `npx`, and Bash are required. The installer invokes the latest unpinned `@zereight/mcp-gitlab` package at runtime.
- Existing configuration files are backed up before changes, but backup names use second-resolution timestamps.
- JSON updates use the standard-library parser; Hermes and Codex updates use targeted text/regular-expression rewriting.
- The installer has no repository tests, CI workflow, license file, or ignore file.
- `bash -n install-gitlab-mcp.sh` passes. `shellcheck` was not installed locally, so shell linting remains unverified.
- An isolated-home smoke run completed successfully for fresh installation and produced the five client configurations plus the two shell startup declarations.

Relevant implementation areas:

- `install-gitlab-mcp.sh:6-31`: wrapper path, API URL capture, token forwarding, and lazy `npx` launch.
- `install-gitlab-mcp.sh:34-80`: JSON read/merge/write and backup handling.
- `install-gitlab-mcp.sh:83-151`: Hermes text-based update and backup handling.
- `install-gitlab-mcp.sh:154-189`: Codex text-based update and backup handling.
- `install-gitlab-mcp.sh:191-216`: shell startup edits and top-level orchestration.
- `README.md:10-104`: requirements, install flows, security guidance, verification, and override variables.

## Non-Goals

- Do not change the MCP server's feature set or implement a second GitLab client.
- Do not store, prompt for, log, or validate the token value against GitLab.
- Do not add a package manager solely to test a Bash installer.
- Do not silently change the organization's current default GitLab endpoint. Treat that as a product decision gate.
- Do not make generated client configuration depend on a different wrapper per harness.

## Decision Gates

1. **Default endpoint:** confirm whether `https://git.tabdl.cloud/api/v4` is intentionally organization-specific. If portability is the goal, choose between GitLab's public default, an explicit required `GITLAB_API_URL`, or retaining the current default with a prominent warning. No implementation phase should change this implicitly.
2. **Dependency pin:** select a tested `@zereight/mcp-gitlab` version and decide whether upgrades are manual, release-driven, or controlled by a documented override. The default must not resolve an arbitrary latest package.
3. **Config parser policy:** retain the current zero-install dependency model. For JSON, keep full parsing. For Hermes YAML and Codex TOML, either adopt a narrowly scoped, fail-closed editor with post-write validation or document a supported subset and refuse ambiguous files. Never overwrite an unrecognized structure.
4. **Uninstall scope:** decide whether uninstall removes only entries created by this tool or also the wrapper and shell declarations. If ownership cannot be proven safely, ship status/dry-run first and defer destructive removal.

## Execution Order

```mermaid
flowchart LR
  A[Baseline and decisions] --> B[Safe mutation core]
  B --> C[Automated regression tests]
  C --> D[CI and release hygiene]
  D --> E[Operator UX and documentation]
```

Each phase must pass its exit gate before the next phase starts. The test fixtures and isolated-home harness are the canonical proof for all configuration mutation behavior.

## Phase 0 - Baseline and Contract Decisions

**Entry:** current two-file repository state is unchanged and the four decision gates above have owners.

**Outcome:** a written compatibility contract and a selected dependency version exist before implementation starts.

### Task 0.1 - Define the installer contract

- Document the five supported targets, required commands, all environment overrides, default file paths, file ownership assumptions, backup behavior, idempotency expectations, and token non-disclosure invariant.
- Record the chosen endpoint policy and dependency pin in the roadmap or a repository-facing design note before coding.
- Define failure behavior: a malformed or unsupported existing config must fail before that file is modified; a failed target update must return non-zero and identify the target path.

**Exit criteria:** an implementer can determine whether a proposed behavior is a compatibility change without guessing; endpoint and package decisions are resolved.

## Phase 1 - Safe, Idempotent Configuration Mutation

**Entry:** Phase 0 contract is approved.

**Outcome:** reruns are deterministic, partial writes leave no misleading state, and unsupported configuration is never silently corrupted.

### Task 1.1 - Harden file writes and backups

Target: `install-gitlab-mcp.sh`.

1. Add a focused test fixture that forces an existing config update twice within one second and asserts that both prior versions remain available under distinct backup names.
2. Run the focused fixture and observe the current backup collision risk from second-resolution names.
3. Implement a shared temporary-file/backup helper with unique names, cleanup on failure, atomic replacement in the destination directory, and preserved destination mode where appropriate.
4. Set a restrictive process umask for newly created wrapper/config/backup files without weakening an existing file's mode unexpectedly.
5. Run the focused fixture plus `bash -n`; expected result is unique backups, no temporary leftovers, and unchanged content on a failed write.

**Acceptance:** no backup is overwritten by a later run; an interrupted write cannot leave a partially written destination; token values are never included in installer output.

### Task 1.2 - Make shell token declarations correct

Target: `install-gitlab-mcp.sh:191-203` and the corresponding README section.

1. Add fixtures for an absent declaration, an unexported `GITLAB_AI_TOKEN=value`, an existing `export GITLAB_AI_TOKEN`, and an unrelated similarly named variable.
2. Run the focused tests and capture that the current regular expression can treat an unexported assignment as sufficient.
3. Change the update logic to ensure exactly one exported declaration without replacing a user's token value or printing it.
4. Test that an existing assignment is preserved and exported safely, while a token value is never copied into generated files.

**Acceptance:** clients launched from supported shell startup files inherit the variable when the user has set it; an installer run never creates a token assignment or echoes a token.

### Task 1.3 - Fail closed for existing configuration

Target: `install-gitlab-mcp.sh:34-189`.

1. Create fixtures containing unrelated settings, existing `gitlab` entries, malformed JSON, ambiguous Hermes nesting, and Codex sections adjacent to the target section.
2. Add tests that assert malformed or ambiguous inputs fail before the target file changes and that unrelated settings/comments are preserved wherever the selected format policy promises preservation.
3. Implement the selected parser policy from Decision Gate 3. Keep the standard-library-only requirement unless the contract explicitly changes. Validate JSON and TOML after writes; for YAML, use the chosen supported-subset/validation strategy rather than claiming general YAML support.
4. Ensure an existing target entry is replaced only in its own section and that a missing target is added at the documented location.
5. Run the format-specific tests and verify deterministic output across two identical runs.

**Acceptance:** no silent corruption of unsupported files; all supported fixture formats update idempotently; malformed input produces a non-zero exit and leaves the original intact.

### Task 1.4 - Pin and verify the runtime dependency

Target: wrapper generation in `install-gitlab-mcp.sh:6-31`, README requirements/verification.

1. Add a wrapper-output test that asserts the generated command contains the selected package version and does not resolve an unbounded latest package.
2. Select a tested `@zereight/mcp-gitlab` version and document the upgrade procedure.
3. Generate the wrapper with the pinned package reference, while optionally supporting an explicitly documented package override for controlled testing or upgrades.
4. Add a smoke test with a fake `npx` executable to assert the token and API URL are passed only through the child process environment and not as command-line arguments.

**Acceptance:** normal installation is reproducible with the documented package version; an explicit upgrade is reviewable; the wrapper still fails clearly when `GITLAB_AI_TOKEN` is absent.

**Phase 1 gate:** all focused mutation tests pass; `bash -n` passes; no generated or repository file contains a token value; the isolated-home smoke test remains green.

## Phase 2 - Automated Regression Coverage

**Entry:** Phase 1 mutation behavior is stable.

**Outcome:** future edits can prove fresh install, rerun, failure safety, permissions, and token handling without modifying the developer's home directory.

### Task 2.1 - Add a dependency-light test harness

Add `tests/test_installer.sh` and `tests/fixtures/` using Bash plus temporary directories. Do not require Bats or npm for the core tests.

Cover at minimum:

- fresh installation with all five targets;
- idempotent second installation;
- existing unrelated JSON/YAML/TOML content;
- replacement of an existing `gitlab` entry;
- malformed/ambiguous config failure with byte-for-byte preservation;
- unique backups and atomic output;
- wrapper mode `700` and appropriate config modes;
- shell declaration behavior;
- missing `python3`/`npx` diagnostics;
- wrapper token/API environment forwarding with a fake `npx`;
- no token value in stdout, stderr, generated config, or backup names.

Use a trap to remove all temporary directories and return non-zero on the first failed assertion with a useful fixture name.

**Acceptance:** the test script passes from a clean checkout and never writes outside its temporary home/bin directories.

### Task 2.2 - Add test documentation and local commands

Update `README.md` with the supported test command, isolated-home smoke command if useful to operators, expected limitations, and the difference between installer configuration success and MCP server connectivity. Keep troubleshooting focused on observable failures rather than asking users to expose tokens.

**Phase 2 gate:** tests pass twice consecutively from a clean checkout; test output contains no secret values; no test depends on the real user's `$HOME`, network, or installed MCP package.

## Phase 3 - CI, Security, and Release Hygiene

**Entry:** Phase 2 test harness is deterministic.

**Outcome:** every change receives shell syntax, lint, and regression checks, and installation instructions are safer to consume.

### Task 3.1 - Add GitHub Actions checks

Add `.github/workflows/ci.yml` with a pinned or policy-controlled Ubuntu runner. Run:

```sh
bash -n install-gitlab-mcp.sh tests/test_installer.sh
shellcheck install-gitlab-mcp.sh tests/test_installer.sh
bash tests/test_installer.sh
```

Keep network-free tests as the required check. If a live MCP smoke test is added later, isolate it as an optional/manual job and never require a GitLab token in CI.

**Acceptance:** the workflow runs on pull requests and pushes to the default branch; failures identify the command and do not expose secrets.

### Task 3.2 - Add repository security and contribution basics

- Add a `.gitignore` for generated backups, temporary files, local test output, and environment files without hiding source fixtures.
- Add a `LICENSE` after confirming the intended license with the repository owner.
- Add a concise `CONTRIBUTING.md` describing test/lint commands, compatibility expectations, and the no-token-in-issues/logs rule.
- Consider a dependency update mechanism only after the package pin and release policy are settled.

**Acceptance:** repository policy files match the actual project behavior and do not claim unsupported platforms or automated release guarantees.

### Task 3.3 - Make remote installation reviewable

Update the README's direct-download guidance to prefer a tagged release or commit-pinned URL over `main`, and provide a checksum/signature verification path if release artifacts are published. Retain the reviewed-download alternative. Do not imply that `curl | bash` provides integrity beyond the transport and URL being used.

**Phase 3 gate:** CI is green on a clean checkout; the default install path references the pinned package and the documented source revision policy; security claims are accurate.

## Phase 4 - Operator UX and Documentation

**Entry:** safe mutation, tests, and CI are complete.

**Outcome:** users can inspect changes, recover from failures, and understand client-specific behavior without reading the script.

### Task 4.1 - Add dry-run and status capabilities

Prefer a small flag-based interface while preserving existing environment overrides:

- `--dry-run`: show target paths and intended actions without writing files or creating backups;
- `--status`: report whether each target is already configured, missing, or unsupported;
- `--help`: show requirements, overrides, and security behavior.

Use the same mutation plan for dry-run and apply mode so output cannot drift from actual behavior. Add tests proving dry-run leaves the temporary home byte-for-byte unchanged.

### Task 4.2 - Decide and implement safe removal only if ownership is provable

If the contract can identify entries created by this installer, add an opt-in removal mode that backs up before removal and never deletes unrelated user configuration. Otherwise, document manual removal paths and do not add a destructive command.

### Task 4.3 - Finish README operational guidance

Update `README.md` with:

- supported client/version assumptions and known config-format limitations;
- dry-run/status/help examples if implemented;
- backup naming and recovery instructions;
- safe rerun behavior;
- troubleshooting for missing commands, malformed config, permissions, and absent token;
- the selected endpoint policy and package pin/upgrade process;
- explicit statement that the installer does not test GitLab connectivity.

**Phase 4 gate:** a new user can preview, install, verify, and recover using only the README; documentation examples match the tested command output.

## Shared Verification Matrix

| Area | Verification | Expected result |
|---|---|---|
| Shell syntax | `bash -n install-gitlab-mcp.sh tests/test_installer.sh` | Exit code 0 |
| Shell lint | `shellcheck install-gitlab-mcp.sh tests/test_installer.sh` | No errors; intentional warnings documented only if unavoidable |
| Installer behavior | `bash tests/test_installer.sh` | All isolated-home cases pass |
| Idempotency | Run the harness twice against the same temp home | Second run has no semantic changes and does not overwrite backups |
| Failure safety | Malformed/ambiguous fixtures | Non-zero exit; original file unchanged; no partial temp output |
| Secret handling | Search captured output and generated files for a sentinel token | Sentinel absent except in the fake process environment used by the assertion |
| Documentation | Execute every documented local command that does not require credentials | Commands and paths match repository behavior |
| CI | Pull request workflow on a clean checkout | Required jobs pass without network credentials |

## Risks and Mitigations

- **Config-format drift:** client formats can change independently. Keep fixtures representative, fail closed on unknown structures, and document supported versions.
- **Supply-chain changes:** unpinned `npx` currently resolves mutable latest content. Pin a reviewed version, make upgrades explicit, and use release/checksum guidance for remote installer downloads.
- **Credential leakage:** shell startup files and backups may contain user-owned secrets even though this installer does not write the GitLab token. Use restrictive new-file permissions, never print file contents, and test output for sentinels.
- **Partial installation:** multiple target writes can fail after earlier targets succeed. Report completed/failed targets clearly, keep each write atomic, and consider a preflight phase that validates all targets before changing any file.
- **Endpoint portability:** the current default is organization-specific. Resolve the decision gate before presenting the installer as generally reusable.
- **Destructive cleanup:** automatic uninstall can remove user-managed configuration. Require ownership markers or keep removal manual.

## Completion Definition

The improvement program is complete when:

- safe rerun and fail-closed behavior are covered by isolated, deterministic tests;
- the runtime package version is pinned and upgradeable through a documented review path;
- CI runs syntax, lint, and regression checks without credentials;
- dry-run/status/help behavior is either implemented and tested or explicitly rejected with rationale;
- README instructions, endpoint behavior, supported formats, and recovery steps match the implementation;
- repository policy files are present where approved; and
- no implementation or documentation change claims that was not verified by the shared matrix.
