#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d)"
CASE_HOME="$TEST_ROOT/home"
FAKE_BIN="$TEST_ROOT/bin"
FAKE_NPX_LOG="$TEST_ROOT/npx.log"
EXPECTED_PACKAGE="@zereight/mcp-gitlab@3.5.3"
SENTINEL_TOKEN='installer-test-token-do-not-print'

cleanup() {
  rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_file() {
  [[ -f "$1" ]] || fail "expected file: $1"
}

assert_not_file() {
  [[ ! -e "$1" ]] || fail "did not expect path: $1"
}

assert_contains() {
  grep -Fq -- "$2" "$1" || fail "expected '$2' in $1"
}

assert_not_contains() {
  ! grep -Fq -- "$2" "$1" || fail "did not expect '$2' in $1"
}

assert_secret_contains() {
  grep -Fq -- "$2" "$1" || fail "expected secret marker in $1"
}

assert_equal() {
  [[ "$1" == "$2" ]] || fail "expected '$1', got '$2'"
}

snapshot_files() {
  python3 - "$1" <<'PY'
import hashlib
import pathlib
import sys
root = pathlib.Path(sys.argv[1])
for path in sorted(item for item in root.rglob('*') if item.is_file()):
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    print(f'{path.relative_to(root)} {digest}')
PY
}

new_case() {
  rm -rf "$CASE_HOME" "$FAKE_BIN" "$FAKE_NPX_LOG"
  mkdir -p "$CASE_HOME" "$FAKE_BIN"
  cat >"$FAKE_BIN/npx" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "args=$*" >>"${FAKE_NPX_LOG:?}"
printf '%s\n' "token=${GITLAB_PERSONAL_ACCESS_TOKEN-}" >>"${FAKE_NPX_LOG:?}"
printf '%s\n' "api=${GITLAB_API_URL-}" >>"${FAKE_NPX_LOG:?}"
EOF
  chmod 700 "$FAKE_BIN/npx"
}

run_installer() {
  HOME="$CASE_HOME" \
  PATH="$FAKE_BIN:$PATH" \
  FAKE_NPX_LOG="$FAKE_NPX_LOG" \
  GITLAB_MCP_WRAPPER_PATH="$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh" \
  bash "$ROOT_DIR/install-gitlab-mcp.sh" "$@"
}

run_installer_at_wrapper() {
  local wrapper_path="$1"
  shift
  HOME="$CASE_HOME" \
  PATH="$FAKE_BIN:$PATH" \
  FAKE_NPX_LOG="$FAKE_NPX_LOG" \
  GITLAB_MCP_WRAPPER_PATH="$wrapper_path" \
  bash "$ROOT_DIR/install-gitlab-mcp.sh" "$@"
}

run_installer_expect_failure() {
  if run_installer >/dev/null 2>"$TEST_ROOT/error.log"; then
    fail "installer unexpectedly succeeded"
  fi
}

run_installer_with_args_expect_failure() {
  if run_installer "$@" >/dev/null 2>"$TEST_ROOT/error.log"; then
    fail "installer unexpectedly succeeded"
  fi
}

test_package_is_pinned() {
  new_case
  run_installer >/dev/null
  assert_contains "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh" "$EXPECTED_PACKAGE"
  if grep -Eq '^exec npx -y @zereight/mcp-gitlab$' "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"; then
    fail 'wrapper uses an unpinned MCP package'
  fi
}

test_fresh_install_configures_all_targets() {
  new_case
  run_installer >/dev/null
  for path in \
    "$CASE_HOME/.omp/agent/mcp.json" \
    "$CASE_HOME/.pi/agent/mcp.json" \
    "$CASE_HOME/.claude.json" \
    "$CASE_HOME/.hermes/config.yaml" \
    "$CASE_HOME/.codex/config.toml" \
    "$CASE_HOME/.bashrc" \
    "$CASE_HOME/.zshrc"; do
    assert_file "$path"
  done
  [[ "$(stat -c '%a' "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh")" == 700 ]] || fail 'wrapper is not mode 700'
  assert_contains "$CASE_HOME/.bashrc" 'export GITLAB_AI_TOKEN'
  assert_contains "$CASE_HOME/.zshrc" 'export GITLAB_AI_TOKEN'
  python3 - "$CASE_HOME/.omp/agent/mcp.json" <<'PY'
import json
import sys
with open(sys.argv[1], encoding='utf-8') as handle:
    data = json.load(handle)
assert data['mcpServers']['gitlab']['type'] == 'stdio'
PY
}

test_rerun_is_idempotent() {
  new_case
  run_installer >/dev/null
  before="$(snapshot_files "$CASE_HOME")"
  run_installer >/dev/null
  after="$(snapshot_files "$CASE_HOME")"
  assert_equal "$before" "$after"
}

test_existing_formats_preserve_unrelated_values() {
  new_case
  mkdir -p "$CASE_HOME/.omp/agent" "$CASE_HOME/.pi/agent" "$CASE_HOME/.hermes" "$CASE_HOME/.codex"
  cp "$ROOT_DIR/tests/fixtures/json-existing.json" "$CASE_HOME/.omp/agent/mcp.json"
  cp "$ROOT_DIR/tests/fixtures/json-existing.json" "$CASE_HOME/.pi/agent/mcp.json"
  cp "$ROOT_DIR/tests/fixtures/hermes-existing.yaml" "$CASE_HOME/.hermes/config.yaml"
  cp "$ROOT_DIR/tests/fixtures/codex-existing.toml" "$CASE_HOME/.codex/config.toml"
  run_installer >/dev/null
  assert_contains "$CASE_HOME/.omp/agent/mcp.json" '"keep": true'
  assert_contains "$CASE_HOME/.pi/agent/mcp.json" '"existing-command"'
  assert_contains "$CASE_HOME/.hermes/config.yaml" 'other_setting: keep'
  assert_contains "$CASE_HOME/.codex/config.toml" 'value = "keep-me"'
  assert_contains "$CASE_HOME/.codex/config.toml" 'command = "/tmp/'
}

test_backup_names_do_not_collide() {
  new_case
  run_installer >/dev/null
  printf '{"mcpServers":{"gitlab":{"type":"stdio","command":"old-one"}}}\n' >"$CASE_HOME/.omp/agent/mcp.json"
  run_installer >/dev/null
  printf '{"mcpServers":{"gitlab":{"type":"stdio","command":"old-two"}}}\n' >"$CASE_HOME/.omp/agent/mcp.json"
  run_installer >/dev/null
  backups=("$CASE_HOME/.omp/agent/"*.bak.gitlab-mcp-*)
  assert_equal "2" "${#backups[@]}"
  assert_contains "${backups[0]}" 'old-one'
  assert_contains "${backups[1]}" 'old-two'
}

test_failed_config_write_preserves_destination() {
  new_case
  mkdir -p "$CASE_HOME/locked"
  printf '{"keep": true}\n' >"$CASE_HOME/locked/mcp.json"
  chmod 500 "$CASE_HOME/locked"
  before="$(cat "$CASE_HOME/locked/mcp.json")"
  if OMP_MCP_CONFIG="$CASE_HOME/locked/mcp.json" run_installer >/dev/null 2>"$TEST_ROOT/error.log"; then
    fail 'installer unexpectedly succeeded in read-only directory'
  fi
  after="$(cat "$CASE_HOME/locked/mcp.json")"
  assert_equal "$before" "$after"
  if find "$CASE_HOME/locked" -type f -name '*.tmp-*' -print -quit | grep -q .; then
    fail 'temporary file survived failed write'
  fi
  chmod 700 "$CASE_HOME/locked"
}

test_quoted_codex_target_is_replaced() {
  new_case
  mkdir -p "$CASE_HOME/.codex"
  cp "$ROOT_DIR/tests/fixtures/codex-quoted-existing.toml" "$CASE_HOME/.codex/config.toml"
  run_installer >/dev/null
  python3 - "$CASE_HOME/.codex/config.toml" "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh" <<'PY'
import os
import sys
import tomllib
with open(sys.argv[1], 'rb') as handle:
    data = tomllib.load(handle)
assert data['mcp_servers']['gitlab']['command'] == os.path.abspath(sys.argv[2])
assert data['other']['value'] == 'keep-me'
PY
  if grep -c '^\[mcp_servers' "$CASE_HOME/.codex/config.toml" | grep -q '^2$'; then
    fail 'Codex target was duplicated instead of replaced'
  fi
}

test_inline_codex_target_is_rejected_before_writes() {
  new_case
  mkdir -p "$CASE_HOME/.codex"
  cp "$ROOT_DIR/tests/fixtures/codex-inline-existing.toml" "$CASE_HOME/.codex/config.toml"
  before="$(cat "$CASE_HOME/.codex/config.toml")"
  run_installer_expect_failure
  after="$(cat "$CASE_HOME/.codex/config.toml")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_inline_codex_root_is_rejected_before_writes() {
  new_case
  mkdir -p "$CASE_HOME/.codex"
  cp "$ROOT_DIR/tests/fixtures/codex-inline-root-existing.toml" "$CASE_HOME/.codex/config.toml"
  before="$(cat "$CASE_HOME/.codex/config.toml")"
  run_installer_expect_failure
  after="$(cat "$CASE_HOME/.codex/config.toml")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_duplicate_hermes_target_is_rejected() {
  new_case
  mkdir -p "$CASE_HOME/.hermes"
  cp "$ROOT_DIR/tests/fixtures/duplicate-hermes.yaml" "$CASE_HOME/.hermes/config.yaml"
  before="$(cat "$CASE_HOME/.hermes/config.yaml")"
  run_installer_expect_failure
  after="$(cat "$CASE_HOME/.hermes/config.yaml")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_rerun_repairs_wrapper_permissions() {
  new_case
  run_installer >/dev/null
  chmod 600 "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
  run_installer >/dev/null
  [[ "$(stat -c '%a' "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh")" == 700 ]] || fail 'rerun did not restore wrapper mode 700'
}

test_empty_json_is_rejected_before_writes() {
  new_case
  mkdir -p "$CASE_HOME/.omp/agent"
  : >"$CASE_HOME/.omp/agent/mcp.json"
  before="$(sha256sum "$CASE_HOME/.omp/agent/mcp.json")"
  run_installer_expect_failure
  after="$(sha256sum "$CASE_HOME/.omp/agent/mcp.json")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_null_mcp_servers_is_rejected_before_writes() {
  new_case
  mkdir -p "$CASE_HOME/.omp/agent"
  printf '{"mcpServers": null}\n' >"$CASE_HOME/.omp/agent/mcp.json"
  before="$(cat "$CASE_HOME/.omp/agent/mcp.json")"
  run_installer_expect_failure
  after="$(cat "$CASE_HOME/.omp/agent/mcp.json")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_wrapper_symlink_is_rejected_without_writes() {
  new_case
  printf 'existing wrapper\n' >"$CASE_HOME/real-wrapper"
  ln -s "$CASE_HOME/real-wrapper" "$CASE_HOME/wrapper-link"
  before="$(cat "$CASE_HOME/real-wrapper")"
  if run_installer_at_wrapper "$CASE_HOME/wrapper-link" >/dev/null 2>"$TEST_ROOT/error.log"; then
    fail 'installer unexpectedly accepted a symlinked wrapper'
  fi
  after="$(cat "$CASE_HOME/real-wrapper")"
  assert_equal "$before" "$after"
  [[ -L "$CASE_HOME/wrapper-link" ]] || fail 'wrapper symlink was replaced'
  assert_not_file "$CASE_HOME/.omp/agent/mcp.json"
}

test_custom_wrapper_path_is_escaped_in_configs() {
  wrapper="$CASE_HOME/mcp\"wrapper.sh"
  run_installer_at_wrapper "$wrapper" >/dev/null
  python3 - "$CASE_HOME/.codex/config.toml" "$wrapper" <<'PY'
import os
import sys
import tomllib
with open(sys.argv[1], 'rb') as handle:
    data = tomllib.load(handle)
assert data['mcp_servers']['gitlab']['command'] == os.path.abspath(sys.argv[2])
PY
  assert_contains "$CASE_HOME/.hermes/config.yaml" 'command: "/tmp/'
}

test_unexported_token_assignment_gets_exported() {
  new_case
  mkdir -p "$CASE_HOME"
  printf 'GITLAB_AI_TOKEN=%s\n' "$SENTINEL_TOKEN" >"$CASE_HOME/.bashrc"
  run_installer >/dev/null
  assert_contains "$CASE_HOME/.bashrc" 'export GITLAB_AI_TOKEN'
  assert_secret_contains "$CASE_HOME/.bashrc" "$SENTINEL_TOKEN"
}

test_existing_exported_token_is_not_duplicated() {
  new_case
  printf 'export GITLAB_AI_TOKEN\n' >"$CASE_HOME/.bashrc"
  run_installer >/dev/null
  assert_equal '1' "$(grep -Ec '^[[:space:]]*export[[:space:]]+GITLAB_AI_TOKEN([[:space:]]|=|$)' "$CASE_HOME/.bashrc")"
}

test_similar_token_name_is_not_treated_as_export() {
  new_case
  printf 'GITLAB_AI_TOKEN_EXTRA=value\n' >"$CASE_HOME/.bashrc"
  run_installer >/dev/null
  assert_contains "$CASE_HOME/.bashrc" 'export GITLAB_AI_TOKEN'
}

test_shell_symlink_is_rejected_without_writes() {
  new_case
  printf 'existing\n' >"$CASE_HOME/real-bashrc"
  ln -s "$CASE_HOME/real-bashrc" "$CASE_HOME/.bashrc"
  before="$(cat "$CASE_HOME/real-bashrc")"
  run_installer_expect_failure
  after="$(cat "$CASE_HOME/real-bashrc")"
  assert_equal "$before" "$after"
  [[ -L "$CASE_HOME/.bashrc" ]] || fail 'shell startup symlink was replaced'
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_malformed_json_is_rejected_before_writes() {
  new_case
  mkdir -p "$CASE_HOME/.omp/agent"
  cp "$ROOT_DIR/tests/fixtures/malformed-json.json" "$CASE_HOME/.omp/agent/mcp.json"
  before="$(cat "$CASE_HOME/.omp/agent/mcp.json")"
  run_installer_expect_failure
  after="$(cat "$CASE_HOME/.omp/agent/mcp.json")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_malformed_codex_is_rejected_before_writes() {
  new_case
  mkdir -p "$CASE_HOME/.codex"
  cp "$ROOT_DIR/tests/fixtures/malformed-codex.toml" "$CASE_HOME/.codex/config.toml"
  before="$(cat "$CASE_HOME/.codex/config.toml")"
  run_installer_expect_failure
  after="$(cat "$CASE_HOME/.codex/config.toml")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_malformed_hermes_is_rejected_before_writes() {
  new_case
  mkdir -p "$CASE_HOME/.hermes"
  cp "$ROOT_DIR/tests/fixtures/malformed-hermes.yaml" "$CASE_HOME/.hermes/config.yaml"
  before="$(cat "$CASE_HOME/.hermes/config.yaml")"
  run_installer_expect_failure
  after="$(cat "$CASE_HOME/.hermes/config.yaml")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_malformed_hermes_scalar_is_rejected_before_writes() {
  new_case
  printf 'other: ["%s\n' "$SENTINEL_TOKEN" >"$CASE_HOME/config.yaml"
  before="$(cat "$CASE_HOME/config.yaml")"
  HERMES_CONFIG="$CASE_HOME/config.yaml" run_installer_expect_failure
  assert_not_contains "$TEST_ROOT/error.log" "$SENTINEL_TOKEN"
  after="$(cat "$CASE_HOME/config.yaml")"
  assert_equal "$before" "$after"
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_wrapper_forwards_environment_without_arguments() {
  new_case
  run_installer >/dev/null
  GITLAB_AI_TOKEN="$SENTINEL_TOKEN" GITLAB_API_URL='https://gitlab.example.test/api/v4' \
    PATH="$FAKE_BIN:$PATH" FAKE_NPX_LOG="$FAKE_NPX_LOG" \
    "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh" >/dev/null
  assert_secret_contains "$FAKE_NPX_LOG" "token=$SENTINEL_TOKEN"
  assert_contains "$FAKE_NPX_LOG" 'api=https://gitlab.example.test/api/v4'
  assert_contains "$FAKE_NPX_LOG" 'args=-y @zereight/mcp-gitlab@3.5.3'
}

test_wrapper_requires_token() {
  new_case
  run_installer >/dev/null
  if env -u GITLAB_AI_TOKEN -u GITLAB_PERSONAL_ACCESS_TOKEN \
    "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh" >"$TEST_ROOT/wrapper.out" 2>"$TEST_ROOT/wrapper.err"; then
    fail 'wrapper unexpectedly ran without a token'
  fi
  assert_contains "$TEST_ROOT/wrapper.err" 'GITLAB_AI_TOKEN'
}

test_dry_run_does_not_write() {
  new_case
  output="$(run_installer --dry-run)"
  assert_contains <(printf '%s\n' "$output") 'Dry run: no files will be changed.'
  assert_contains <(printf '%s\n' "$output") 'wrapper: create'
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
  assert_not_file "$CASE_HOME/.omp/agent/mcp.json"
}

test_dry_run_preserves_existing_home() {
  new_case
  run_installer >/dev/null
  before="$(snapshot_files "$CASE_HOME")"
  output="$(run_installer --dry-run)"
  after="$(snapshot_files "$CASE_HOME")"
  assert_equal "$before" "$after"
  assert_contains <(printf '%s\n' "$output") 'wrapper: no change'
}

test_stale_wrapper_is_needs_update() {
  new_case
  mkdir -p "$CASE_HOME/.local/bin"
  printf '#!/usr/bin/env bash\necho stale\n' >"$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
  chmod 700 "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
  output="$(run_installer --status)"
  assert_contains <(printf '%s\n' "$output") 'wrapper: needs-update'
}

test_wrapper_mode_repair_is_reported_by_dry_run() {
  new_case
  run_installer >/dev/null
  chmod 755 "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
  output="$(run_installer --dry-run)"
  assert_contains <(printf '%s\n' "$output") 'wrapper: update'
}

test_duplicate_token_exports_are_normalized() {
  new_case
  printf 'export GITLAB_AI_TOKEN\nexport GITLAB_AI_TOKEN\n' >"$CASE_HOME/.bashrc"
  run_installer >/dev/null
  assert_equal '1' "$(grep -Ec '^[[:space:]]*export[[:space:]]+GITLAB_AI_TOKEN([[:space:]]|=|$)' "$CASE_HOME/.bashrc")"
}

test_dry_run_rejects_malformed_config() {
  new_case
  mkdir -p "$CASE_HOME/.omp/agent"
  cp "$ROOT_DIR/tests/fixtures/malformed-json.json" "$CASE_HOME/.omp/agent/mcp.json"
  run_installer_with_args_expect_failure --dry-run
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_dry_run_rejects_invalid_package() {
  new_case
  if GITLAB_MCP_PACKAGE='not valid' run_installer --dry-run >/dev/null 2>"$TEST_ROOT/error.log"; then
    fail 'dry-run unexpectedly accepted invalid package'
  fi
  assert_contains "$TEST_ROOT/error.log" 'invalid GITLAB_MCP_PACKAGE'
}

test_status_reports_missing_and_configured() {
  new_case
  output="$(run_installer --status)"
  assert_contains <(printf '%s\n' "$output") 'missing'
  run_installer >/dev/null
  output="$(run_installer --status)"
  assert_not_contains <(printf '%s\n' "$output") 'unsupported'
  assert_contains <(printf '%s\n' "$output") 'configured'
}

test_status_reports_unsupported_config() {
  new_case
  mkdir -p "$CASE_HOME/.omp/agent"
  cp "$ROOT_DIR/tests/fixtures/malformed-json.json" "$CASE_HOME/.omp/agent/mcp.json"
  output="$(run_installer --status)"
  assert_contains <(printf '%s\n' "$output") 'unsupported'
}

test_help_is_available_without_dependencies() {
  new_case
  output="$(PATH="$FAKE_BIN" HOME="$CASE_HOME" bash "$ROOT_DIR/install-gitlab-mcp.sh" --help)"
  assert_contains <(printf '%s\n' "$output") '--dry-run'
  assert_contains <(printf '%s\n' "$output") 'GITLAB_MCP_PACKAGE'
}

test_missing_python_is_reported() {
  new_case
  if HOME="$CASE_HOME" PATH="$FAKE_BIN" bash "$ROOT_DIR/install-gitlab-mcp.sh" >/dev/null 2>"$TEST_ROOT/error.log"; then
    fail 'installer unexpectedly succeeded without python3'
  fi
  assert_contains "$TEST_ROOT/error.log" 'missing required command: python3'
}

test_missing_npx_is_reported() {
  new_case
  cat >"$FAKE_BIN/python3" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod 700 "$FAKE_BIN/python3"
  rm -f "$FAKE_BIN/npx"
  if HOME="$CASE_HOME" PATH="$FAKE_BIN" bash "$ROOT_DIR/install-gitlab-mcp.sh" >/dev/null 2>"$TEST_ROOT/error.log"; then
    fail 'installer unexpectedly succeeded without npx'
  fi
  assert_contains "$TEST_ROOT/error.log" 'missing required command: npx'
}

test_python_version_is_checked_before_writes() {
  new_case
  cat >"$FAKE_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == '-c' ]]; then
  exit 1
fi
exit 0
EOF
  chmod 700 "$FAKE_BIN/python3"
  if HOME="$CASE_HOME" PATH="$FAKE_BIN" bash "$ROOT_DIR/install-gitlab-mcp.sh" >/dev/null 2>"$TEST_ROOT/error.log"; then
    fail 'installer unexpectedly accepted an unsupported Python version'
  fi
  assert_contains "$TEST_ROOT/error.log" 'Python 3.11 or newer'
  assert_not_file "$CASE_HOME/.local/bin/gitlab-mcp-wrapper.sh"
}

test_new_file_modes_and_temp_cleanup() {
  new_case
  run_installer >/dev/null
  for path in "$CASE_HOME/.omp/agent/mcp.json" "$CASE_HOME/.pi/agent/mcp.json" "$CASE_HOME/.claude.json" "$CASE_HOME/.hermes/config.yaml" "$CASE_HOME/.codex/config.toml"; do
    [[ "$(stat -c '%a' "$path")" == 600 ]] || fail "config is not mode 600: $path"
  done
  if find "$CASE_HOME" -type f \( -name '*.tmp*' -o -name '.tmp-*' \) -print -quit | grep -q .; then
    fail 'temporary installer file was left behind'
  fi
}

test_installer_output_and_generated_files_contain_no_token() {
  new_case
  output="$(GITLAB_AI_TOKEN="$SENTINEL_TOKEN" run_installer)"
  assert_not_contains <(printf '%s\n' "$output") "$SENTINEL_TOKEN"
  if find "$CASE_HOME" -type f -print0 | xargs -0 grep -lF -- "$SENTINEL_TOKEN" >/dev/null 2>&1; then
    fail 'generated files contain the token sentinel'
  fi
}

tests=(
  test_package_is_pinned
  test_fresh_install_configures_all_targets
  test_rerun_is_idempotent
  test_existing_formats_preserve_unrelated_values
  test_backup_names_do_not_collide
  test_failed_config_write_preserves_destination
  test_quoted_codex_target_is_replaced
  test_inline_codex_target_is_rejected_before_writes
  test_inline_codex_root_is_rejected_before_writes
  test_duplicate_hermes_target_is_rejected
  test_rerun_repairs_wrapper_permissions
  test_empty_json_is_rejected_before_writes
  test_null_mcp_servers_is_rejected_before_writes
  test_wrapper_symlink_is_rejected_without_writes
  test_custom_wrapper_path_is_escaped_in_configs
  test_unexported_token_assignment_gets_exported
  test_existing_exported_token_is_not_duplicated
  test_similar_token_name_is_not_treated_as_export
  test_shell_symlink_is_rejected_without_writes
  test_malformed_json_is_rejected_before_writes
  test_malformed_codex_is_rejected_before_writes
  test_malformed_hermes_is_rejected_before_writes
  test_malformed_hermes_scalar_is_rejected_before_writes
  test_wrapper_forwards_environment_without_arguments
  test_wrapper_requires_token
  test_wrapper_mode_repair_is_reported_by_dry_run
  test_duplicate_token_exports_are_normalized
  test_dry_run_does_not_write
  test_dry_run_preserves_existing_home
  test_dry_run_rejects_malformed_config
  test_dry_run_rejects_invalid_package
  test_status_reports_missing_and_configured
  test_status_reports_unsupported_config
  test_help_is_available_without_dependencies
  test_missing_python_is_reported
  test_missing_npx_is_reported
  test_python_version_is_checked_before_writes
  test_new_file_modes_and_temp_cleanup
  test_installer_output_and_generated_files_contain_no_token
)

run_test() {
  local name="$1"
  printf 'RUN %s\n' "$name"
  "$name"
  printf 'PASS %s\n' "$name"
}

if (($#)); then
  run_test "$1"
else
  for test_name in "${tests[@]}"; do
    run_test "$test_name"
  done
fi

printf 'All installer tests passed.\n'
