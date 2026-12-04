#!/usr/bin/env bash
# Test harness env: a python3.14 container with the repo, the host docker CLI and socket.
set -euo pipefail
docker volume create openswe-test-venv >/dev/null
docker run --rm -v /mnt/x/src/open-swe-pre-mda:/src:ro -v openswe-test-venv:/venv \
  -e UV_PROJECT_ENVIRONMENT=/venv -e UV_LINK_MODE=copy -w /src \
  ghcr.io/astral-sh/uv:python3.14-bookworm sh -c 'uv sync --frozen --no-install-project -q 2>&1 | tail -5; /venv/bin/python -c "import deepagents; print(\"deps ok\")"'
