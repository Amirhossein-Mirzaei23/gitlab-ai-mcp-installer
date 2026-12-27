# GitLab AI MCP Installer

[GitHub repository](https://github.com/Amirhossein-Mirzaei23/gitlab-ai-mcp-installer)

Installs one shared GitLab MCP stdio wrapper for the local `omp`, Pi, Claude Code, Hermes, and Codex harnesses.

The installer never asks for, stores, or prints a GitLab token. The generated wrapper reads `GITLAB_AI_TOKEN` when the MCP server starts and maps it to `GITLAB_PERSONAL_ACCESS_TOKEN` for `@zereight/mcp-gitlab`.

## Requirements

- Bash
- Node.js/npm (`npx`)
- Python 3.11 or newer
- A GitLab personal access token

Use the smallest GitLab token scope that matches the work. `read_api` is sufficient for read-only access; use `api` only when write operations are required.

Python 3.11 or newer is required because the installer validates Codex TOML with the standard-library `tomllib` module. No Python packages are installed.

## Install

Clone the repository and run the installer:

```sh
git clone https://github.com/Amirhossein-Mirzaei23/gitlab-ai-mcp-installer.git
cd gitlab-ai-mcp-installer
./install-gitlab-mcp.sh
```

The installer validates all existing target configurations before changing any file. Each changed file is written atomically, and existing files receive a `.bak.gitlab-mcp-*` backup first. Rerunning the installer is safe and idempotent.

### Preview or inspect an installation

Use dry-run mode to list the files and package that would be used without creating or changing anything:

```sh
./install-gitlab-mcp.sh --dry-run
```

Use status mode to distinguish missing, configured, and needs-update targets:

```sh
./install-gitlab-mcp.sh --status
```

Use `--help` to list all environment overrides. The shell startup paths can also be overridden with `BASHRC_CONFIG` and `ZSHRC_CONFIG` for isolated or non-standard installations.

### Run directly from GitHub

The direct-download form requires an immutable, reviewed commit or release tag. The repository does not publish a release artifact yet, so choose the `INSTALL_REF` value explicitly before downloading:

```sh
export INSTALL_REF='reviewed-commit-or-release-tag'
curl -fsSL "https://raw.githubusercontent.com/Amirhossein-Mirzaei23/gitlab-ai-mcp-installer/${INSTALL_REF}/install-gitlab-mcp.sh" | bash
```

For a reviewed download instead of piping a remote script directly to Bash:

```sh
export INSTALL_REF='reviewed-commit-or-release-tag'
curl -fsSLo /tmp/install-gitlab-mcp.sh \
  "https://raw.githubusercontent.com/Amirhossein-Mirzaei23/gitlab-ai-mcp-installer/${INSTALL_REF}/install-gitlab-mcp.sh"
less /tmp/install-gitlab-mcp.sh
bash /tmp/install-gitlab-mcp.sh
rm /tmp/install-gitlab-mcp.sh
```

Pinning `INSTALL_REF` to a reviewed commit or release tag makes the installer source reproducible. HTTPS protects transport; it does not by itself prove that a moving branch contains the intended script.

The installer:

- Installs `~/.local/bin/gitlab-mcp-wrapper.sh` with mode `700`.
- Configures the `gitlab` server in:
  - `~/.omp/agent/mcp.json`
  - `~/.pi/agent/mcp.json`
  - `~/.claude.json`
  - `~/.hermes/config.yaml`
  - `~/.codex/config.toml`
- Adds an unset declaration, `export GITLAB_AI_TOKEN`, to `~/.bashrc` and `~/.zshrc` when it is not already exported.
- Creates unique backups before changing existing files.
- Fails closed for malformed JSON/TOML and unsupported Hermes YAML structures.
- Prints token setup instructions without asking for or storing the token value.

## Token and API setup

After the script completes, set the token in the current shell or edit one of the shell startup files:

```sh
export GITLAB_AI_TOKEN='your-gitlab-personal-access-token'
```

Start a new shell or source the relevant startup file before launching an AI harness:

```sh
source ~/.bashrc  # bash
source ~/.zshrc   # zsh
```

The default GitLab API endpoint is the organization-specific instance:

```text
https://git.tabdl.cloud/api/v4
```

Override it at runtime without changing generated configuration:

```sh
export GITLAB_API_URL='https://gitlab.example.com/api/v4'
```

The wrapper uses the pinned package `@zereight/mcp-gitlab@3.5.3`. An explicit `GITLAB_MCP_PACKAGE` override is available for reviewed upgrades or testing; treat an unpinned override as a supply-chain risk.

## Verification

After setting `GITLAB_AI_TOKEN`, restart each harness so it inherits the variable. The MCP command is intentionally lazy: `npx` downloads the pinned package when the server first starts.

Check that the wrapper can see the token without printing it:

```sh
test -n "$GITLAB_AI_TOKEN" && echo 'GITLAB_AI_TOKEN is set'
```

This only checks that the environment variable is non-empty. The installer does not test GitLab connectivity or MCP authorization.

If installation fails, inspect the reported path and restore its `.bak.gitlab-mcp-*` backup only after stopping the affected harness. Malformed or unsupported existing configuration is intentionally left unchanged.

## Supported configuration formats

JSON targets are parsed and rewritten as JSON while preserving unrelated values. Hermes is edited only for the supported top-level `mcp_servers` mapping with space indentation. Codex is parsed as TOML and requires Python 3.11 or newer. Ambiguous or malformed existing files fail before installation starts; comments and formatting outside the edited target may be normalized for JSON.

## Troubleshooting

- **Missing command:** install Bash, Python 3.11+, and Node.js/npm so `python3` and `npx` are on `PATH`. The installer reports the first missing command without changing files.
- **Malformed or unsupported configuration:** use `--status` to identify an `unsupported` target. Fix or restore the file from its `.bak.gitlab-mcp-*` backup, then rerun the installer. The original file is not changed when validation fails.
- **Permission denied:** confirm that the target directory and file are writable by the current user. Existing file modes are preserved; newly created configs are mode `600` and the wrapper is mode `700`.
- **Missing token:** set `GITLAB_AI_TOKEN` in the shell that launches the AI harness, source the relevant startup file, and restart the harness. The wrapper exits with an explicit error before invoking `npx` when the variable is absent.
- **MCP connection failure:** installation only writes client configuration. Check the endpoint, token scope, client logs, and network access separately; no token or GitLab request is made by the installer.

The supported client configuration shapes are the current omp/Pi/Claude Code JSON `mcpServers` map, Hermes top-level `mcp_servers` YAML with space indentation, and Codex TOML `mcp_servers.gitlab` table. Client versions are not pinned by this repository; re-run the isolated test suite and inspect `--status` after upgrading a harness.

To upgrade the MCP package, choose a reviewed version, update the default `GITLAB_MCP_PACKAGE` value in `install-gitlab-mcp.sh` and the pinned version in this README, then run `bash tests/test_installer.sh`, ShellCheck, and an isolated installation before merging. Do not use an unbounded `latest` package in the default wrapper.

## Manual removal

There is no automatic uninstall because the installer cannot prove ownership of every existing client entry. Stop the affected AI harnesses, remove only the `gitlab` entry written by this installer from the five client configuration files, remove the generated wrapper at `~/.local/bin/gitlab-mcp-wrapper.sh`, and remove the `export GITLAB_AI_TOKEN` declaration that this installer appended to the shell startup files. Keep or delete `.bak.gitlab-mcp-*` backups according to your recovery policy. Do not remove unrelated MCP servers or user-managed token assignments.

## Development checks

The repository has a dependency-light regression harness that uses temporary homes and a fake `npx`; it does not need a GitLab token, network access, or a real AI client:

```sh
bash -n install-gitlab-mcp.sh tests/test_installer.sh
bash tests/test_installer.sh
```

If installed locally, run ShellCheck too:

```sh
shellcheck install-gitlab-mcp.sh tests/test_installer.sh
```

## Configuration overrides

- `GITLAB_MCP_WRAPPER_PATH`
- `GITLAB_MCP_PACKAGE`
- `GITLAB_API_URL`
- `OMP_MCP_CONFIG`
- `PI_MCP_CONFIG`
- `CLAUDE_MCP_CONFIG`
- `HERMES_CONFIG`
- `CODEX_CONFIG`
- `BASHRC_CONFIG`
- `ZSHRC_CONFIG`

Never commit a token, a shell-history entry containing a token, or generated backups containing user secrets to this repository.
