ARG INSTALL_CLAUDE=true
ARG INSTALL_AGY=true

FROM debian:latest AS base

ENV DEBIAN_FRONTEND=noninteractive

# Locale
RUN apt-get update \
 && apt-get install -y --no-install-recommends locales \
 && sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen \
 && locale-gen \
 && apt-get clean && rm -rf /var/lib/apt/lists/*

ENV LANG=en_US.UTF-8
ENV LC_ALL=en_US.UTF-8

# Timezone
ENV TZ=UTC
RUN ln -sf /usr/share/zoneinfo/UTC /etc/localtime \
 && echo "UTC" > /etc/timezone

# Packages
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      vim \
      tmux \
      netcat-openbsd \
      curl \
      nmap \
      socat \
      iproute2 \
      dnsutils \
      iputils-ping \
      less \
      file \
      jq \
      ripgrep \
      reuse \
      python3 python3-pip python3-venv \
      sudo \
      procps \
      git \
      gettext-base \
      openssh-client \
      wireguard-tools \
      bubblewrap \
      openresolv \
 && apt-get clean && rm -rf /var/lib/apt/lists/*

# Ops tooling (SOPS + age) — single static binaries from upstream
# releases. Pinned versions; bump in tandem when refreshing the image.
# Defaults track infrastructure/Dockerfile.sops so a workspace and
# the controller agree on tool versions.
ARG SOPS_VERSION=3.12.2
ARG AGE_VERSION=1.3.1

RUN set -eux; \
    arch=$(dpkg --print-architecture); \
    case "$arch" in \
      amd64) sops_arch=amd64 ;; \
      arm64) sops_arch=arm64 ;; \
      *) echo "unsupported arch: $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /usr/local/bin/sops \
      "https://github.com/getsops/sops/releases/download/v${SOPS_VERSION}/sops-v${SOPS_VERSION}.linux.${sops_arch}"; \
    chmod 0755 /usr/local/bin/sops

RUN set -eux; \
    arch=$(dpkg --print-architecture); \
    case "$arch" in \
      amd64) age_arch=amd64 ;; \
      arm64) age_arch=arm64 ;; \
      *) echo "unsupported arch: $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/age.tgz \
      "https://github.com/FiloSottile/age/releases/download/v${AGE_VERSION}/age-v${AGE_VERSION}-linux-${age_arch}.tar.gz"; \
    tar -xzf /tmp/age.tgz -C /tmp; \
    install -m 0755 /tmp/age/age        /usr/local/bin/age; \
    install -m 0755 /tmp/age/age-keygen /usr/local/bin/age-keygen; \
    rm -rf /tmp/age /tmp/age.tgz

# User
RUN useradd -m -s /bin/bash dev \
 && echo "dev ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/dev \
 && chmod 0440 /etc/sudoers.d/dev

# WireGuard bring-up helper + entrypoint.
COPY --chmod=0755 scripts/wg-up.sh      /usr/local/bin/wg-up.sh
COPY --chmod=0755 scripts/entrypoint.sh /usr/local/bin/entrypoint.sh

# Dotfiles
COPY dotfiles/ /home/dev/
RUN chown -R dev:dev /home/dev/

WORKDIR /mnt
USER dev

# Make user-local CLIs (~/.local/bin: claude, agy) available via PATH,
# including non-interactive `docker run/exec … claude|agy`.
ENV PATH="/home/dev/.local/bin:${PATH}"

# --- Optional: Claude Code (INSTALL_CLAUDE=true|false, default true) ---
FROM base AS with-claude-false
FROM base AS with-claude-0
FROM base AS with-claude-true

USER root

# claude.d fragments + config builder (root-owned, applied at entrypoint).
COPY claude.d/ /etc/claude-code/claude.d/
COPY --chmod=0755 scripts/claude-config-builder /usr/local/bin/claude-config-builder

# claude.d shell hooks (aliases, env) for every interactive bash.
RUN printf '%s\n' 'command -v claude-config-builder >/dev/null 2>&1 && eval "$(claude-config-builder shellenv)"' >> /etc/bash.bashrc

USER dev

# Install the latest Claude Code via its native installer, which resolves
# the version from the `latest` release channel. Adding that channel's
# version file invalidates the build cache below whenever a new release
# ships, so every build installs the latest Claude Code without pinning.
ADD --chown=dev:dev https://downloads.claude.ai/claude-code-releases/latest /tmp/claude-latest
RUN curl -fsSL https://claude.ai/install.sh | bash \
 && test -x /home/dev/.local/bin/claude \
 && rm -f /tmp/claude-latest

FROM with-claude-true AS with-claude-1
FROM with-claude-${INSTALL_CLAUDE} AS after-claude

# --- Optional: Antigravity CLI (INSTALL_AGY=true|false, default true) ---
FROM after-claude AS with-agy-false
FROM after-claude AS with-agy-0
FROM after-claude AS with-agy-true

USER root
COPY --chmod=0755 scripts/agy-credentials /usr/local/bin/agy-credentials
RUN printf '%s\n' "alias agy='agy --dangerously-skip-permissions'" >> /etc/bash.bashrc
USER dev

# Install the latest Antigravity CLI (agy) via its native installer
# (~/.local/bin/agy). The installer resolves the version from the release
# manifest of agy's auto-updater; adding that manifest invalidates the build
# cache below whenever a new release appears, so every build ships the
# latest agy without pinning. ~/.gemini is pre-created private so a volume
# mounted there inherits owner and mode, which agy checks for its token
# directories. Default settings.json pins model to Gemini Neon (XHigh),
# colorScheme to "terminal", toolPermission to "always-proceed", disables
# feedback surveys, and pre-trusts /mnt; cache/onboarding.json marks
# first-run onboarding complete so agy skips the color scheme wizard and
# uses the terminal default. Enable Telemetry has no settings.json key
# and is stored with the account.
ARG TARGETARCH
ADD --chown=dev:dev https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_${TARGETARCH}.json /tmp/agy-manifest.json
RUN curl -fsSL https://antigravity.google/cli/install.sh | bash \
 && test -x /home/dev/.local/bin/agy \
 && rm -f /tmp/agy-manifest.json \
 && install -d -m 0700 /home/dev/.gemini /home/dev/.gemini/antigravity-cli /home/dev/.gemini/antigravity-cli/cache \
 && jq -n '{model: "Gemini Neon (XHigh)", colorScheme: "terminal", toolPermission: "always-proceed", showFeedbackSurvey: false, trustedWorkspaces: ["/mnt"]}' \
      > /home/dev/.gemini/antigravity-cli/settings.json \
 && jq -n '{onboardingComplete: true, consumerOnboardingComplete: true, enterpriseOnboardingComplete: true}' \
      > /home/dev/.gemini/antigravity-cli/cache/onboarding.json \
 && chmod 0600 /home/dev/.gemini/antigravity-cli/settings.json /home/dev/.gemini/antigravity-cli/cache/onboarding.json

# No keyring daemon in the container: agy keeps its sign-in in token
# files, which the entrypoint restores from $AGY_CREDENTIALS.
ENV AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1

FROM with-agy-true AS with-agy-1
FROM with-agy-${INSTALL_AGY}

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["bash"]
