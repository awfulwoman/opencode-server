#!/usr/bin/env bash
# Seeds the convenience toolchain on first start, then runs opencode.
#
# The seed runs in the background so the server is available immediately and a
# failure (GitHub unreachable) never blocks startup. The seed script writes its
# stamp only when every tool installed, so a partial seed retries.
set -euo pipefail

if [ "${OPENCODE_SKIP_SEED:-0}" != 1 ] \
  && [ ! -f /app/.mise-seeded ] \
  && [ -w /app ]; then
  (/usr/local/bin/mise-seed || printf 'seed failed; see /app/log/mise-seed.log\n' >&2) &
fi

exec /usr/local/bin/opencode "$@"
