#!/usr/bin/env bash
# Builds a sandbox image for SANDBOX_TYPE=docker: the repository's own dev container,
# then this directory's Dockerfile on top. GH_TOKEN must be able to read the repository;
# it reaches git and the build through the environment and a build secret only.
#
#   GH_TOKEN=... REPO=unoplatform/studio.live TAG=openswe-studiolive ./build-image.sh
set -euo pipefail
: "${GH_TOKEN:?set GH_TOKEN to a token that can read the repository}"
REPO=${REPO:-unoplatform/studio.live}
TAG=${TAG:-openswe-studiolive}
SRC=${SRC:-$HOME/sandbox-src/${REPO#*/}}
here=$(cd "$(dirname "$0")" && pwd)

export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.https://github.com/.extraheader
GIT_CONFIG_VALUE_0="Authorization: Basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64 -w0)"
export GIT_CONFIG_VALUE_0

if [ -d "$SRC/.git" ]; then
  [ -z "$(git -C "$SRC" status --porcelain)" ] || { echo "$SRC has local changes; not resetting it" >&2; exit 1; }
  git -C "$SRC" fetch --quiet origin
  git -C "$SRC" reset --quiet --hard origin/HEAD
else
  git clone --quiet "https://github.com/$REPO.git" "$SRC"
fi

base="${TAG}-base"
# devcontainer.json normally supplies TZ.
docker build --pull -t "$base" \
  --build-arg TZ="$(cat /etc/timezone 2>/dev/null || echo UTC)" \
  "$SRC/.devcontainer"
docker build -t "$TAG" \
  --build-arg BASE="$base" \
  --build-arg REPO="$REPO" \
  --build-arg REVISION="$(git -C "$SRC" rev-parse HEAD)" \
  --secret id=gh_token,env=GH_TOKEN \
  "$here"
docker image prune -f >/dev/null
echo "built $TAG at $(git -C "$SRC" rev-parse --short HEAD)"
