# opencode-server

The container image for a long-lived [opencode](https://opencode.ai) server.
Clients attach to it over the network with `opencode --server`; the server owns
sessions, configuration, plugins, permissions and tool execution, so one
database, one auth store, one toolchain and one token are shared by
construction.

The image is the boundary: at run time it expects a read-only root filesystem,
all capabilities dropped, `no-new-privileges`, and only the mounted project
directories and its home directory writable. Nothing personal is baked in.

## What is in the image

- `opencode`, from the versioned npm tarball, verified against that version's
  `dist.integrity`.
- `mise`, from its release asset, verified against `SHASUMS256.txt`.
- `gh`, with the real binary at `/usr/local/libexec/opencode/gh-real` and a
  wrapper at `/usr/local/libexec/opencode/bin/gh` that injects the token from
  `$OPENCODE_GITHUB_TOKEN_FILE` on every call. That directory is first on
  `PATH`, ahead of the mise shims, so a `gh` installed with mise cannot shadow
  it and leave `gh` unauthenticated.
- `git` credential helper at
  `/usr/local/libexec/opencode/git-credential-github`, which reads the same file,
  wired up by the system config at `/etc/gitconfig`. That config also rewrites
  `git@github.com:` to HTTPS, so pushes work with no ssh key in the container.
- `node` and `@agentmemory/mcp`, because the shared opencode config runs
  `agentmemory-mcp`.
- `sqlite3`, and the `docker` CLI with the compose plugin but **no daemon**.
  `docker compose config` validates a compose file; anything that needs an
  engine fails by design.
- `/usr/local/share/opencode/rules/container.md`, the instructions for an agent
  running here.

## First start

The convenience toolchain is installed on first start by `mise-seed`, in the
background, into `/app` (the persistent home). It is declared in `tools.txt`:
`python`, `uv`, `jq`, `ripgrep`, `shellcheck`, `hadolint`. It writes
`/app/.mise-seeded` only when every tool installed, so a failed seed retries on
the next start; `/app/log/mise-seed.log` has the detail. Set
`OPENCODE_SKIP_SEED=1` to bypass it.

## Environment

| Variable | Meaning |
|---|---|
| `OPENCODE_GITHUB_TOKEN_FILE` | File holding a GitHub App installation token, refreshed by the host |
| `OPENCODE_SERVER_PASSWORD` | Password the server requires from clients. Set it explicitly: without it the server generates a random one per start. Clients authenticate with HTTP Basic, user `opencode`. |
| `OPENCODE_CONFIG_CONTENT` | Extra opencode config merged over the disk config (used for the rules glob) |
| `OPENCODE_SKIP_SEED` | `1` skips the first-start toolchain seed |

## Mounts the image expects

| Host | Container | Mode |
|---|---|---|
| state directory | `/app` | rw — session database, auth, mise toolchains, caches |
| opencode config | `/app/.config/opencode` | ro |
| project directories | top-level paths, for example `/awfulwoman` | rw |
| token directory | `/run/opencode` | ro |

`HOME`, the XDG directories and mise are all under `/app`. The primary project
mount is also the working directory, so a new session starts there.

## Run it

```bash
docker run --rm -p 127.0.0.1:4096:4096 \
  --workdir /awfulwoman \
  -v "$PWD/state:/app" \
  -v "$HOME/.config/opencode:/app/.config/opencode:ro" \
  -v "$HOME/Code/awfulwoman:/awfulwoman" \
  -v "$PWD/secrets:/run/opencode:ro" \
  -e OPENCODE_GITHUB_TOKEN_FILE=/run/opencode/gh-token \
  -e OPENCODE_SERVER_PASSWORD \
  ghcr.io/awfulwoman/opencode-server:latest \
  serve --hostname 0.0.0.0 --port 4096
```

## Build and test

```bash
docker build -t opencode-server:local .
docker run --rm -e OPENCODE_SKIP_SEED=1 -v "$PWD/tests:/tests:ro" \
  --entrypoint /bin/bash opencode-server:local /tests/smoke.sh
```

CI runs hadolint, the smoke tests, an API check and the first-start seed, and
publishes multi-arch (`linux/amd64`, `linux/arm64`) on `main` and tags. Pull
requests build and test but do not push.

## Tags

`latest` on `main`, `X.Y.Z` and `X.Y` from tags, and `sha-<short>`. The
deployment pins a version tag and Renovate raises the bump.
