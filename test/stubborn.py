# A test server that ignores a polite stop, to try the yellow warning sign.
# Run:  python3 test/stubborn.py
import http.server
import signal

signal.signal(signal.SIGTERM, signal.SIG_IGN)
print("Stubborn server on http://localhost:8007 (Control-C also works)")
try:
    http.server.HTTPServer(("127.0.0.1", 8007), http.server.SimpleHTTPRequestHandler).serve_forever()
except KeyboardInterrupt:
    pass
