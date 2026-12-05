#!/usr/bin/env bash
# Updates a machine set up with setup-host.sh to this clone's checked-out branch, pushed
# or not, then restarts the server. Run it as yourself from the clone; it asks for sudo.
#
# This machine's setup-host.sh settings (OPENSWE_URL, OPENSWE_ALLOW_FROM, SERVICE_USER,
# SANDBOX_IMAGE, SANDBOX_REPO, SANDBOX_SUBNET, NGROK_DOMAIN) go in ~/.config/openswe/host.env,
# one VAR=value per line, so they stay out of the repository.
set -euo pipefail
[ "$(id -u)" != 0 ] || { echo "Run it as yourself, not with sudo: it uses your gh login and asks for sudo itself." >&2; exit 1; }

clone=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
ref=$(git -C "$clone" symbolic-ref --short -q HEAD) || { echo "Check out the branch to deploy in $clone." >&2; exit 1; }
config=${OPENSWE_HOST_ENV:-$HOME/.config/openswe/host.env}
settings=()
if [ -f "$config" ]; then
  # shellcheck disable=SC1090
  . "$config"
  for name in OPENSWE_URL OPENSWE_ALLOW_FROM SERVICE_USER SANDBOX_IMAGE SANDBOX_REPO SANDBOX_SUBNET NGROK_DOMAIN; do
    [ -z "${!name:-}" ] || settings+=("$name=${!name}")
  done
else
  echo "No $config: updating with setup-host.sh's defaults (server on loopback only)." >&2
fi

# Restarting the server kills every agent run in progress, and none resumes.
in_progress=$(python3 - <<'PY' || true
import json, urllib.request
api = "http://localhost:2024"
def get(path, body=None):
    request = urllib.request.Request(api + path, json.dumps(body).encode() if body else None,
                                     {"content-type": "application/json"})
    return json.load(urllib.request.urlopen(request, timeout=10))
# A killed run can leave its thread "busy", so look at the thread's latest run.
for thread in get("/threads/search", {"status": "busy", "limit": 100}):
    runs = get(f"/threads/{thread['thread_id']}/runs?limit=1")
    if runs and runs[0]["status"] in ("pending", "running"):
        print(f"  thread {thread['thread_id']} since {runs[0]['created_at'][:16]}")
PY
)
if [ -n "$in_progress" ]; then
  echo "Agent runs in progress; updating restarts the server and kills them:"
  echo "$in_progress"
  read -rp "Update anyway? [y/N] " answer
  [ "$answer" = y ] || exit 1
fi

[ -z "$(git -C "$clone" status --porcelain)" ] ||
  echo "Note: uncommitted changes in $clone aren't deployed; only commits are." >&2
sha=$(git -C "$clone" rev-parse HEAD)
unpushed=" (not pushed)"
[ -z "$(git -C "$clone" branch -r --contains "$sha")" ] || unpushed=
echo "Updating to $ref at ${sha:0:9}$unpushed"

# The service user can't read a clone in your home, so the branch goes over as a bundle.
bundle_dir=$(mktemp -d)
trap 'rm -rf "$bundle_dir"' EXIT
chmod 755 "$bundle_dir"
git -C "$clone" bundle create -q "$bundle_dir/open-swe.bundle" "$ref"
chmod 644 "$bundle_dir/open-swe.bundle"

export GH_TOKEN
GH_TOKEN=$(gh auth token)
sudo --preserve-env=GH_TOKEN \
  OPENSWE_REPO="$bundle_dir/open-swe.bundle" OPENSWE_REF="$ref" "${settings[@]}" \
  bash "$clone/examples/docker-sandbox/setup-host.sh"
sudo systemctl restart openswe
sleep 15
echo "openswe: $(systemctl is-active openswe)"
