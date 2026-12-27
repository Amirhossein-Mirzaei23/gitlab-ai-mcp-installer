#!/usr/bin/env bash
set -euo pipefail

# Shared launcher used by every supported client. The token is intentionally
# read from the caller's environment and is never written by this installer.
WRAPPER_PATH="${GITLAB_MCP_WRAPPER_PATH:-$HOME/.local/bin/gitlab-mcp-wrapper.sh}"
GITLAB_API_URL_DEFAULT="${GITLAB_API_URL:-https://git.tabdl.cloud/api/v4}"

require_command() {
  command -v "$1" >/dev/null 2>&1 || {
    printf 'Missing required command: %s\n' "$1" >&2
    exit 1
  }
}

write_wrapper() {
  local parent
  parent="$(dirname "$WRAPPER_PATH")"
  mkdir -p "$parent"

  local temp
  temp="$(mktemp "${WRAPPER_PATH}.XXXXXX")"
  cat >"$temp" <<EOF
#!/usr/bin/env bash
set -euo pipefail

: "\${GITLAB_AI_TOKEN:?Set GITLAB_AI_TOKEN before starting an AI client}"
export GITLAB_PERSONAL_ACCESS_TOKEN="\$GITLAB_AI_TOKEN"
export GITLAB_API_URL="\${GITLAB_API_URL:-$GITLAB_API_URL_DEFAULT}"
exec npx -y @zereight/mcp-gitlab
EOF
  chmod 700 "$temp"
  mv "$temp" "$WRAPPER_PATH"
  printf 'Installed shared wrapper: %s\n' "$WRAPPER_PATH"
}

upsert_json_server() {
  local path="$1"
  mkdir -p "$(dirname "$path")"
  python3 - "$path" "$WRAPPER_PATH" <<'PY'
import json
import os
import shutil
import sys
from datetime import datetime

path, wrapper = sys.argv[1:]
if os.path.exists(path):
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
else:
    data = {}

if not isinstance(data, dict):
    raise SystemExit(f"Expected a JSON object at {path}")

servers = data.setdefault("mcpServers", {})
if not isinstance(servers, dict):
    raise SystemExit(f"Expected mcpServers to be an object at {path}")

server = {
    "type": "stdio",
    "command": os.path.abspath(wrapper),
}
changed = servers.get("gitlab") != server
if changed:
    if os.path.exists(path):
        stamp = datetime.now().strftime("%Y%m%d%H%M%S")
        shutil.copy2(path, f"{path}.bak.gitlab-mcp-{stamp}")
    servers["gitlab"] = server
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o600
    temp = f"{path}.tmp-{os.getpid()}"
    with open(temp, "w", encoding="utf-8") as handle:
        json.dump(data, handle, indent=2)
        handle.write("\n")
    os.chmod(temp, mode)
    os.replace(temp, path)
print(f"Configured {path}" if changed else f"Already configured {path}")
PY
}

upsert_hermes_server() {
  local path="$1"
  mkdir -p "$(dirname "$path")"
  python3 - "$path" "$WRAPPER_PATH" <<'PY'
import os
import re
import shutil
import sys
from datetime import datetime

path, wrapper = sys.argv[1:]
text = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
lines = text.splitlines(keepends=True)
block = "mcp_servers:\n  gitlab:\n    command: %s\n    connect_timeout: 60.0\n    enabled: true\n" % os.path.abspath(wrapper)

start = None
for index, line in enumerate(lines):
    if line.rstrip("\r\n") == "mcp_servers:":
        start = index
        break

if start is None:
    new_text = text.rstrip("\n") + ("\n\n" if text else "") + block
else:
    end = len(lines)
    for index in range(start + 1, len(lines)):
        line = lines[index]
        if line.strip() and not line.startswith((" ", "\t")):
            end = index
            break

    gitlab = None
    for index in range(start + 1, end):
        if lines[index].rstrip("\r\n") == "  gitlab:":
            gitlab = index
            break

    replacement = [
        "  gitlab:\n",
        f"    command: {os.path.abspath(wrapper)}\n",
        "    connect_timeout: 60.0\n",
        "    enabled: true\n",
    ]
    if gitlab is None:
        lines[end:end] = replacement
    else:
        child_end = gitlab + 1
        while child_end < end:
            line = lines[child_end]
            if line.strip() and re.match(r"^  \S", line):
                break
            child_end += 1
        lines[gitlab:child_end] = replacement
    new_text = "".join(lines)

if new_text != text:
    if os.path.exists(path):
        stamp = datetime.now().strftime("%Y%m%d%H%M%S")
        shutil.copy2(path, f"{path}.bak.gitlab-mcp-{stamp}")
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o600
    temp = f"{path}.tmp-{os.getpid()}"
    with open(temp, "w", encoding="utf-8") as handle:
        handle.write(new_text)
    os.chmod(temp, mode)
    os.replace(temp, path)
    print(f"Configured {path}")
else:
    print(f"Already configured {path}")
PY
}

upsert_codex_server() {
  local path="$1"
  mkdir -p "$(dirname "$path")"
  python3 - "$path" "$WRAPPER_PATH" <<'PY'
import os
import re
import shutil
import sys
from datetime import datetime

path, wrapper = sys.argv[1:]
text = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
replacement = (
    "[mcp_servers.gitlab]\n"
    f'command = "{os.path.abspath(wrapper)}"\n'
)
pattern = re.compile(r"(?ms)^\[mcp_servers\.gitlab\]\n.*?(?=^\[|\Z)")
if pattern.search(text):
    new_text = pattern.sub(replacement, text, count=1)
else:
    new_text = text.rstrip("\n") + ("\n\n" if text else "") + replacement

if new_text != text:
    if os.path.exists(path):
        stamp = datetime.now().strftime("%Y%m%d%H%M%S")
        shutil.copy2(path, f"{path}.bak.gitlab-mcp-{stamp}")
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o600
    temp = f"{path}.tmp-{os.getpid()}"
    with open(temp, "w", encoding="utf-8") as handle:
        handle.write(new_text)
    os.chmod(temp, mode)
    os.replace(temp, path)
    print(f"Configured {path}")
else:
    print(f"Already configured {path}")
PY
}

ensure_token_export() {
  local path="$1"
  touch "$path"
  if ! grep -Eq '^[[:space:]]*(export[[:space:]]+)?GITLAB_AI_TOKEN([[:space:]]|=|$)' "$path"; then
    cat >>"$path" <<'EOF'

# GitLab MCP token: set GITLAB_AI_TOKEN in your environment; this installer does not set its value.
export GITLAB_AI_TOKEN
EOF
    printf 'Added GITLAB_AI_TOKEN declaration to %s\n' "$path"
  else
    printf 'GITLAB_AI_TOKEN declaration already exists in %s\n' "$path"
  fi
}

require_command python3
require_command npx

write_wrapper
upsert_json_server "${OMP_MCP_CONFIG:-$HOME/.omp/agent/mcp.json}"
upsert_json_server "${PI_MCP_CONFIG:-$HOME/.pi/agent/mcp.json}"
upsert_json_server "${CLAUDE_MCP_CONFIG:-$HOME/.claude.json}"
upsert_hermes_server "${HERMES_CONFIG:-$HOME/.hermes/config.yaml}"
upsert_codex_server "${CODEX_CONFIG:-$HOME/.codex/config.toml}"
ensure_token_export "$HOME/.bashrc"
ensure_token_export "$HOME/.zshrc"

cat <<'EOF'

GitLab MCP installation is configured for omp, Pi, Claude Code, Hermes, and Codex.

No token value was set. Before starting an AI client, set:
  export GITLAB_AI_TOKEN='your-gitlab-personal-access-token'

The shared wrapper defaults to the configured self-hosted GitLab API. Override it
for another instance with GITLAB_API_URL before starting the client.
EOF
