#!/usr/bin/env bash
# Transparent proxy sidecar: run in the jenkins-slave pod, next to the dind
# daemon (same network namespace), with the NET_ADMIN capability.
#
# Redirects TCP 80/443 that leaves the docker networks (docker build RUN steps,
# docker run containers, buildx builders) for a public address to
# transparent-proxy.py, which sends it on through HTTP(S)_PROXY. Tools that
# ignore the proxy variables (corepack, yarn 2+, node fetch, ...) then go
# through the proxy too. Private addresses and the proxy itself are not touched.
set -euo pipefail

PORT="${TRANSPARENT_PROXY_PORT:-3129}"
export TRANSPARENT_PROXY_PORT="$PORT"
CHAIN=EEA_TRANSPARENT_PROXY
INTERFACES=(docker0 'br-+')
# Not redirected: private, loopback, link-local, CGNAT, multicast and reserved ranges.
SKIP_CIDRS=(0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16
            172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4)

log() { echo "$(date +%Y-%m-%dT%H:%M:%S) transparent-proxy: $*" >&2; }

if [ -z "${HTTPS_PROXY:-${https_proxy:-${HTTP_PROXY:-${http_proxy:-}}}}" ]; then
  log "no HTTP_PROXY/HTTPS_PROXY set, transparent proxy disabled"
  exec sleep infinity
fi

# Use the iptables backend dockerd uses (the dind image picks nft or legacy);
# wait for dockerd to create its DOCKER nat chain.
IPT=""
for _ in $(seq 1 120); do
  for candidate in iptables-nft iptables-legacy; do
    if "$candidate" -t nat -S DOCKER >/dev/null 2>&1; then
      IPT="$candidate"
      break 2
    fi
  done
  sleep 1
done
if [ -z "$IPT" ]; then
  IPT=iptables
  log "dockerd nat rules not found after 120s, using default $IPT"
fi

remove_rules() {
  local ifc
  for ifc in "${INTERFACES[@]}"; do
    while "$IPT" -t nat -D PREROUTING -i "$ifc" -j "$CHAIN" 2>/dev/null; do :; done
  done
  "$IPT" -t nat -F "$CHAIN" 2>/dev/null || true
  "$IPT" -t nat -X "$CHAIN" 2>/dev/null || true
}

add_rules() {
  local cidr ifc
  "$IPT" -t nat -N "$CHAIN"
  for cidr in "${SKIP_CIDRS[@]}"; do
    "$IPT" -t nat -A "$CHAIN" -d "$cidr" -j RETURN
  done
  "$IPT" -t nat -A "$CHAIN" -p tcp -m multiport --dports 80,443 -j REDIRECT --to-ports "$PORT"
  for ifc in "${INTERFACES[@]}"; do
    "$IPT" -t nat -I PREROUTING 1 -i "$ifc" -j "$CHAIN"
  done
}

remove_rules

python3 -I /transparent-proxy.py &
child=$!
trap 'remove_rules; kill "$child" 2>/dev/null; wait "$child" 2>/dev/null; exit 0' TERM INT

# Only redirect once the forwarder is listening.
for _ in $(seq 1 30); do
  if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
    break
  fi
  kill -0 "$child" 2>/dev/null || { log "forwarder exited"; exit 1; }
  sleep 1
done

add_rules
log "redirecting tcp 80,443 from ${INTERFACES[*]} to :$PORT ($IPT)"

set +e
wait "$child"
status=$?
remove_rules
log "forwarder exited with $status"
exit "$status"
