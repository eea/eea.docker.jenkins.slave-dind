#!/usr/bin/env bash
# Sourced by docker-entrypoint-dind.sh.
#
# HTTP_PROXY / HTTPS_PROXY / NO_PROXY in the environment are only read by
# programs that look for them (curl, git, pip, npm, dockerd, ...). This script
# hands the same proxy to the tools that do not:
#
#   - docker CLI  -> "proxies" in config.json; the CLI then passes the proxy as
#                    build args to `docker build` RUN steps and as env vars to
#                    `docker run` / `docker create` containers
#   - maven       -> <proxies> in settings.xml
#   - JVM         -> JAVA_TOOL_OPTIONS (swarm agent, Jenkins tool installers,
#                    sonar-scanner, maven plugins, tests)
#   - yarn 2+     -> YARN_HTTP_PROXY / YARN_HTTPS_PROXY
#
# Nothing is done when no proxy is set.

PROXY_HTTP="${HTTP_PROXY:-$http_proxy}"
PROXY_HTTPS="${HTTPS_PROXY:-${https_proxy:-$PROXY_HTTP}}"
PROXY_NO="${NO_PROXY:-$no_proxy}"

# Directories whose .docker/config.json and .m2/settings.xml are used at runtime:
# /root (entrypoint), /var/jenkins_home/worker (root's home once the base
# entrypoint runs usermod, RUN_AS_ROOT=yes) and /var/jenkins_home (jenkins user).
PROXY_HOMES="${PROXY_HOMES:-/root /var/jenkins_home/worker /var/jenkins_home}"

# print "host port" from a proxy URL such as http://user:pass@proxy.example.com:3128/
proxy_host_port() {
  local url="${1#*://}"
  url="${url##*@}"
  url="${url%%/*}"
  local host="${url%:*}" port="${url##*:}"
  if [ "$host" = "$url" ] || [ -z "$port" ]; then
    host="$url"
    case "$1" in https://*) port=443 ;; *) port=80 ;; esac
  fi
  echo "$host $port"
}

# proxy URL without credentials, for logging
proxy_redact() {
  local url="$1" scheme=""
  case "$url" in *://*) scheme="${url%%://*}://"; url="${url#*://}" ;; esac
  echo "$scheme${url##*@}"
}

# user:password from a proxy URL, empty when there are none
proxy_userinfo() {
  local url="${1#*://}"
  url="${url%%/*}"
  case "$url" in *@*) echo "${url%@*}" ;; esac
}

# XML-escape $1
xml_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

# NO_PROXY (comma separated, .domain / *.domain / host / IP / CIDR) to the
# Java and Maven format (pipe separated, *.domain wildcards, no CIDR support)
java_non_proxy_hosts() {
  local entry out=""
  local IFS=','
  for entry in $1; do
    entry="${entry// /}"
    [ -z "$entry" ] && continue
    case "$entry" in
      */*) continue ;;                               # CIDR: not supported by Java
      \*.*) out="$out|$entry" ;;
      .*) out="$out|*$entry" ;;
      *[a-zA-Z]*.*) out="$out|$entry|*.$entry" ;;    # domain: itself and subdomains
      *) out="$out|$entry" ;;                        # short name or IP
    esac
  done
  echo "${out#|}"
}

proxy_docker_config() {
  local dir file tmp
  for dir in $PROXY_HOMES; do
    [ -d "$dir" ] || continue
    file="$dir/.docker/config.json"
    mkdir -p "$dir/.docker"
    [ -s "$file" ] || echo '{}' > "$file"
    tmp="$(mktemp)"
    if jq --arg http "$PROXY_HTTP" --arg https "$PROXY_HTTPS" --arg no "$PROXY_NO" \
        '.proxies.default = ({httpProxy: $http, httpsProxy: $https, noProxy: $no} | with_entries(select(.value != "")))' \
        "$file" > "$tmp"; then
      cat "$tmp" > "$file"
    else
      echo "WARNING: could not add proxies to $file"
    fi
    rm -f "$tmp"
    if [ "$dir" != "/root" ]; then
      chown -R jenkins:jenkins "$dir/.docker"
    fi
  done
}

# <proxies> block for maven settings.xml, on stdout
proxy_maven_xml() {
  local non_proxy="$1" proto url host port userinfo credentials
  echo "  <proxies>"
  for proto in http https; do
    if [ "$proto" = "http" ]; then url="$PROXY_HTTP"; else url="$PROXY_HTTPS"; fi
    [ -z "$url" ] && continue
    read -r host port <<< "$(proxy_host_port "$url")"
    userinfo="$(proxy_userinfo "$url")"
    credentials=""
    if [ -n "$userinfo" ]; then
      credentials="
      <username>$(xml_escape "${userinfo%%:*}")</username>
      <password>$(xml_escape "${userinfo#*:}")</password>"
    fi
    cat <<EOF
    <proxy>
      <id>${proto}-proxy</id>
      <active>true</active>
      <protocol>${proto}</protocol>
      <host>${host}</host>
      <port>${port}</port>${credentials}
      <nonProxyHosts>${non_proxy}</nonProxyHosts>
    </proxy>
EOF
  done
  echo "  </proxies>"
}

proxy_java_opts() {
  local non_proxy="$1" host port opts=""
  if [ -n "$PROXY_HTTP" ]; then
    read -r host port <<< "$(proxy_host_port "$PROXY_HTTP")"
    opts="$opts -Dhttp.proxyHost=$host -Dhttp.proxyPort=$port"
  fi
  if [ -n "$PROXY_HTTPS" ]; then
    read -r host port <<< "$(proxy_host_port "$PROXY_HTTPS")"
    opts="$opts -Dhttps.proxyHost=$host -Dhttps.proxyPort=$port"
  fi
  if [ -n "$non_proxy" ]; then
    opts="$opts -Dhttp.nonProxyHosts=$non_proxy"
  fi
  echo "${opts# }"
}

if [ -n "$PROXY_HTTP" ] || [ -n "$PROXY_HTTPS" ]; then
  PROXY_JAVA_NON_PROXY="$(java_non_proxy_hosts "$PROXY_NO")"
  echo "Configuring proxy: http=$(proxy_redact "$PROXY_HTTP") https=$(proxy_redact "$PROXY_HTTPS") no_proxy=$PROXY_NO"

  proxy_docker_config

  # consumed by docker-entrypoint-dind.sh when rendering settings.xml
  MAVEN_PROXIES_XML="$(proxy_maven_xml "$PROXY_JAVA_NON_PROXY")"

  JAVA_TOOL_OPTIONS="$(proxy_java_opts "$PROXY_JAVA_NON_PROXY") ${JAVA_TOOL_OPTIONS:-}"
  export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS% }"

  [ -n "$PROXY_HTTP" ] && export YARN_HTTP_PROXY="$PROXY_HTTP"
  [ -n "$PROXY_HTTPS" ] && export YARN_HTTPS_PROXY="$PROXY_HTTPS"

  # buildx docker-container builders run their own buildkitd, which does not use
  # the docker daemon proxy: pass it explicitly (CSV-quoted, NO_PROXY has commas)
  BUILDX_PROXY_OPTS=()
  [ -n "$PROXY_HTTP" ] && BUILDX_PROXY_OPTS+=(--driver-opt "\"env.http_proxy=$PROXY_HTTP\"")
  [ -n "$PROXY_HTTPS" ] && BUILDX_PROXY_OPTS+=(--driver-opt "\"env.https_proxy=$PROXY_HTTPS\"")
  [ -n "$PROXY_NO" ] && BUILDX_PROXY_OPTS+=(--driver-opt "\"env.no_proxy=$PROXY_NO\"")
else
  MAVEN_PROXIES_XML=""
  BUILDX_PROXY_OPTS=()
fi
