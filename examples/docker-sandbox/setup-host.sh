#!/usr/bin/env bash
# Sets up an Ubuntu machine to run Open SWE unattended under `langgraph dev`, with
# SANDBOX_TYPE=docker sandboxes on its own Docker Engine. Safe to re-run.
#
#   export GH_TOKEN=$(gh auth token)   # reads the Open SWE and sandbox repositories; never stored
#   sudo --preserve-env=GH_TOKEN OPENSWE_REPO=https://github.com/<owner>/<repo> OPENSWE_REF=<branch> \
#     bash setup-host.sh
#
# With no GitHub App, the service user's own `gh` login is Open SWE's GitHub identity, and
# nothing needs to reach this machine from outside. Only with GitHub or Slack apps sending
# webhooks, add NGROK_DOMAIN=<name>.ngrok-free.dev, or put your own tunnel in front of
# port 2024 that passes only /webhooks/* (see examples/ngrok/webhooks-only.yml).
#
# The server listens on loopback only. OPENSWE_URL=http://<name>:2024 serves it to the LAN
# at that address instead; anyone who reaches /auth/dev-login acts on GitHub as the gh login.
# Behind a reverse proxy, set OPENSWE_URL to the proxy's address and OPENSWE_ALLOW_FROM to
# the proxy's IP, so nothing else can reach port 2024 around the proxy's login.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
: "${GH_TOKEN:?export GH_TOKEN and pass --preserve-env=GH_TOKEN to sudo}"
: "${OPENSWE_REPO:?set OPENSWE_REPO to the Open SWE repository to run}"
OPENSWE_REF=${OPENSWE_REF:-main}
OPENSWE_URL=${OPENSWE_URL:-}
LISTEN_HOST=127.0.0.1
[ -z "$OPENSWE_URL" ] || LISTEN_HOST=0.0.0.0
OPENSWE_ALLOW_FROM=${OPENSWE_ALLOW_FROM:-}
SERVICE_USER=${SERVICE_USER:-openswe}
SANDBOX_IMAGE=${SANDBOX_IMAGE:-openswe-studiolive}
SANDBOX_REPO=${SANDBOX_REPO:-unoplatform/studio.live}
SUBNET=${SANDBOX_SUBNET:-172.30.0.0/24}
HOME_DIR=/opt/$SERVICE_USER
APP=$HOME_DIR/open-swe
NETWORK=openswe-sandbox
BRIDGE=br-openswe

step() { printf '\n== %s\n' "$*"; }
as_service() {
  sudo -u "$SERVICE_USER" -H \
    --preserve-env=GH_TOKEN,GIT_CONFIG_COUNT,GIT_CONFIG_KEY_0,GIT_CONFIG_VALUE_0,REPO,TAG \
    bash -c "cd ~ && $1"
}

step "Disk"
root_dev=$(findmnt -no SOURCE /)
if vg=$(lvs --noheadings -o vg_name "$root_dev" 2>/dev/null | xargs) && [ -n "$vg" ]; then
  free=$(vgs --noheadings --nosuffix --units g -o vg_free "$vg" | xargs)
  df -h /
  if [ "${free%%.*}" -ge 1 ]; then
    read -rp "Volume group $vg has ${free}G unallocated. Grow / into all of it? [y/N] " answer || true
    if [ "${answer:-}" = y ]; then lvextend -r -l +100%FREE "$root_dev"; fi
  fi
fi

step "Packages"
apt-get update -q
apt-get install -y -q docker.io docker-buildx docker-compose-v2 git gh curl xz-utils ca-certificates build-essential
systemctl enable --now docker

step "Service user $SERVICE_USER"
id "$SERVICE_USER" >/dev/null 2>&1 ||
  useradd --system --create-home --home-dir "$HOME_DIR" --shell /bin/bash "$SERVICE_USER"
# Docker access is root on this machine; this user holds the server's secrets anyway.
usermod -aG docker "$SERVICE_USER"
[ -x "$HOME_DIR/.local/bin/uv" ] || as_service 'curl -LsSf https://astral.sh/uv/install.sh | sh'

step "Open SWE at $APP ($OPENSWE_REF)"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.https://github.com/.extraheader
GIT_CONFIG_VALUE_0="Authorization: Basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64 -w0)"
export GIT_CONFIG_VALUE_0
if [ -d "$APP/.git" ]; then
  # Never `git clean` here: .langgraph_api holds every thread's state.
  # From $OPENSWE_REPO, not origin, so a local clone or bundle can be deployed.
  as_service "git -C '$APP' fetch -q '$OPENSWE_REPO' '$OPENSWE_REF' && git -C '$APP' checkout -q -B '$OPENSWE_REF' FETCH_HEAD"
else
  as_service "git clone -q --branch '$OPENSWE_REF' '$OPENSWE_REPO' '$APP'"
fi
as_service "cd '$APP' && ~/.local/bin/uv sync -q"

step "Dashboard"
# The Node version the deployment image builds the dashboard with (langgraph.json).
node_version=24.20.0
case $(uname -m) in x86_64) node_arch=x64 ;; aarch64) node_arch=arm64 ;; *) echo "unsupported arch" >&2; exit 1 ;; esac
node_dir=$HOME_DIR/.local/node-v$node_version
[ -x "$node_dir/bin/node" ] ||
  as_service "mkdir -p '$node_dir' && curl -fsSL https://nodejs.org/dist/v$node_version/node-v$node_version-linux-$node_arch.tar.xz | tar -xJ -C '$node_dir' --strip-components=1"
as_service "cd '$APP' && export PATH='$node_dir/bin':\$PATH COREPACK_ENABLE_DOWNLOAD_PROMPT=0 &&
  corepack pnpm install --frozen-lockfile --filter open-swe-dashboard... &&
  corepack pnpm --filter open-swe-dashboard run build"
# A failed prerender still exits 0, leaving a build the server won't serve.
[ -f "$APP/ui/.output/public/_shell.html" ] || { echo "dashboard build has no _shell.html" >&2; exit 1; }
if [ ! -e "$APP/.env" ]; then
  cpus=$(( $(nproc) / 2 ))
  mem=$(( $(free -g | awk '/^Mem:/ {print $2}') * 2 / 5 ))
  install -m 600 -o "$SERVICE_USER" -g "$SERVICE_USER" /dev/stdin "$APP/.env" <<EOF
# Fill in the rest from docs/DEVELOPMENT.md, step 5. With no GitHub App settings,
# langgraph dev acts on GitHub as $SERVICE_USER's gh login, so add no GH_TOKEN here.
SANDBOX_TYPE="docker"
DOCKER_SANDBOX_IMAGE="$SANDBOX_IMAGE"
DOCKER_SANDBOX_ENV="UNO_STUDIO_API_KEY,AZURE_DEVOPS_EXT_PAT"
DOCKER_SANDBOX_RUN_ARGS="--network=$NETWORK --cpus=$cpus --memory=${mem}g --pids-limit=4096 -v openswe-nuget:/home/developer/.nuget/packages"
UNO_STUDIO_API_KEY=""
# A read-only Azure DevOps PAT, as studio.live's dev container uses: \`az devops\` reads it.
AZURE_DEVOPS_EXT_PAT=""
EOF
fi
env_set() {
  if grep -q "^$1=" "$APP/.env"; then
    sed -i "s|^$1=.*|$1=\"$2\"|" "$APP/.env"
  else
    echo "$1=\"$2\"" >>"$APP/.env"
  fi
}
env_unset() { ! grep -qE "^$1=[\"']?[^\"'[:space:]]" "$APP/.env"; }
# Generated once and never replaced: a new key would leave every stored token unreadable.
env_unset TOKEN_ENCRYPTION_KEY && env_set TOKEN_ENCRYPTION_KEY "$(openssl rand -base64 32 | tr '+/' '-_')"
env_unset DASHBOARD_JWT_SECRET && env_set DASHBOARD_JWT_SECRET "$(openssl rand -hex 32)"
# The person running this signs in and administers the dashboard; empty, nobody can.
login=$(gh api user -q .login)
env_unset ALLOWED_GITHUB_USERS && env_set ALLOWED_GITHUB_USERS "$login"
env_unset CONFIGURED_ADMINS && env_set CONFIGURED_ADMINS "$login"
if [ -n "$OPENSWE_URL" ]; then
  # Browsers elsewhere reach the dashboard and its API at this address, not localhost.
  env_set DASHBOARD_BASE_URL "$OPENSWE_URL"
  env_set DASHBOARD_API_BASE_URL "$OPENSWE_URL"
fi

step "Uno Platform skills"
# The skills of the latest unoplatform/studio release, offered to every run; a
# repository's own copy of one still wins. Each run of this script updates them.
studio_tag=$(gh api repos/unoplatform/studio/releases/latest -q .tag_name)
[[ $studio_tag =~ ^[A-Za-z0-9._-]+$ ]] || { echo "unexpected studio release tag: $studio_tag" >&2; exit 1; }
skills_dir=$HOME_DIR/uno-skills
as_service "rm -rf '$skills_dir.new' && mkdir '$skills_dir.new' &&
  curl -fsSL https://codeload.github.com/unoplatform/studio/tar.gz/refs/tags/$studio_tag |
    tar -xz --strip-components=2 -C '$skills_dir.new' --wildcards --no-wildcards-match-slash '*/skills/uno-*' &&
  rm -rf '$skills_dir' && mv '$skills_dir.new' '$skills_dir'"
env_set EXTRA_SKILLS_DIR "$skills_dir"
echo "unoplatform/studio $studio_tag: $(ls "$skills_dir" | tr '\n' ' ')"

step "Sandbox network and firewall"
docker network inspect "$NETWORK" >/dev/null 2>&1 ||
  docker network create --subnet "$SUBNET" -o com.docker.network.bridge.name="$BRIDGE" "$NETWORK"
# Not `install /dev/stdin`: Ubuntu 26.04's uutils install fails when the target exists.
cat >/usr/local/sbin/openswe-sandbox-firewall <<EOF
#!/bin/sh
# Sandboxes reach the internet, never this machine, each other, or private networks.
# INPUT covers this machine's own services on any of its addresses; DOCKER-USER covers
# forwarded traffic. Docker's resolver looks names up from the host side, so DNS still works.
set -e
iptables -nL DOCKER-USER >/dev/null || { echo "no DOCKER-USER chain: is Docker using iptables?" >&2; exit 1; }
rule() { iptables -C "\$@" 2>/dev/null || iptables -I "\$@"; }
rule INPUT -i $BRIDGE -j DROP
${OPENSWE_ALLOW_FROM:+rule INPUT -p tcp --dport 2024 ! -i lo ! -s $OPENSWE_ALLOW_FROM -j DROP}
for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10; do
  rule DOCKER-USER -i $BRIDGE -d "\$net" -j DROP
done
EOF
chmod 755 /usr/local/sbin/openswe-sandbox-firewall
cat >/etc/systemd/system/openswe-sandbox-firewall.service <<EOF
[Unit]
Description=Firewall rules for Open SWE sandboxes
After=docker.service
PartOf=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/openswe-sandbox-firewall

[Install]
WantedBy=docker.service
EOF

step "Nightly sandbox cleanup"
cat >/usr/local/sbin/openswe-sandbox-cleanup <<'EOF'
#!/bin/sh
# Stops every sandbox, killing any command still running in one; the next command
# restarts it. Removes sandboxes created (not idle) over a week ago, losing their
# uncommitted work, and images a rebuild superseded.
docker ps -q --filter label=openswe.sandbox=1 | xargs -r docker stop
docker container prune -f --filter label=openswe.sandbox=1 --filter until=168h
docker image prune -f
EOF
chmod 755 /usr/local/sbin/openswe-sandbox-cleanup
cat >/etc/systemd/system/openswe-sandbox-cleanup.service <<EOF
[Unit]
Description=Stop and prune Open SWE sandboxes
Requires=docker.service
After=docker.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/openswe-sandbox-cleanup
EOF
cat >/etc/systemd/system/openswe-sandbox-cleanup.timer <<EOF
[Unit]
Description=Nightly Open SWE sandbox cleanup

[Timer]
OnCalendar=*-*-* 04:00
Persistent=true

[Install]
WantedBy=timers.target
EOF

step "Server service"
cat >/etc/systemd/system/openswe.service <<EOF
[Unit]
Description=Open SWE (langgraph dev)
Wants=network-online.target
After=network-online.target docker.service openswe-sandbox-firewall.service
Requires=docker.service openswe-sandbox-firewall.service

[Service]
User=$SERVICE_USER
WorkingDirectory=$APP
ExecStartPre=/usr/bin/docker compose up -d --wait postgres
ExecStart=$HOME_DIR/.local/bin/uv run langgraph dev --no-browser --no-reload --host $LISTEN_HOST --port 2024 --n-jobs-per-worker 10
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

if [ -n "${NGROK_DOMAIN:-}" ]; then
  step "ngrok tunnel"
  domain=${NGROK_DOMAIN#https://}
  domain=${domain%/}
  if ! command -v ngrok >/dev/null; then
    install -d /etc/apt/keyrings
    curl -fsSL https://ngrok-agent.s3.amazonaws.com/ngrok.asc -o /etc/apt/keyrings/ngrok.asc
    echo "deb [signed-by=/etc/apt/keyrings/ngrok.asc] https://ngrok-agent.s3.amazonaws.com bookworm main" \
      >/etc/apt/sources.list.d/ngrok.list
    apt-get update -q
    apt-get install -y -q ngrok
  fi
  cat >/etc/systemd/system/openswe-tunnel.service <<EOF
[Unit]
Description=ngrok tunnel for Open SWE webhooks
Wants=network-online.target
After=network-online.target openswe.service

[Service]
User=$SERVICE_USER
ExecStart=/usr/bin/ngrok http 2024 --url https://$domain --traffic-policy-file $APP/examples/ngrok/webhooks-only.yml --log stdout
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
fi

systemctl daemon-reload
systemctl enable --now openswe-sandbox-firewall.service openswe-sandbox-cleanup.timer
# Apply rules added since the service last ran; restarting it would also restart openswe.
/usr/local/sbin/openswe-sandbox-firewall
systemctl enable openswe.service
if [ -n "${NGROK_DOMAIN:-}" ]; then systemctl enable openswe-tunnel.service; fi

step "Sandbox image $SANDBOX_IMAGE"
if docker image inspect "$SANDBOX_IMAGE" >/dev/null 2>&1; then
  echo "present; rebuild with: sudo -u $SERVICE_USER -H --preserve-env=GH_TOKEN bash $APP/examples/docker-sandbox/build-image.sh"
else
  export REPO=$SANDBOX_REPO TAG=$SANDBOX_IMAGE
  as_service "bash '$APP/examples/docker-sandbox/build-image.sh'"
fi

step "Checking the sandbox firewall"
gateway=${SUBNET%.*}.1
lan_ip=$(ip -4 route get 1.1.1.1 | awk '{for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1)}')
lan_gw=$(ip -4 route show default | awk '{print $3; exit}')
docker run --rm --network "$NETWORK" --entrypoint bash "$SANDBOX_IMAGE" -c "
  ok=1
  getent hosts github.com >/dev/null || { echo 'FAIL: DNS'; ok=0; }
  curl -fsS -o /dev/null --max-time 10 https://github.com || { echo 'FAIL: https to github.com'; ok=0; }
  for target in $lan_ip:22 $lan_ip:2024 $gateway:22 $gateway:2024 $lan_gw:80 $lan_gw:53; do
    if timeout 3 bash -c \"</dev/tcp/\${target%:*}/\${target#*:}\" 2>/dev/null; then
      echo \"FAIL: reached \$target\"; ok=0
    fi
  done
  [ \$ok = 1 ] && echo 'sandbox reaches the internet, not this machine or the LAN'
  [ \$ok = 1 ]"

sign_in="$OPENSWE_URL/auth/dev-login"
[ -n "$OPENSWE_URL" ] ||
  sign_in="ssh -L 2024:127.0.0.1:2024 <you>@$(hostname), then http://localhost:2024/auth/dev-login"
cat <<EOF

Done. Next:
  1. Fill in $APP/.env (docs/DEVELOPMENT.md, step 5), including UNO_STUDIO_API_KEY.
  2. sudo -u $SERVICE_USER -H gh auth login -s project   (Open SWE's GitHub identity)
  3. sudo -u $SERVICE_USER -H ngrok config add-authtoken <token>   (only with NGROK_DOMAIN)
  4. sudo systemctl start openswe${NGROK_DOMAIN:+ openswe-tunnel}
  5. journalctl -fu openswe
  6. Sign in to the dashboard as that gh login: $sign_in
Update later: re-run this script, then sudo systemctl restart openswe.
EOF
