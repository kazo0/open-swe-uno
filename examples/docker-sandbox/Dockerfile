# Sandbox image for SANDBOX_TYPE=docker, layered on a repository's own dev container.
#
#   docker build -t studiolive-dev ../studio.live/.devcontainer
#   GH_TOKEN=$(gh auth token) docker build -t openswe-studiolive \
#     --build-arg REPO=unoplatform/studio.live --secret id=gh_token,env=GH_TOKEN \
#     examples/docker-sandbox
#
# Rebuild it on a schedule: the preloaded checkout is what repository skills load
# from, and the agent fetches on top of it.
ARG BASE=studiolive-dev
FROM ${BASE}

ARG SANDBOX_USER=developer
USER root
RUN mkdir -p /workspace && chown "${SANDBOX_USER}" /workspace
USER ${SANDBOX_USER}

# Drives the app on Skia desktop (the bundled uno-desktop-qa skill).
RUN dotnet tool install --global Uno.DevServer
ENV PATH="${PATH}:/home/${SANDBOX_USER}/.dotnet/tools"

WORKDIR /workspace
ARG REPO=
RUN --mount=type=secret,id=gh_token,uid=1000 \
    if [ -n "${REPO}" ]; then \
      basic=$(printf 'x-access-token:%s' "$(cat /run/secrets/gh_token)" | base64 -w0) && \
      git -c http.https://github.com/.extraheader="Authorization: Basic ${basic}" \
        clone "https://github.com/${REPO}.git" "/workspace/${REPO#*/}"; \
    fi
