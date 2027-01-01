"""Loopback-only HTTP fixture. Python is used by tests, never by the app."""
import http.server, sys, threading, time, pathlib, re
root = pathlib.Path(sys.argv[1])
data = bytes(range(256)) * 16384
(root / 'expected').write_bytes(data)
lock = threading.Lock()
attempts = {}
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        path = self.path.split('?')[0]
        with lock:
            attempts[path] = attempts.get(path,0)+1
            n = attempts[path]
        if path == '/retry' and n == 1: return self.send_error(503)
        if path == '/missing': return self.send_error(404)
        if path == '/redirect':
            self.send_response(302)
            self.send_header('Location','/slow')
            self.end_headers()
            return
        payload = data
        tag = '"fixture"'
        if path == '/change' and (root / 'new-version').exists():
            tag = '"replacement"'
            payload = data[::-1]
        if path == '/empty': payload = b''
        ran = re.fullmatch(r'bytes=(\d+)-(\d+)',self.headers.get('Range',''))
        if path in ['/stream','/unknown']: ran=None
        if ran and not payload:return self.send_error(416)
        if ran:
            a,b = map(int,ran.groups())
            self.send_response(206)
            self.send_header('Content-Range',f'bytes {a}-{b if path!="/bad" or b==0 else b-1}/{len(payload)}')
            payload = payload[a:b+1]
        else:
            self.send_response(200)
        if path != '/weak':self.send_header('ETag',tag)
        if path != '/unknown':self.send_header('Content-Length',str(len(payload)))
        self.end_headers()
        if path=='/stall' and len(payload)>1 and n == 2:time.sleep(22)
        if path=='/truncated' and len(payload)>1 and n == 2:payload=payload[:12345]
        try:
            for i in range(0,len(payload),16384):
                self.wfile.write(payload[i:i+16384])
                if path in ('/slow','/change'): time.sleep(.025)
        except (BrokenPipeError,ConnectionResetError):pass
class Server(http.server.ThreadingHTTPServer):request_queue_size=64
server = Server(('127.0.0.1',0), Handler)
(root/'port').write_text(str(server.server_port))
server.serve_forever()
