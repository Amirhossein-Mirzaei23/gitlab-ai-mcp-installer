# Contributing

## Development checks

Run the dependency-light regression suite from the repository root:

```sh
bash -n install-gitlab-mcp.sh tests/test_installer.sh
bash tests/test_installer.sh
```

If available, run ShellCheck as well:

```sh
shellcheck install-gitlab-mcp.sh tests/test_installer.sh
```

The tests use temporary homes and fake `npx` executables. They do not need a GitLab token, network access, or a real AI harness.

## Compatibility

Keep the installer Bash-compatible and preserve the five supported targets: omp, Pi, Claude Code, Hermes, and Codex. Configuration edits must be atomic, idempotent, and fail closed for malformed or unsupported existing files. Preserve the shared wrapper and environment-variable path overrides unless a compatibility change is documented.

The default `@zereight/mcp-gitlab` package version is pinned in `install-gitlab-mcp.sh`. Package upgrades require focused regression tests and matching README changes.

## Security

Never commit a GitLab token, include one in an issue or log, or add a test that prints a token. The installer must not prompt for, persist, or echo token values. Report security issues without including credentials or sensitive generated configuration.
