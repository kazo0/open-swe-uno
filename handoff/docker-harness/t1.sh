#!/usr/bin/env bash
set -uo pipefail
export GH_TEST_TOKEN=${GH_TEST_TOKEN:-$(gh auth token 2>/dev/null || true)}
[ -n "$GH_TEST_TOKEN" ] || echo "no gh token in WSL; skipping auth checks"
bash "$(dirname "$0")/run.sh" "$(dirname "$0")/t1.py" -e GH_TEST_TOKEN -e FOO_PASSED=yes -e FOO_SECRET=no \
  -e DOCKER_SANDBOX_ENV=FOO_PASSED \
  -e DOCKER_SANDBOX_IMAGE=vsc-studio.live-1014870d72710e877c3e9f6c23269b2e23d819b6db2b51b0bbaedaae553c32cf-uid 2>&1 | grep -v "Pydantic V1\|pydantic.v1"
