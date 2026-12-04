# Sandbox image for SANDBOX_TYPE=docker, layered on a repository's own dev container.
# build-image.sh builds both; rebuild on a schedule, since the preloaded checkout is
# what repository skills load from and the agent fetches on top of it.
ARG BASE=studiolive-dev
FROM ${BASE}

ARG SANDBOX_USER=developer
USER root
RUN mkdir -p /workspace && chown "${SANDBOX_USER}" /workspace
USER ${SANDBOX_USER}

# Drives the app on Skia desktop (the bundled uno-desktop-qa skill).
RUN dotnet tool install --global Uno.DevServer
ENV PATH="${PATH}:/home/${SANDBOX_USER}/.dotnet/tools"
# A NuGet cache volume mounted here takes this directory's owner.
RUN mkdir -p "/home/${SANDBOX_USER}/.nuget/packages"

WORKDIR /workspace
ARG REPO=
# Changes with the repository's head, so a rebuild fetches it again.
ARG REVISION=
RUN --mount=type=secret,id=gh_token,uid=1000 \
    if [ -n "${REPO}" ]; then \
      basic=$(printf 'x-access-token:%s' "$(cat /run/secrets/gh_token)" | base64 -w0) && \
      GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.https://github.com/.extraheader \
      GIT_CONFIG_VALUE_0="Authorization: Basic ${basic}" \
        git clone "https://github.com/${REPO}.git" "/workspace/${REPO#*/}"; \
    fi
