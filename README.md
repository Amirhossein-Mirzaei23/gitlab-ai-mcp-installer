# GitLab AI MCP Installer

[GitHub repository](https://github.com/Amirhossein-Mirzaei23/gitlab-ai-mcp-installer)

Installs the same GitLab MCP server across the local `omp`, Pi, Claude Code, Hermes, and Codex harnesses.

The installer uses `@zereight/mcp-gitlab` through one shared stdio wrapper. The wrapper reads the GitLab personal access token from `GITLAB_AI_TOKEN` at process startup and maps it to the variable expected by the MCP server. The token value is never written by this repository or by the installer.

## Requirements

- Bash
- Node.js/npm (`npx`)
- Python 3
- A GitLab personal access token

Use the smallest GitLab token scope that matches the work. `read_api` is sufficient for read-only access; use `api` only when write operations are required.

## Install

Clone the repository and run the installer:

```sh
git clone https://github.com/Amirhossein-Mirzaei23/gitlab-ai-mcp-installer.git
cd gitlab-ai-mcp-installer
./install-gitlab-mcp.sh
```

### Run directly from GitHub

You can run the installer without cloning the repository. This still requires Bash, Python 3, and Node.js/npm (`npx`):

```sh
curl -fsSL https://raw.githubusercontent.com/Amirhossein-Mirzaei23/gitlab-ai-mcp-installer/main/install-gitlab-mcp.sh | bash
```

For a reviewed download instead of piping a remote script directly to Bash:

```sh
curl -fsSLo /tmp/install-gitlab-mcp.sh \
  https://raw.githubusercontent.com/Amirhossein-Mirzaei23/gitlab-ai-mcp-installer/main/install-gitlab-mcp.sh
less /tmp/install-gitlab-mcp.sh
bash /tmp/install-gitlab-mcp.sh
rm /tmp/install-gitlab-mcp.sh
```

The script:

- Installs `~/.local/bin/gitlab-mcp-wrapper.sh` with mode `700`.
- Configures the `gitlab` server in:
  - `~/.omp/agent/mcp.json`
  - `~/.pi/agent/mcp.json`
  - `~/.claude.json`
  - `~/.hermes/config.yaml`
  - `~/.codex/config.toml`
- Adds an unset declaration, `export GITLAB_AI_TOKEN`, to `~/.bashrc` and `~/.zshrc` when it is not already present.
- Creates timestamped backups before changing existing configuration files.
- Prints the token setup instruction at the end without asking for or storing the token.

After the script completes, set the token in the current shell or edit one of the shell startup files:

```sh
export GITLAB_AI_TOKEN='your-gitlab-personal-access-token'
```

Start a new shell or source the relevant startup file before launching an AI harness:

```sh
source ~/.bashrc  # bash
source ~/.zshrc   # zsh
```

The default GitLab API endpoint is:

```text
https://git.tabdl.cloud/api/v4
```

Override it without changing the generated configuration:

```sh
export GITLAB_API_URL='https://gitlab.example.com/api/v4'
```

## Verification

After setting `GITLAB_AI_TOKEN`, restart each harness so it inherits the variable. The MCP command is intentionally lazy: `npx` downloads `@zereight/mcp-gitlab` when the server first starts.

Check that the wrapper can see the token without printing it:

```sh
test -n "$GITLAB_AI_TOKEN" && echo 'GITLAB_AI_TOKEN is set'
```

Do not commit a token, shell-history entry containing a token, or generated backup containing a token to this repository.

## Configuration overrides

The installer supports these environment variables when you need non-default paths:

- `GITLAB_MCP_WRAPPER_PATH`
- `GITLAB_API_URL`
- `OMP_MCP_CONFIG`
- `PI_MCP_CONFIG`
- `CLAUDE_MCP_CONFIG`
- `HERMES_CONFIG`
- `CODEX_CONFIG`
