#!/usr/bin/env bash
# Runs in WSL. Applies setup-host.sh's firewall rules to a test network, probes, cleans up.
set -u
SETUP=$1; MODE=$2   # MODE=nodns strips the DNS exception
BRIDGE=br-openswe; NETWORK=openswe-sandbox; IMG=openswe-studiolive
body=$(awk '/openswe-sandbox-firewall <<EOF/{f=1;next} f&&/^EOF$/{exit} f' "$SETUP")
script=$(eval "cat <<EOF
$body
EOF")
[ "$MODE" = nodns ] && script=$(printf '%s\n' "$script" | sed '/^for proto/,/^done/d')
undo=$(printf '%s\n' "$script" | sed 's/^rule() .*/rule() { while iptables -C "$@" 2>\/dev\/null; do iptables -D "$@"; done; }/')
ipt() { docker run --rm -i --privileged --network host --user root --entrypoint sh $IMG -s; }

docker network create --subnet 172.30.0.0/24 -o com.docker.network.bridge.name=$BRIDGE $NETWORK >/dev/null
docker run -d --rm --name fw-listener --entrypoint python3 $IMG -m http.server 8765 >/dev/null
docker run -d --rm --name fw-peer --network $NETWORK --entrypoint python3 $IMG -m http.server 8767 >/dev/null
docker run -d --rm --name fw-hostlistener --network host --entrypoint python3 $IMG -m http.server 8766 >/dev/null
sleep 2
other=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' fw-listener)
peer=$(docker inspect -f '{{(index .NetworkSettings.Networks "openswe-sandbox").IPAddress}}' fw-peer)
host_ip=$(ip -4 addr show eth0 | awk '/inet /{print $2}' | cut -d/ -f1)
probe() { docker run --rm --network $NETWORK --entrypoint bash $IMG -c "
  getent hosts github.com >/dev/null && echo 'dns ok' || echo 'dns FAILED'
  curl -fsS -o /dev/null --max-time 10 https://github.com && echo 'https ok' || echo 'https FAILED'
  for t in 192.168.1.142:22 $other:8765 $peer:8767 $host_ip:8766 172.30.0.1:8766 10.255.255.254:53; do
    timeout 3 bash -c \"</dev/tcp/\${t%:*}/\${t#*:}\" 2>/dev/null && echo \"reached \$t\" || echo \"blocked \$t\"
  done"; }
echo "--- control (no rules)"; probe
printf '%s\n' "$script" | ipt && echo "--- rules applied ($MODE)"
probe
echo "--- DOCKER-USER"; echo 'iptables -S DOCKER-USER; iptables -S INPUT | grep openswe' | ipt
printf '%s\n' "$undo" | ipt
docker rm -f fw-listener fw-peer fw-hostlistener >/dev/null; docker network rm $NETWORK >/dev/null
echo "--- after cleanup"; echo 'iptables -S DOCKER-USER; iptables -S INPUT | grep -c br-openswe' | ipt
