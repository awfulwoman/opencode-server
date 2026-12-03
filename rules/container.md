# Working in this container

You are an opencode **server** running in a container. Clients attach to you
over the network; the tools run here, not on the client.

Writable paths:

- The project directories, mounted read-write at top-level paths such as
  `/awfulwoman`. The composition decides which ones exist and where they are
  mounted; `ls /` shows them. All work goes in one of them.
- `/app` — your home: toolchains, caches and the session database. It persists
  across restarts.

Everything else is read-only, including your configuration under
`/app/.config/opencode`. You cannot change your own permissions or MCP servers,
and attempts fail. That is intended.

There is no `sudo`, no system package manager and no compiler. Network access is
unrestricted.

Permissions come from the shared configuration, so this is not a prompt-free
environment: anything configured to `ask` waits for a client. Denied rules
always refuse.

## What you have

`bash`, `git`, `curl`, `grep`, `sed`, `awk`, `find`, `xargs`, `tar`, `gzip`,
`xz`, `unzip`, `openssl`, `sqlite3`, `ps`, plus `opencode`, `mise`, `gh`,
`node`, `npm` and the `docker` CLI.

On first start mise installs `python`, `uv`, `jq`, `ripgrep`, `shellcheck` and
`hadolint` into `/app`, in the background. Check `/app/.mise-seeded`; if it is
absent, read `/app/log/mise-seed.log` before concluding a tool is missing.

`gh` and `git` authenticate with a short-lived token the host refreshes into a
file, and both read it on every invocation: there is nothing to log in to, so
`gh auth login` is never the answer. Do not print the token, copy it, or write
it to a file. GitHub SSH remotes are rewritten to HTTPS, so `git push` works
without a key. Commits carry the user's identity from `/app/.gitconfig`; leave
that file alone.

Issue and pull-request work goes through `gh` (`gh issue create`, `gh pr
create`). If `gh auth status` reports that you are not logged in, that is a
fault in this image rather than a step you can complete yourself: report it
instead of working around it.

## Docker

There is a Docker **client but no daemon**. `docker compose config` validates a
compose file; anything that needs an engine (`build`, `run`, `ps`, `logs`)
fails. Do not try to work around it.

- Application images are built and tested by GitHub Actions. Write the
  Dockerfile and workflow, push a branch, open a PR, then `gh run watch`.
  Iterate the daemonless steps (`uv`, `pytest`, `ruff`, `hadolint`) locally.
- Infra deploys and other privileged work go through Semaphore, using the
  gateway MCP tools (`gateway_workflows_run`, `gateway_pipeline_jobs`,
  `gateway_jobs_logs`). Do not attempt `ansible-playbook` here: it needs the
  vault, which is not mounted.

## Installing software

Use mise. It installs under `/app` and the tool is still there next session:

```bash
mise use -g node@22
mise use -g rg
mise use -g aqua:owner/repo    # when the registry default is not what you want
```

Prebuilt packages work: the node, python, ruby, go and rust toolchains, and the
`aqua:`, `ubi:` and `github:` backends. Anything that compiles from source
(`cargo:`, C, C++) fails, because there is no compiler — find a prebuilt
package instead of working around it.

Do not use `npm install -g` for tools: its prefix is not on `PATH`. mise is the
supported route.

## Practical notes

- Keep edits inside the mounted project directories and `/app`. Do not write
  anywhere else.
- The container has the memory and CPU limits the deployment gives it. A large
  build may be killed; report that rather than retrying blindly.
- Sessions live in this container's database, so they survive a restart. Work
  in flight does not: a command that is running when the container stops dies
  with it.
- If something you need is missing and mise cannot provide it, say so. Do not
  silently work around a missing dependency.
