#!/usr/bin/env bash

if [ -e /var/run/docker.sock ]; then
  setfacl -m u:1000:rw /var/run/docker.sock
fi

#make sure jenkins has access in worker
chown -v jenkins:jenkins /var/jenkins_home/worker

if [ -d  /var/jenkins_home/worker/workspace ]; then
  #clean up workspace, delete files older than 1day
  find /var/jenkins_home/worker/workspace -maxdepth 1 -mindepth 1 -type d -mtime +1 -exec  rm -rf {} \; &
  find /var/jenkins_home/worker/workspace -maxdepth 1  -type d -mtime -1 -exec  chown -v jenkins:jenkins  {} \;
  find /var/jenkins_home/worker/workspace -maxdepth 1 -mindepth 1 -type d -mtime -0.2 -exec  chown -R jenkins:jenkins  {} \; &
fi

# the docker daemon (dind sidecar) may still be starting
for i in $(seq 1 60); do
  docker info >/dev/null 2>&1 && break
  sleep 1
done

if [ -n "$DOCKERHUB_USER" ] && [ -n "$DOCKERHUB_PASS" ]; then
  echo "$DOCKERHUB_PASS" | docker login -u "$DOCKERHUB_USER" --password-stdin
  mkdir -p /var/jenkins_home/worker/.docker
  cp /root/.docker/config.json /var/jenkins_home/worker/.docker/config.json
  chown -R jenkins:jenkins /var/jenkins_home/worker/.docker
fi

# proxy for docker build/run, java, yarn and buildx; must run after docker login,
# which rewrites config.json. Sets MAVEN_PROXIES_XML and BUILDX_PROXY_OPTS.
. /proxy-setup.sh

# render a maven settings.xml: $1 template, $2 destination
# docker.io credentials are filled in when set, the docker.io <server> is dropped otherwise;
# the github <server> stays: maven reads JENKINS_USER / JENKINS_PASS from the env when it runs
render_maven_settings() {
  mkdir -p "$(dirname "$2")"
  MAVEN_PROXIES_XML="$MAVEN_PROXIES_XML" python3 -I - "$1" "$2" <<'EOF'
import os, re, sys
from xml.sax.saxutils import escape
tpl = open(sys.argv[1]).read()
user, password = os.environ.get('DOCKERHUB_USER', ''), os.environ.get('DOCKERHUB_PASS', '')
if user and password:
    tpl = tpl.replace('{{ DOCKERHUB_USER }}', escape(user)).replace('{{ DOCKERHUB_PASS }}', escape(password))
else:
    tpl = re.sub(r'\n\s*<server>\s*<id>docker\.io</id>.*?</server>', '', tpl, flags=re.S)
tpl = tpl.replace('  <!-- PROXIES -->', os.environ.get('MAVEN_PROXIES_XML', ''))
with open(sys.argv[2], 'w') as f:
    f.write(tpl)
EOF
  chmod 600 "$2"
}

# full EEA settings (github profile and server, docker.io server) in /root/.m2
render_maven_settings /tmp/settings.xml.j2 /root/.m2/settings.xml

# proxy only settings in the homes used by the build steps: root's home is
# /var/jenkins_home/worker once docker-entrypoint.sh runs, jenkins' is /var/jenkins_home
if [ -n "$MAVEN_PROXIES_XML" ]; then
  for dir in /var/jenkins_home/worker /var/jenkins_home; do
    render_maven_settings /tmp/settings-proxy.xml.j2 "$dir/.m2/settings.xml"
    chown -R jenkins:jenkins "$dir/.m2"
  done
fi

# arm64 emulation (QEMU in binfmt_misc) so multi-arch builds can run arm64 RUN steps.
# Kernel-wide on the host, kept until it reboots (which restarts this pod); idempotent.
# Runs on the privileged dind daemon. On failure the agent still starts: only arm64 builds fail.
if ! timeout 300 docker run --privileged --rm "$BINFMT_IMAGE" --install arm64 >/dev/null; then
  echo "WARNING: could not register arm64 emulation with $BINFMT_IMAGE, arm64 builds will fail" >&2
fi

# create builder if does not exist
if ! docker buildx inspect multiarch-builder >/dev/null 2>&1; then
  docker buildx create --name multiarch-builder --driver docker-container "${BUILDX_PROXY_OPTS[@]}"
fi

exec /docker-entrypoint.sh "$@"
