#!/usr/bin/env bash
set -uo pipefail
here=$(dirname "$(realpath "$0")")
lic="/mnt/c/Users/steve/AppData/Local/Uno Platform"
source /mnt/x/src/studio.live/scripts/generate-uno-studio-api-key.sh --licenses "$lic/licenses.bin" --user "$lic/user.json" >/dev/null
export UNO_STUDIO_API_KEY
bash "$here/run.sh" "$here/t2.py" -e UNO_STUDIO_API_KEY -v "$HOME/spike/QaApp:/qaapp:ro" -v "$here/evidence:/out" \
  -e DOCKER_SANDBOX_IMAGE=openswe-studiolive-test -e DOCKER_SANDBOX_ENV=UNO_STUDIO_API_KEY -e "DOCKER_SANDBOX_RUN_ARGS=--shm-size=2g -v openswe-nuget-test:/home/developer/.nuget/packages" \
  2>&1 | grep -v "Pydantic V1\|pydantic.v1"
