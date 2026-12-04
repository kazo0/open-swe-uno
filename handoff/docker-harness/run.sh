#!/usr/bin/env bash
# run.sh <script.py> [extra docker args...]: run a python file against the repo with the host docker.
set -euo pipefail
script=$1; shift
docker run --rm -i -v /mnt/x/src/open-swe-pre-mda:/src:ro -v openswe-test-venv:/venv \
  -v /var/run/docker.sock:/var/run/docker.sock -v "$(command -v docker)":/usr/local/bin/docker:ro \
  -v "$(dirname "$(realpath "$script")")":/t:ro -e PYTHONPATH=/src -w /src "$@" \
  ghcr.io/astral-sh/uv:python3.14-bookworm /venv/bin/python /t/"$(basename "$script")"
