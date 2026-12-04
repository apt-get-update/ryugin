# /rest/stream: a 3-minute tone (FLAC); the rest: the mock Navidrome on 4534.
import http.server, urllib.request
tone = open('tone.flac', 'rb').read()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith('/rest/stream'):
            self.send_response(200); self.send_header('Content-Type', 'audio/flac'); self.send_header('Content-Length', str(len(tone))); self.end_headers(); self.wfile.write(tone); return
        try:
            r = urllib.request.urlopen('http://127.0.0.1:4534' + self.path)
            b = r.read(); self.send_response(r.status)
            for k, v in r.getheaders():
                if k.lower() not in ('transfer-encoding', 'content-length', 'connection'): self.send_header(k, v)
        except urllib.error.HTTPError as e:
            b = e.read(); self.send_response(e.code)
        self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(('127.0.0.1', 4533), H).serve_forever()
