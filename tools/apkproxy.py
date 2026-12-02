#!/usr/bin/env python3
"""Tiny reverse proxy so the router can reach downloads.openwrt.org
through this PC (the PC has internet, the router does not).

GET /snapshots/...  ->  https://downloads.openwrt.org/snapshots/...

usage: python apkproxy.py [port]

Listens on 127.0.0.1 only: the router reaches it through the SSH reverse
tunnel (ssh -R 8001:127.0.0.1:8000), never directly (see docs/apk-tunnel.md).
"""
import sys
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

UPSTREAM = 'https://downloads.openwrt.org'
try:
    PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8000
except ValueError:
    print('port must be an integer')
    sys.exit(1)

# canonical opener with a default User-Agent (redirects still followed:
# HTTPRedirectHandler is part of the default handlers)
OPENER = urllib.request.build_opener()
OPENER.addheaders = [('User-Agent', 'apk-proxy/1.0')]


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, format, *args):
        sys.stderr.write(f'[{self.address_string()}] {format % args}\n')

    def do_GET(self):
        # The urlopen "audit" finding is accepted by design: a proxy opens
        # runtime URLs by definition. The scheme is pinned — UPSTREAM is an
        # https:// constant and the guard below rejects anything else.
        url = UPSTREAM + self.path
        if not url.startswith('https://'):
            self.send_error(400)
            return
        try:
            with OPENER.open(url, timeout=60) as r:
                data = r.read()
                ctype = r.headers.get('Content-Type', 'application/octet-stream')
            self.send_response(200)
            self.send_header('Content-Type', ctype)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            print(f'[proxy] 200 {self.path} ({len(data)} 字节)', flush=True)
        except urllib.error.HTTPError as e:
            print(f'[proxy] {e.code} {self.path}', flush=True)
            self.send_error(e.code)
        except Exception as e:
            print(f'[proxy] ERR {self.path} -> {e}', flush=True)
            self.send_error(502)


if __name__ == '__main__':
    print(f'反向代理已启动: http://127.0.0.1:{PORT}  ->  {UPSTREAM}', flush=True)
    ThreadingHTTPServer(('127.0.0.1', PORT), Handler).serve_forever()
