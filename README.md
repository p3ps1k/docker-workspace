# docker-workspace

Docker image for generic dev work environments — a bootstrap repo with pre-installed Claude Code (`claude`) and [Antigravity CLI](https://antigravity.google/docs/cli/reference/) (`agy`). Both CLIs are installed at build time and stay idle until launched by the user.

## Image (`workspace`)

Debian with `en_US.UTF-8` locale, UTC timezone, and common tools:

vim, tmux, netcat-openbsd, curl, nmap, socat, iproute2, dnsutils, iputils-ping, less, file, jq, ripgrep, reuse, python3, sudo, procps, git, gettext-base, openssh-client, wireguard-tools, bubblewrap, openresolv

Plus ops tooling (`sops`, `age`, `age-keygen`) for editing SOPS-encrypted vault files in mounted repos. Versions are pinned via build args (`SOPS_VERSION`, `AGE_VERSION`) — override at build time when bumping. Defaults track `infrastructure/Dockerfile.sops` in the infrastructure repo.

Runs as user `dev` (passwordless sudo) with working directory `/mnt`.

- **Claude Code (`claude`)**: Configuration is assembled at container start by `claude-config-builder` from drop-in fragments in `claude.d/`: theme and onboarding-skip into `~/.claude.json`, model/effort/permissions into `~/.claude/settings.json`, MCP servers with runtime-expanded tokens. An interactive `claude` alias appends `$CLAUDE_ARGS` for session flags; operator overrides mount at `/etc/claude-code/claude.d.local`.
- **Antigravity CLI (`agy`)**: Pre-seeded `~/.gemini/antigravity-cli/settings.json` sets `"model": "Gemini Neon (XHigh)"`, `"colorScheme": "terminal"`, `"toolPermission": "always-proceed"`, `"showFeedbackSurvey": false`, and `"trustedWorkspaces": ["/mnt"]`. Interactive shells also alias `agy` to `agy --dangerously-skip-permissions`.

## Build

```sh
docker build -t workspace .
```

Both `claude` and `agy` are installed by default and can be omitted individually via build arguments (`true`/`1` or `false`/`0`):

```sh
# Without Antigravity CLI
docker build --build-arg INSTALL_AGY=false -t workspace .

# Without Claude Code
docker build --build-arg INSTALL_CLAUDE=false -t workspace .

# Minimal workspace without either CLI
docker build --build-arg INSTALL_CLAUDE=false --build-arg INSTALL_AGY=false -t workspace .
```

Every build with an agent CLI enabled ships its latest release without pinned versions.
The build fetches the release channel file each official installer resolves (Claude Code's `latest` version, agy's auto-updater manifest) and reruns that installer whenever a new release is out; unchanged releases keep the build cache, and disabled stages are skipped entirely by BuildKit.
This relies on BuildKit (the default builder) for `TARGETARCH` and conditional stages.

## Usage

```sh
docker run -it \
  -e CLAUDE_CODE_OAUTH_TOKEN="$CLAUDE_CODE_OAUTH_TOKEN" \
  -e GITHUB_TOKEN="$GITHUB_TOKEN" \
  -e GHCR_TOKEN="$GHCR_TOKEN" \
  -e AGY_CREDENTIALS="$AGY_CREDENTIALS" \
  -e GIT_USER_NAME="$(git config --global user.name)" \
  -e GIT_USER_EMAIL="$(git config --global user.email)" \
  -v "$HOME/.ssh:/home/dev/.ssh:ro" \
  -v "$(pwd)":/mnt \
  workspace
```

Then run `claude` or `agy` inside the container (or just use the shell directly).

### Environment variables

| Variable | Purpose | Token type |
|---|---|---|
| `CLAUDE_CODE_OAUTH_TOKEN` | Authenticates Claude Code. | — |
| `GITHUB_TOKEN` | `git` HTTPS pull/push (credential helper) **and** the hosted GitHub MCP server (`https://api.githubcopilot.com/mcp`) via `Authorization: Bearer`. | **Fine-grained PAT** with repo content r/w on the repos you need. |
| `AGY_CREDENTIALS` | Restores the Antigravity CLI (`agy`) sign-in at container start. agy reads no token from the environment, so this is its token files as one base64 line, produced once by `agy-credentials export` (see [macOS: tokens in the Keychain](#macos-tokens-in-the-keychain)). | Google account sign-in via `agy login --no-browser`. |
| `GHCR_TOKEN` | GHCR auth for `oras`, `helm pull oci://ghcr.io/...`, future `docker login ghcr.io` etc. Just exported as env — no active wiring inside the container yet. | **Classic PAT** with `read:packages` (+ `write:packages` to push). GHCR doesn't accept fine-grained PATs. |
| `GIT_USER_NAME`, `GIT_USER_EMAIL` | Convenience pair. The `dev` shell rc derives `GIT_AUTHOR_*` and `GIT_COMMITTER_*` from these and seeds `git config --global user.name/user.email`. | — |
| `GIT_AUTHOR_NAME` / `GIT_AUTHOR_EMAIL` / `GIT_COMMITTER_NAME` / `GIT_COMMITTER_EMAIL` | Optional, for split author/committer identities. When set, override the values derived from `GIT_USER_*`. | — |

The optional `-v ~/.ssh:/home/dev/.ssh:ro` mount lets you push/pull via SSH-based git remotes using existing host keys.

### macOS: tokens in the Keychain

Store each token once in the login Keychain and read it back on every `docker run`.
`-a` (account) and `-s` (service) are free-form labels; keep them identical between `add-generic-password` and `find-generic-password`.
Passing `-w "$(pbpaste)"` reads the secret from the clipboard, which keeps it out of the shell history and avoids the length limitation of `security`'s interactive prompt (which cuts off long tokens such as Claude Code's OAuth token).

```sh
# Claude Code: create a long-lived OAuth token (sign-in URL in the terminal), copy it, then store it.
docker run -it --rm workspace claude setup-token
security add-generic-password -U -a "$USER" -s claude -w "$(pbpaste)"

# GitHub: copy a fine-grained PAT, then store it.
security add-generic-password -U -a "$USER" -s github -w "$(pbpaste)"
```

The Antigravity CLI needs a one-time sign-in inside a container.
A throwaway volume keeps that sign-in for a second container, which exports it straight into the Keychain without passing through the clipboard or a file on the Mac:

```sh
# Prints a sign-in URL; open it on the Mac and paste the authorization code back.
docker run -it --rm -v agy-login:/home/dev/.gemini workspace agy login --no-browser

security add-generic-password -U -a "$USER" -s antigravity \
  -w "$(docker run --rm -v agy-login:/home/dev/.gemini --entrypoint agy-credentials workspace export)"
docker volume rm agy-login
```

Then start workspaces with the stored tokens:

```sh
docker run -it --rm \
  -e GIT_USER_NAME="$(git config --global user.name)" \
  -e GIT_USER_EMAIL="$(git config --global user.email)" \
  -e CLAUDE_CODE_OAUTH_TOKEN="$(security find-generic-password -a "$USER" -s claude -w)" \
  -e GITHUB_TOKEN="$(security find-generic-password -a "$USER" -s github -w)" \
  -e AGY_CREDENTIALS="$(security find-generic-password -a "$USER" -s antigravity -w)" \
  -v "$(pwd):/mnt" -w /mnt \
  workspace
```

agy refreshes its access token inside the container and the refresh is discarded with `--rm`; the next start refreshes again from the stored sign-in.
When agy asks to sign in again (e.g. after the sign-in was revoked), repeat the Antigravity step above.

`workspace` seeds `~/.gemini/antigravity-cli/settings.json` with `"model": "Gemini Neon (XHigh)"`, `"colorScheme": "terminal"`, `"toolPermission": "always-proceed"`, `"showFeedbackSurvey": false`, and `"trustedWorkspaces": ["/mnt"]`, marks first-run onboarding complete in `~/.gemini/antigravity-cli/cache/onboarding.json` (skipping the color scheme prompt), and defines `alias agy='agy --dangerously-skip-permissions'` in `/etc/bash.bashrc`.
Telemetry cannot be disabled via `settings.json`: **Enable Telemetry** in `/config` is stored with your Google account (and is always off for business accounts), so turn it off once in `/config` after signing in.

### WireGuard

The image ships `wireguard-tools`. At container start, every `*.conf` under `/etc/wireguard/` is brought up via `wg-quick`; failures are logged but non-fatal, and re-running the entrypoint skips interfaces already up.

```sh
docker run -it \
  --cap-add=NET_ADMIN \
  -v /path/to/wg-configs:/etc/wireguard:ro \
  -v "$(pwd)":/mnt \
  workspace
```

Requirements and knobs:

- **Host kernel must support WireGuard.** Linux ≥ 5.6 has it built in; on older kernels run `modprobe wireguard` on the host. The container does not load kernel modules.
- `--cap-add=NET_ADMIN` is required for `ip link add ... type wireguard`.
- `--sysctl net.ipv4.conf.all.src_valid_mark=1` is sometimes needed when the host default-route policy differs from the tunnel's `AllowedIPs`.
- `-e WG_AUTOSTART=0` skips bring-up entirely (also accepts `false`, `no`, `off`).

## claude.d — configuration fragments

Claude Code configuration lives in an ordered drop-in tree assembled by `scripts/claude-config-builder` — once at container start (`claude-config-builder apply`, run by the entrypoint) and per interactive shell (`eval "$(claude-config-builder shellenv)"` in `/etc/bash.bashrc`).

Entries process in `LC_ALL=C` order by basename, unioned across the search path (`CLAUDE_CONFIG_PATH`, default `/etc/claude-code/claude.d:/etc/claude-code/claude.d.local`). On a basename collision the later directory wins, so a mounted override replaces the baked fragment of the same name.

| Entry | Goes to |
|---|---|
| `NNNN-name.json` (flat file) | merged into `~/.claude.json` (default target) |
| `NNNN-name.json.tpl` (flat file) | `envsubst` first, then merged into `~/.claude.json` |
| `[NNNN-]claude.json/` (directory) | its `*.json[.tpl]` children merged into `~/.claude.json` |
| `[NNNN-]settings.json/` (directory) | its `*.json[.tpl]` children merged into `~/.claude/settings.json` |
| `NNNN-name.sh` (hook) | sourced; branches on `$CLAUDE_CONFIG_PHASE` (`apply` at start \| `shellenv` per shell) |

JSON merge is a recursive object merge (`jq '.[0] * .[1]'`); **arrays are replaced**, not concatenated — don't split an array across fragments. Targets are seeded from their existing files, so re-running is idempotent and preserves edits made on top. Claude Code reads `model`, `effortLevel`, `permissions`, `env`, `hooks` only from `~/.claude/settings.json`, and `theme`, `hasCompletedOnboarding`, `mcpServers` from `~/.claude.json` — put each key in a fragment targeting the file Claude actually reads it from.

Shipped fragments:

- `0010-claude.json/onboarding.json` — theme, onboarding-skip
- `0010-settings.json/defaults.json` — default model, effort, permissions
- `0040-github-mcp.json` — GitHub MCP via the hosted endpoint (`api.githubcopilot.com/mcp`). The header value is `"Bearer ${GITHUB_TOKEN}"` *literally* — Claude Code expands `${…}` references in `mcpServers.*.{command,args,env,url,headers}` at read time, so the token never persists in `~/.claude.json`.
- `0050-claude-args.sh` — interactive `claude` alias appending `$CLAUDE_ARGS` (session flags; model/effort come from settings.json)

**Overrides:** mount a fragment directory read-only at `/etc/claude-code/claude.d.local` (e.g. from a sibling infrastructure repo):

```sh
docker run -it \
  -v /path/to/claude.d:/etc/claude-code/claude.d.local:ro \
  ... \
  workspace
```

Flat fragments from the previous single-target layout keep working (they merge into `~/.claude.json`); mount override *directories* at `claude.d.local` instead of injecting files into the baked `claude.d/`.

**File extension matters:** `.json` is merged as-is (good for MCP configs — Claude expands `${…}` natively). `.json.tpl` is processed through `envsubst` at assembly time (use when the consumer doesn't do its own expansion).

The full contract is documented in [`claude.d/README.md`](claude.d/README.md).

## Structure

```
Dockerfile         Workspace image (Debian + ops tools + Claude Code + Antigravity CLI)
claude.d/          Claude Code config fragments (assembled at startup + per shell)
scripts/           claude-config-builder, agy-credentials, wg-up.sh, entrypoint.sh
dotfiles/          Dotfiles copied into /home/dev/
```
