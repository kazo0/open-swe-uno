#!/usr/bin/env bash
here=$(dirname "$(realpath "$0")")
bash "$here/run.sh" "$here/t3.py" -e DOCKER_SANDBOX_IMAGE=openswe-studiolive 2>&1 | grep -v "Pydantic V1\|pydantic.v1"
