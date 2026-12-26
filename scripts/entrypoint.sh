#!/bin/sh
set -eu

# Bring up WireGuard tunnels mounted at /etc/wireguard/ (no-op when none mounted).
if [ -x /usr/local/bin/wg-up.sh ]; then
    /usr/local/bin/wg-up.sh || true
fi

# Wire GITHUB_TOKEN as HTTPS credential helper for git pull/push.
if [ -n "${GITHUB_TOKEN:-}" ]; then
    git config --global credential.helper store
    printf 'https://x-access-token:%s@github.com\n' "$GITHUB_TOKEN" > "$HOME/.git-credentials"
    chmod 600 "$HOME/.git-credentials"
fi

# Assemble Claude Code config from claude.d drop-ins (baked defaults
# plus any overrides mounted at /etc/claude-code/claude.d.local).
if command -v claude-config-builder >/dev/null 2>&1; then
    claude-config-builder apply
fi

# Restore the Antigravity CLI sign-in from AGY_CREDENTIALS (produced once
# by `agy-credentials export`). A bad value only costs the agy sign-in.
if [ -n "${AGY_CREDENTIALS:-}" ] && command -v agy-credentials >/dev/null 2>&1; then
    agy-credentials import || echo "entrypoint: could not restore AGY_CREDENTIALS; sign in with 'agy login --no-browser'" >&2
fi

exec "$@"
