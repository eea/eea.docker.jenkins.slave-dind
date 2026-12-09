#!/usr/bin/env python3
"""Transparent forwarder to the HTTP proxy.

iptables (see transparent-proxy.sh) redirects TCP 80/443 from the docker networks
(docker build RUN steps, docker run containers) to this listener. Each connection
is sent on through the HTTP proxy, so tools that ignore HTTP(S)_PROXY still go
through it:

* TLS: the host name is read from the ClientHello (SNI, nothing is decrypted)
  and the proxy is asked for ``CONNECT host:port``.
* plain HTTP: the request is rewritten to proxy form (``GET http://host/path``)
  with ``Connection: close``, so every request on the connection is proxied.

Hosts matching NO_PROXY are connected to directly. Connections the proxy refuses
are logged; set TRANSPARENT_PROXY_LOG=all to log every connection.
"""
import asyncio
import base64
import ipaddress
import os
import socket
import struct
import sys
import time
import urllib.parse

SO_ORIGINAL_DST = 80
FIRST_DATA_TIMEOUT = 30
LISTEN_PORT = int(os.environ.get("TRANSPARENT_PROXY_PORT", "3129"))
LOG_ALL = os.environ.get("TRANSPARENT_PROXY_LOG", "") == "all"
HOP_BY_HOP = {b"connection", b"proxy-connection", b"keep-alive"}


def env(*names):
    for name in names:
        value = os.environ.get(name, "").strip()
        if value:
            return value
    return ""


def parse_proxy(url):
    if not url:
        return None
    parts = urllib.parse.urlsplit(url if "://" in url else "http://" + url)
    auth = None
    if parts.username is not None:
        userinfo = "%s:%s" % (urllib.parse.unquote(parts.username),
                              urllib.parse.unquote(parts.password or ""))
        auth = "Basic " + base64.b64encode(userinfo.encode()).decode()
    return parts.hostname, parts.port or 80, auth


HTTP_PROXY = parse_proxy(env("HTTP_PROXY", "http_proxy", "HTTPS_PROXY", "https_proxy"))
HTTPS_PROXY = parse_proxy(env("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy"))
NO_PROXY = [e.strip().lstrip("*").lstrip(".").lower()
            for e in env("NO_PROXY", "no_proxy").split(",") if e.strip()]


def log(message):
    print("%s transparent-proxy: %s" % (time.strftime("%Y-%m-%dT%H:%M:%S"), message),
          file=sys.stderr, flush=True)


def bypass(host):
    host = host.lower()
    for entry in NO_PROXY:
        if entry == "":
            if host == "*":
                return True
            continue
        if "/" in entry:
            try:
                if ipaddress.ip_address(host) in ipaddress.ip_network(entry, strict=False):
                    return True
            except ValueError:
                pass
            continue
        if host == entry or host.endswith("." + entry):
            return True
    return False


def original_dst(writer):
    sock = writer.get_extra_info("socket")
    data = sock.getsockopt(socket.SOL_IP, SO_ORIGINAL_DST, 16)
    port, raw = struct.unpack_from("!2xH4s", data)
    return socket.inet_ntoa(raw), port


def parse_sni(record):
    """Return the server name from a TLS record holding a ClientHello, or None."""
    try:
        hs = record[5:]
        if record[0] != 0x16 or hs[0] != 1:
            return None
        p = 4 + 2 + 32                                  # handshake header, version, random
        p += 1 + hs[p]                                  # session id
        p += 2 + int.from_bytes(hs[p:p + 2], "big")     # cipher suites
        p += 1 + hs[p]                                  # compression methods
        end = p + 2 + int.from_bytes(hs[p:p + 2], "big")
        p += 2
        while p + 4 <= end:
            ext_type = int.from_bytes(hs[p:p + 2], "big")
            ext_len = int.from_bytes(hs[p + 2:p + 4], "big")
            p += 4
            if ext_type == 0:                           # server_name
                q, ext_end = p + 2, p + ext_len
                while q + 3 <= ext_end:
                    name_len = int.from_bytes(hs[q + 1:q + 3], "big")
                    if hs[q] == 0:
                        return hs[q + 3:q + 3 + name_len].decode("ascii")
                    q += 3 + name_len
            p += ext_len
    except (IndexError, UnicodeDecodeError):
        pass
    return None


async def pipe(reader, writer):
    try:
        while True:
            data = await reader.read(65536)
            if not data:
                break
            writer.write(data)
            await writer.drain()
    except (ConnectionError, OSError):
        pass
    finally:
        try:
            if writer.can_write_eof():
                writer.write_eof()
        except (OSError, RuntimeError):
            pass


async def splice(c_reader, c_writer, u_reader, u_writer):
    try:
        await asyncio.gather(pipe(c_reader, u_writer), pipe(u_reader, c_writer))
    finally:
        for w in (u_writer, c_writer):
            w.close()


async def proxy_tunnel(proxy, host, port):
    """Open a CONNECT tunnel; return (reader, writer, status line)."""
    p_host, p_port, auth = proxy
    reader, writer = await asyncio.open_connection(p_host, p_port)
    target = "%s:%d" % (host, port)
    request = "CONNECT %s HTTP/1.1\r\nHost: %s\r\n" % (target, target)
    if auth:
        request += "Proxy-Authorization: %s\r\n" % auth
    writer.write((request + "\r\n").encode())
    await writer.drain()
    head = await reader.readuntil(b"\r\n\r\n")
    status = head.split(b"\r\n", 1)[0].decode("latin-1")
    return reader, writer, status


def rewrite_http(head, host, port):
    """Turn an origin-form request head into proxy form with Connection: close."""
    lines = head[:-4].split(b"\r\n")
    method, target, version = lines[0].split(b" ", 2)
    if target.startswith(b"/"):
        authority = host if port == 80 or ":" in host else "%s:%d" % (host, port)
        target = b"http://" + authority.encode() + target
    out = [b" ".join((method, target, version))]
    out += [line for line in lines[1:]
            if line.split(b":", 1)[0].strip().lower() not in HOP_BY_HOP]
    out.append(b"Connection: close")
    return b"\r\n".join(out) + b"\r\n\r\n"


def host_header(head):
    for line in head.split(b"\r\n")[1:]:
        name, _, value = line.partition(b":")
        if name.strip().lower() == b"host":
            return value.strip().decode("latin-1")
    return None


async def handle(c_reader, c_writer):
    peer = c_writer.get_extra_info("peername")[0]
    try:
        dst_ip, dst_port = original_dst(c_writer)
        first = await asyncio.wait_for(c_reader.readexactly(1), FIRST_DATA_TIMEOUT)
        if first == b"\x16":
            header = first + await c_reader.readexactly(4)
            body = await c_reader.readexactly(int.from_bytes(header[3:5], "big"))
            data = header + body
            host = parse_sni(data) or dst_ip
            kind = "tls"
        else:
            data = first + await asyncio.wait_for(
                c_reader.readuntil(b"\r\n\r\n"), FIRST_DATA_TIMEOUT)
            authority = host_header(data) or dst_ip
            host = authority.rsplit(":", 1)[0] if authority.count(":") == 1 else authority
            kind = "http"
    except (asyncio.IncompleteReadError, asyncio.LimitOverrunError,
            asyncio.TimeoutError, ConnectionError, OSError):
        c_writer.close()
        return

    where = "%s %s:%d (%s)" % (kind, host, dst_port, peer)
    try:
        if bypass(host) or bypass(dst_ip):
            u_reader, u_writer = await asyncio.open_connection(dst_ip, dst_port)
            if LOG_ALL:
                log("%s -> direct (NO_PROXY)" % where)
        elif kind == "tls":
            u_reader, u_writer, status = await proxy_tunnel(HTTPS_PROXY, host, dst_port)
            if " 200" not in status:
                log("%s -> REFUSED by proxy: %s" % (where, status))
                u_writer.close()
                c_writer.close()
                return
            if LOG_ALL:
                log("%s -> %s" % (where, status))
        else:
            p_host, p_port, auth = HTTP_PROXY
            u_reader, u_writer = await asyncio.open_connection(p_host, p_port)
            data = rewrite_http(data, authority, dst_port)
            if auth:
                data = data[:-2] + ("Proxy-Authorization: %s\r\n\r\n" % auth).encode()
            # Peek at the proxy's status line to log refusals, then relay it.
            u_writer.write(data)
            await u_writer.drain()
            status_line = await u_reader.readline()
            status = status_line.decode("latin-1").strip()
            if status.split(" ")[1:2] in (["403"], ["407"]):
                log("%s -> REFUSED by proxy: %s" % (where, status))
            elif LOG_ALL:
                log("%s -> %s" % (where, status))
            c_writer.write(status_line)
            data = b""
        u_writer.write(data)
        await u_writer.drain()
    except (asyncio.IncompleteReadError, asyncio.LimitOverrunError,
            ConnectionError, OSError, ValueError) as exc:
        log("%s -> ERROR %s: %s" % (where, type(exc).__name__, exc))
        c_writer.close()
        return
    await splice(c_reader, c_writer, u_reader, u_writer)


async def main():
    if not HTTPS_PROXY:
        log("no HTTP_PROXY/HTTPS_PROXY set, nothing to do")
        sys.exit(1)
    server = await asyncio.start_server(handle, "0.0.0.0", LISTEN_PORT, limit=1 << 16)
    log("listening on :%d, proxy %s:%d, NO_PROXY %s"
        % (LISTEN_PORT, HTTPS_PROXY[0], HTTPS_PROXY[1], ",".join(NO_PROXY) or "-"))
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
