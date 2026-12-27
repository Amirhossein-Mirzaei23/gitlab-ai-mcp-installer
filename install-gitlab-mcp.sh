#!/usr/bin/env bash
set -euo pipefail

umask 077

readonly DEFAULT_GITLAB_API_URL='https://git.tabdl.cloud/api/v4'
readonly WRAPPER_PATH="${GITLAB_MCP_WRAPPER_PATH:-$HOME/.local/bin/gitlab-mcp-wrapper.sh}"
readonly MCP_PACKAGE="${GITLAB_MCP_PACKAGE:-@zereight/mcp-gitlab@3.5.3}"
readonly OMP_CONFIG="${OMP_MCP_CONFIG:-$HOME/.omp/agent/mcp.json}"
readonly PI_CONFIG="${PI_MCP_CONFIG:-$HOME/.pi/agent/mcp.json}"
readonly CLAUDE_CONFIG="${CLAUDE_MCP_CONFIG:-$HOME/.claude.json}"
readonly HERMES_CONFIG_PATH="${HERMES_CONFIG:-$HOME/.hermes/config.yaml}"
readonly CODEX_CONFIG_PATH="${CODEX_CONFIG:-$HOME/.codex/config.toml}"
readonly BASHRC_PATH="${BASHRC_CONFIG:-$HOME/.bashrc}"
readonly ZSHRC_PATH="${ZSHRC_CONFIG:-$HOME/.zshrc}"

DRY_RUN=0
STATUS_ONLY=0

usage() {
  cat <<'EOF'
Usage: install-gitlab-mcp.sh [--dry-run | --status | --help]

Install one shared GitLab MCP wrapper into omp, Pi, Claude Code, Hermes, and Codex.
The installer never asks for, stores, or prints a GitLab token value.

Options:
  --dry-run  Show files and actions without changing anything.
  --status   Report whether each target is missing, configured, or unsupported.
  --help     Show this help text.

Environment overrides:
  GITLAB_MCP_WRAPPER_PATH  Wrapper destination.
  GITLAB_MCP_PACKAGE       npm package spec (default: @zereight/mcp-gitlab@3.5.3).
  GITLAB_API_URL            Runtime GitLab API endpoint.
  OMP_MCP_CONFIG            omp JSON config path.
  PI_MCP_CONFIG             Pi JSON config path.
  CLAUDE_MCP_CONFIG         Claude Code JSON config path.
  HERMES_CONFIG             Hermes YAML config path.
  CODEX_CONFIG              Codex TOML config path.
  BASHRC_CONFIG             Bash startup file path.
  ZSHRC_CONFIG              Zsh startup file path.
EOF
}

fail() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || fail "missing required command: $1"
}

require_python_version() {
  python3 -c 'import sys; raise SystemExit(sys.version_info < (3, 11))' || \
    fail 'Python 3.11 or newer is required'
}

backup_file() {
  local path="$1"
  local backup

  [[ -e "$path" ]] || return 0
  backup="$(mktemp "${path}.bak.gitlab-mcp-XXXXXX")"
  cp -p -- "$path" "$backup"
  printf 'Backed up %s to %s\n' "$path" "$backup"
}

validate_wrapper_path() {
  if [[ -L "$WRAPPER_PATH" ]]; then
    fail "refusing to replace symlinked wrapper path: $WRAPPER_PATH"
  fi
}

wrapper_content() {
  cat <<EOF
#!/usr/bin/env bash
set -euo pipefail

: "\${GITLAB_AI_TOKEN:?Set GITLAB_AI_TOKEN before starting an AI client}"
export GITLAB_PERSONAL_ACCESS_TOKEN="\$GITLAB_AI_TOKEN"
export GITLAB_API_URL="\${GITLAB_API_URL:-$DEFAULT_GITLAB_API_URL}"
exec npx -y "$MCP_PACKAGE"
EOF
}

write_wrapper() {
  local parent
  local temp

  parent="$(dirname "$WRAPPER_PATH")"
  mkdir -p "$parent"
  temp="$(mktemp "${WRAPPER_PATH}.tmp.XXXXXX")"
  trap 'rm -f -- "$temp"' RETURN

  wrapper_content >"$temp"
  chmod 700 "$temp"

  if [[ -f "$WRAPPER_PATH" ]] && cmp -s "$temp" "$WRAPPER_PATH"; then
    chmod 700 "$WRAPPER_PATH"
    rm -f -- "$temp"
    trap - RETURN
    printf 'Wrapper already installed: %s\n' "$WRAPPER_PATH"
    return
  fi

  if [[ -e "$WRAPPER_PATH" ]]; then
    backup_file "$WRAPPER_PATH"
  fi
  mv -f -- "$temp" "$WRAPPER_PATH"
  trap - RETURN
  printf 'Installed shared wrapper: %s\n' "$WRAPPER_PATH"
}

edit_config() {
  local format="$1"
  local path="$2"
  local action="${3:-edit}"

  if [[ "$action" == edit ]]; then
    mkdir -p "$(dirname "$path")"
  fi
  python3 - "$path" "$WRAPPER_PATH" "$format" "$action" <<'PY'
import json
import os
import re
import shutil
import sys
import tempfile
from datetime import datetime

path, wrapper, file_format, action = sys.argv[1:]
wrapper = os.path.abspath(wrapper)


def read_text():
    if not os.path.exists(path):
        return ""
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def backup_path():
    stamp = datetime.now().strftime("%Y%m%d%H%M%S%f")
    candidate = f"{path}.bak.gitlab-mcp-{stamp}-{os.getpid()}"
    suffix = 1
    while os.path.exists(candidate):
        candidate = f"{path}.bak.gitlab-mcp-{stamp}-{os.getpid()}-{suffix}"
        suffix += 1
    return candidate


def atomic_write(content, old_text):
    if content == old_text:
        return False

    if os.path.exists(path):
        shutil.copy2(path, backup_path())

    parent = os.path.dirname(os.path.abspath(path)) or "."
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o600
    descriptor, temporary = tempfile.mkstemp(
        prefix=f".{os.path.basename(path)}.tmp-", dir=parent
    )
    try:
        os.fchmod(descriptor, mode)
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            descriptor = None
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    except Exception:
        if descriptor is not None:
            os.close(descriptor)
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass
        raise
    return True


def parse_json(text):
    if not os.path.exists(path):
        data = {}
    else:
        try:
            data = json.loads(text)
        except json.JSONDecodeError as error:
            raise SystemExit(f"invalid JSON at {path}: {error}") from error
    if not isinstance(data, dict):
        raise SystemExit(f"expected a JSON object at {path}")
    if "mcpServers" not in data:
        data["mcpServers"] = {}
    servers = data["mcpServers"]
    if not isinstance(servers, dict):
        raise SystemExit(f"expected mcpServers to be an object at {path}")
    return data


def yaml_key(line):
    body = line.strip()
    if not body or body.startswith("#"):
        return None
    if ":" not in body:
        raise SystemExit(f"unsupported or malformed Hermes YAML at {path}")
    key, value = body.split(":", 1)
    if not key or any(character.isspace() for character in key):
        raise SystemExit(f"unsupported or malformed Hermes YAML at {path}")
    value = value.strip()
    if value.startswith(("[", "{")) and not value.endswith(("]", "}")):
        raise SystemExit(f"unsupported or malformed Hermes YAML at {path}")
    if value.startswith(("'", '"')) and (len(value) < 2 or value[-1] != value[0]):
        raise SystemExit(f"unsupported or malformed Hermes YAML at {path}")
    return key


def validate_hermes(text):
    root_mcp_count = 0
    in_mcp = False
    current_server = None
    server_keys = set()
    for raw_line in text.splitlines():
        if "\t" in raw_line:
            raise SystemExit(f"unsupported tab indentation in Hermes YAML at {path}")
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))
        if indent == 0:
            key = yaml_key(raw_line)
            in_mcp = key == "mcp_servers"
            current_server = None
            if key == "mcp_servers":
                root_mcp_count += 1
            if key == "mcp_servers" and raw_line.strip() != "mcp_servers:":
                raise SystemExit(f"unsupported mcp_servers value in Hermes YAML at {path}")
            continue
        if indent > 0 and stripped.startswith("mcp_servers:"):
            raise SystemExit(f"mcp_servers must be top-level in Hermes YAML at {path}")
        if not in_mcp:
            continue
        if indent < 2:
            raise SystemExit(f"unsupported Hermes YAML indentation at {path}")
        if indent == 2:
            current_server = yaml_key(raw_line)
            if current_server in server_keys:
                raise SystemExit(f"duplicate Hermes server key at {path}: {current_server}")
            server_keys.add(current_server)
            continue
        if current_server is None or indent != 4:
            raise SystemExit(f"unsupported Hermes YAML structure at {path}")
        yaml_key(raw_line)
    if root_mcp_count > 1:
        raise SystemExit(f"duplicate mcp_servers blocks in Hermes YAML at {path}")


def find_hermes_block(lines):
    for index, line in enumerate(lines):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if len(line) - len(line.lstrip(" ")) == 0 and line.strip() == "mcp_servers:":
            end = len(lines)
            for next_index in range(index + 1, len(lines)):
                candidate = lines[next_index]
                stripped = candidate.strip()
                if stripped and not stripped.startswith("#") and not candidate.startswith(" "):
                    end = next_index
                    break
            return index, end
    return None, None


def edit_hermes(text):
    validate_hermes(text)
    lines = text.splitlines(keepends=True)
    start, end = find_hermes_block(lines)
    block = [
        "  gitlab:\n",
        f"    command: {json.dumps(wrapper)}\n",
        "    connect_timeout: 60.0\n",
        "    enabled: true\n",
    ]
    if start is None:
        return text.rstrip("\n") + ("\n\n" if text else "") + "mcp_servers:\n" + "".join(block)

    gitlab = None
    for index in range(start + 1, end):
        line = lines[index]
        if re.match(r"^gitlab:\s*(?:#.*)?$", line.strip()) and len(line) - len(line.lstrip(" ")) == 2:
            gitlab = index
            break
    if gitlab is None:
        lines[end:end] = block
    else:
        child_end = gitlab + 1
        while child_end < end:
            line = lines[child_end]
            stripped = line.strip()
            indent = len(line) - len(line.lstrip(" "))
            if stripped and not stripped.startswith("#") and indent == 2:
                break
            child_end += 1
        lines[gitlab:child_end] = block
    return "".join(lines)


def load_toml(text):
    try:
        import tomllib
    except ModuleNotFoundError as error:
        raise SystemExit("Codex TOML editing requires Python 3.11 or newer") from error
    if not text:
        return {}
    try:
        data = tomllib.loads(text)
    except Exception as error:
        raise SystemExit(f"invalid TOML at {path}: {error}") from error
    if not isinstance(data, dict):
        raise SystemExit(f"expected a TOML table at {path}")
    return data


def edit_codex(text):
    data = load_toml(text)
    servers = data.get("mcp_servers")
    if servers is not None and not isinstance(servers, dict):
        raise SystemExit(f"expected mcp_servers to be a TOML table at {path}")
    replacement = f'[mcp_servers.gitlab]\ncommand = {json.dumps(wrapper)}\n'
    if re.search(r"(?m)^\s*mcp_servers\s*=", text):
        raise SystemExit(f"unsupported inline mcp_servers table at {path}")
    pattern = re.compile(r"(?ms)^\[mcp_servers\.(?:gitlab|\"gitlab\"|'gitlab')\][ \t]*\r?\n.*?(?=^\[|\Z)")
    if pattern.search(text):
        return pattern.sub(lambda _match: replacement, text, count=1)
    if isinstance(servers, dict) and "gitlab" in servers:
        raise SystemExit(f"unsupported mcp_servers.gitlab representation at {path}")
    return text.rstrip("\n") + ("\n\n" if text else "") + replacement


def render_edit(text):
    if file_format == "json":
        data = parse_json(text)
        data["mcpServers"]["gitlab"] = {"type": "stdio", "command": wrapper}
        return json.dumps(data, indent=2) + "\n"
    if file_format == "hermes":
        return edit_hermes(text)
    if file_format == "codex":
        return edit_codex(text)
    raise SystemExit(f"unknown config format: {file_format}")


def validate_rendered(content):
    if file_format == "json":
        parse_json(content)
    elif file_format == "hermes":
        validate_hermes(content)
    elif file_format == "codex":
        load_toml(content)
    else:
        raise SystemExit(f"unknown config format: {file_format}")


def is_configured(text):
    return render_edit(text) == text


text = read_text()
if action == "validate":
    if file_format == "json":
        parse_json(text)
    elif file_format == "hermes":
        validate_hermes(text)
    elif file_format == "codex":
        edit_codex(text)
    else:
        raise SystemExit(f"unknown config format: {file_format}")
elif action == "status":
    if not os.path.exists(path):
        print("missing")
    else:
        try:
            print("configured" if is_configured(text) else "needs-update")
        except SystemExit:
            print("unsupported")
elif action == "edit":
    content = render_edit(text)
    validate_rendered(content)
    changed = atomic_write(content, text)
    print(f"Configured {path}" if changed else f"Already configured {path}")
else:
    raise SystemExit(f"unknown action: {action}")
PY
}

validate_config() {
  local format="$1"
  local path="$2"
  [[ -e "$path" ]] || return 0
  edit_config "$format" "$path" validate
}

upsert_json_server() {
  edit_config json "$1"
}

upsert_hermes_server() {
  edit_config hermes "$1"
}

upsert_codex_server() {
  edit_config codex "$1"
}

validate_startup_file() {
  local path="$1"
  if [[ -L "$path" ]]; then
    fail "refusing to replace symlinked shell startup file: $path"
  fi
}

ensure_token_export() {
  local path="$1"

  validate_startup_file "$path"
  mkdir -p "$(dirname "$path")"
  if [[ ! -e "$path" ]]; then
    : >"$path"
  fi
  local export_count
  export_count="$(grep -Ec '^[[:space:]]*export[[:space:]]+GITLAB_AI_TOKEN([[:space:]]|=|$)' "$path" || true)"
  if ((export_count > 1)); then
    local temp
    temp="$(mktemp "${path}.tmp.XXXXXX")"
    trap 'rm -f -- "$temp"' RETURN
    cp -p -- "$path" "$temp"
    awk '
      /^[[:space:]]*export[[:space:]]+GITLAB_AI_TOKEN([[:space:]]|=|$)/ {
        if (seen++) next
      }
      { print }
    ' "$path" >"$temp"
    backup_file "$path"
    mv -f -- "$temp" "$path"
    trap - RETURN
    printf 'Normalized GITLAB_AI_TOKEN declarations in %s\n' "$path"
  elif ((export_count == 0)); then
    local temp
    temp="$(mktemp "${path}.tmp.XXXXXX")"
    trap 'rm -f -- "$temp"' RETURN
    cp -p -- "$path" "$temp"
    cat >>"$temp" <<'EOF'

# GitLab MCP token: set GITLAB_AI_TOKEN in your environment; this installer does not set its value.
export GITLAB_AI_TOKEN
EOF
    backup_file "$path"
    mv -f -- "$temp" "$path"
    trap - RETURN
    printf 'Added GITLAB_AI_TOKEN declaration to %s\n' "$path"
  else
    printf 'GITLAB_AI_TOKEN declaration already exists in %s\n' "$path"
  fi
}

status_path() {
  local label="$1"
  local format="$2"
  local path="$3"
  local status

  status="$(edit_config "$format" "$path" status)"
  printf '%s: %s (%s)\n' "$label" "$status" "$path"
}

wrapper_is_current() {
  [[ -f "$WRAPPER_PATH" && -x "$WRAPPER_PATH" ]] || return 1
  [[ "$(stat -c '%a' "$WRAPPER_PATH")" == 700 ]] || return 1
  cmp -s "$WRAPPER_PATH" <(wrapper_content)
}

plan_path() {
  local label="$1"
  local format="$2"
  local path="$3"
  local status
  local action

  status="$(edit_config "$format" "$path" status)"
  case "$status" in
    configured) action='no change' ;;
    missing) action='create' ;;
    needs-update) action='update' ;;
    unsupported) action='fail (unsupported)' ;;
    *) action="fail ($status)" ;;
  esac
  printf '%s: %s (%s)\n' "$label" "$action" "$path"
}

print_plan() {
  printf 'Dry run: no files will be changed.\n'
  printf 'Package: %s\n' "$MCP_PACKAGE"
  if wrapper_is_current; then
    printf 'wrapper: no change (%s)\n' "$WRAPPER_PATH"
  elif [[ -e "$WRAPPER_PATH" ]]; then
    printf 'wrapper: update (%s)\n' "$WRAPPER_PATH"
  else
    printf 'wrapper: create (%s)\n' "$WRAPPER_PATH"
  fi
  plan_path omp json "$OMP_CONFIG"
  plan_path pi json "$PI_CONFIG"
  plan_path claude json "$CLAUDE_CONFIG"
  plan_path hermes hermes "$HERMES_CONFIG_PATH"
  plan_path codex codex "$CODEX_CONFIG_PATH"
  for startup_file in "$BASHRC_PATH" "$ZSHRC_PATH"; do
    if grep -Eq '^[[:space:]]*export[[:space:]]+GITLAB_AI_TOKEN([[:space:]]|=|$)' "$startup_file" 2>/dev/null; then
      printf 'token export: no change (%s)\n' "$startup_file"
    elif [[ -e "$startup_file" ]]; then
      printf 'token export: update (%s; backup first)\n' "$startup_file"
    else
      printf 'token export: create (%s)\n' "$startup_file"
    fi
  done
  printf 'Backups: created only for changed existing files.\n'
}

print_status() {
  require_command python3
  if wrapper_is_current; then
    printf 'wrapper: configured (%s)\n' "$WRAPPER_PATH"
  elif [[ -e "$WRAPPER_PATH" ]]; then
    printf 'wrapper: needs-update (%s)\n' "$WRAPPER_PATH"
  else
    printf 'wrapper: missing (%s)\n' "$WRAPPER_PATH"
  fi
  status_path omp json "$OMP_CONFIG"
  status_path pi json "$PI_CONFIG"
  status_path claude json "$CLAUDE_CONFIG"
  status_path hermes hermes "$HERMES_CONFIG_PATH"
  status_path codex codex "$CODEX_CONFIG_PATH"
  for startup_file in "$BASHRC_PATH" "$ZSHRC_PATH"; do
    if grep -Eq '^[[:space:]]*export[[:space:]]+GITLAB_AI_TOKEN([[:space:]]|=|$)' "$startup_file" 2>/dev/null; then
      printf 'token export: configured (%s)\n' "$startup_file"
    else
      printf 'token export: needs-update (%s)\n' "$startup_file"
    fi
  done
}

while (($#)); do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      ;;
    --status)
      STATUS_ONLY=1
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    --)
      shift
      (($# == 0)) || fail "unexpected argument: $1"
      break
      ;;
    *)
      fail "unknown option: $1 (use --help for usage)"
      ;;
  esac
  shift
done

if ((DRY_RUN && STATUS_ONLY)); then
  fail '--dry-run and --status cannot be used together'
fi
if [[ ! "$MCP_PACKAGE" =~ ^(@[A-Za-z0-9_.-]+/)?[A-Za-z0-9_.-]+(@[A-Za-z0-9][A-Za-z0-9._-]*)?$ ]]; then
  fail "invalid GITLAB_MCP_PACKAGE: $MCP_PACKAGE"
fi
if ((DRY_RUN)); then
  require_command python3
  require_python_version
  validate_wrapper_path
  validate_config json "$OMP_CONFIG"
  validate_config json "$PI_CONFIG"
  validate_config json "$CLAUDE_CONFIG"
  validate_config hermes "$HERMES_CONFIG_PATH"
  validate_config codex "$CODEX_CONFIG_PATH"
  validate_startup_file "$BASHRC_PATH"
  validate_startup_file "$ZSHRC_PATH"
  print_plan
  exit 0
fi
if ((STATUS_ONLY)); then
  print_status
  exit 0
fi

require_command python3
require_command npx
require_python_version

# Validate every existing config before changing the wrapper or any target.
validate_wrapper_path
validate_config json "$OMP_CONFIG"
validate_config json "$PI_CONFIG"
validate_config json "$CLAUDE_CONFIG"
validate_config hermes "$HERMES_CONFIG_PATH"
validate_config codex "$CODEX_CONFIG_PATH"
validate_startup_file "$BASHRC_PATH"
validate_startup_file "$ZSHRC_PATH"

write_wrapper
upsert_json_server "$OMP_CONFIG"
upsert_json_server "$PI_CONFIG"
upsert_json_server "$CLAUDE_CONFIG"
upsert_hermes_server "$HERMES_CONFIG_PATH"
upsert_codex_server "$CODEX_CONFIG_PATH"
ensure_token_export "$BASHRC_PATH"
ensure_token_export "$ZSHRC_PATH"

cat <<'EOF'

GitLab MCP installation is configured for omp, Pi, Claude Code, Hermes, and Codex.

No token value was set. Before starting an AI client, set:
  export GITLAB_AI_TOKEN='your-gitlab-personal-access-token'

The shared wrapper defaults to the configured self-hosted GitLab API. Override it
for another instance with GITLAB_API_URL before starting the client.
EOF
