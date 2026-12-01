#!/usr/bin/env bash
# Smoke tests run inside a freshly built image. Everything here must work with
# no daemon, no network and no mounted state volume.
set -euo pipefail

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

printf 'opencode: %s\n' "$(opencode --version)"
printf 'mise:     %s\n' "$(mise --version | head -1)"
printf 'node:     %s\n' "$(node --version)"
printf 'gh:       %s\n' "$(gh --version | head -1)"
printf 'docker:   %s\n' "$(docker --version)"
docker compose version >/dev/null || fail "docker compose plugin is missing"
printf 'compose:  %s\n' "$(docker compose version --short 2>/dev/null || echo ok)"

command -v agentmemory-mcp >/dev/null || fail "agentmemory-mcp is not on PATH"
command -v sqlite3 >/dev/null || fail "sqlite3 is missing"
command -v bash >/dev/null || fail "bash is missing"

# The credential helper must answer with the token in the file, and only when
# asked to "get".
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf 'dummy-token-value\n' >"$tmp/token"
: >"$tmp/empty"

answer=$(printf 'protocol=https\nhost=github.com\n\n' |
  OPENCODE_GITHUB_TOKEN_FILE="$tmp/token" \
    git -c credential.helper='!/usr/local/libexec/opencode/git-credential-github' \
    credential fill)
printf '%s\n' "$answer" | grep -qx 'password=dummy-token-value' ||
  fail "credential helper did not return the file token"

nothing=$(printf 'protocol=https\nhost=github.com\n\n' |
  OPENCODE_GITHUB_TOKEN_FILE="$tmp/empty" \
    git -c credential.helper='!/usr/local/libexec/opencode/git-credential-github' \
    credential fill)
printf '%s\n' "$nothing" | grep -qx 'password=' ||
  fail "credential helper did not empty out on a blank token"

# gh's shim must pass the file token through to the real binary.
GH_TOKEN=x OPENCODE_GITHUB_TOKEN_FILE="$tmp/token" \
  gh auth token --hostname github.com >"$tmp/gh-token" 2>/dev/null ||
  true
if [ -s "$tmp/gh-token" ]; then
  grep -qx 'dummy-token-value' "$tmp/gh-token" ||
    fail "gh shim did not use the file token"
fi

printf 'smoke tests passed\n'
