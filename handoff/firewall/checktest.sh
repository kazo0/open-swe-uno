#!/usr/bin/env bash
# Runs setup-host.sh's closing firewall check against a test network, with and without the rules.
set -u
SETUP=$1
BRIDGE=br-openswe; NETWORK=openswe-sandbox; SANDBOX_IMAGE=openswe-studiolive; SUBNET=172.30.0.0/24
body=$(awk '/openswe-sandbox-firewall <<EOF/{f=1;next} f&&/^EOF$/{exit} f' "$SETUP")
script=$(eval "cat <<EOF
$body
EOF")
undo=$(printf '%s\n' "$script" | sed 's/^rule() .*/rule() { while iptables -C "$@" 2>\/dev\/null; do iptables -D "$@"; done; }/')
check=$(awk '/^step "Checking the sandbox firewall"/{f=1;next} f&&/^cat <<EOF/{exit} f' "$SETUP")
ipt() { docker run --rm -i --privileged --network host --user root --entrypoint sh $SANDBOX_IMAGE -s; }
docker network create --subnet $SUBNET -o com.docker.network.bridge.name=$BRIDGE $NETWORK >/dev/null
echo "--- without rules (must fail)"; (set -e; eval "$check"); echo "exit=$?"
printf '%s\n' "$script" | ipt
echo "--- with rules (must pass)"; (set -e; eval "$check"); echo "exit=$?"
printf '%s\n' "$undo" | ipt; docker network rm $NETWORK >/dev/null
echo 'iptables -S | grep -c br-openswe' | ipt
