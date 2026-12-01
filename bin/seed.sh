#!/usr/bin/env bash
# Installs the convenience toolchain declared in /usr/local/share/opencode/tools.txt
# into /app with mise, and stamps completion. Run on first container start (in
# the background, by entrypoint) and directly by CI.
set -uo pipefail

tools=/usr/local/share/opencode/tools.txt
log_dir=/app/log
stamp=/app/.mise-seeded
failed=0

[ -w /app ] || {
  printf 'mise-seed: /app is not writable; skipping\n' >&2
  exit 0
}

mkdir -p "$log_dir" || true
exec 3>&2
exec >>"$log_dir/mise-seed.log" 2>&1

printf '== %s seeding toolchain\n' "$(date -Is)"
while IFS= read -r spec; do
  case "$spec" in
    '' | '#'*) continue ;;
  esac
  printf '== %s mise use -g --pin %s\n' "$(date -Is)" "$spec"
  if ! mise use -g --pin "$spec"; then
    printf '!! %s failed: %s\n' "$(date -Is)" "$spec"
    failed=1
  fi
done <"$tools"

if ! mise reshim; then
  printf '!! reshim failed\n'
  failed=1
fi

if [ "$failed" -eq 0 ]; then
  touch "$stamp"
  printf '== %s seed complete\n' "$(date -Is)"
else
  printf '== %s seed incomplete; will retry on next start\n' "$(date -Is)"
fi

exit "$failed"
