# The machine an agent job runs on when the owner runs `pnpm runner`: GitHub's own runner image, with
# the commands the factory's scripts call that it lacks, and the firewall each runner starts behind.
# `latest`, because GitHub gives no job to a runner more than a few releases old.
FROM ghcr.io/actions/actions-runner:latest

USER root
RUN curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
  && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list \
  && apt-get update \
  && apt-get install -y --no-install-recommends gh python3 openssl bsdextrautils iptables \
  && rm -rf /var/lib/apt/lists/*
COPY firewall.sh /usr/local/bin/firewall
USER runner
