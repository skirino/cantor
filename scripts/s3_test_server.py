#!/usr/bin/env python3
"""A small S3-compatible server for tests (not for use outside them): path-style PUT/GET/HEAD on one
bucket, AWS Signature Version 4 verified (a wrong key or a tampered request is a 403), and
`If-None-Match: *` honoured (412 when the object exists). Objects live in memory; every request is
logged to stdout as "<METHOD> <key> <status>".

usage: s3_test_server.py <bucket> <access key> <secret key> [region]   (prints "listening <port>")
S3_TEST_LATENCY_MS=<n> delays every request by n milliseconds (to look like a remote bucket).
"""
import hashlib, hmac, os, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

bucket, access, secret = sys.argv[1:4]
region = sys.argv[4] if len(sys.argv) > 4 else "auto"
objects = {}


def sign(key, msg):
    return hmac.new(key, msg.encode(), hashlib.sha256).digest()


latency = float(os.environ.get("S3_TEST_LATENCY_MS", "0")) / 1000.0


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def setup(self):
        super().setup()
        if latency:
            time.sleep(latency)

    def log_message(self, *args):
        pass

    def verified(self, body):
        auth = self.headers.get("authorization", "")
        try:
            fields = dict(p.strip().split("=", 1) for p in auth[len("AWS4-HMAC-SHA256 "):].split(","))
            cred = fields["Credential"].split("/")
            names = fields["SignedHeaders"].split(";")
            got = fields["Signature"]
        except Exception:
            return False
        amz_date = self.headers.get("x-amz-date", "")
        if cred[0] != access or cred[1] != amz_date[:8] or cred[2] != region or cred[3:] != ["s3", "aws4_request"]:
            return False
        if self.headers.get("x-amz-content-sha256") != hashlib.sha256(body).hexdigest():
            return False
        canonical = "\n".join([
            self.command, self.path.split("?")[0], "",
            "".join("%s:%s\n" % (n, self.headers.get(n, "").strip()) for n in names),
            ";".join(names), hashlib.sha256(body).hexdigest()])
        scope = "/".join(cred[1:])
        to_sign = "\n".join(["AWS4-HMAC-SHA256", amz_date, scope, hashlib.sha256(canonical.encode()).hexdigest()])
        k = sign(("AWS4" + secret).encode(), cred[1])
        for part in (region, "s3", "aws4_request"):
            k = sign(k, part)
        want = hmac.new(k, to_sign.encode(), hashlib.sha256).hexdigest()
        return hmac.compare_digest(want, got)

    def reply(self, status, body=b""):
        key = self.path[len("/" + bucket + "/"):]
        print(self.command, key, status, flush=True)
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def handle_any(self):
        n = int(self.headers.get("content-length", "0"))
        body = self.rfile.read(n) if n else b""
        prefix = "/" + bucket + "/"
        if not self.verified(body):
            return self.reply(403, b"signature mismatch")
        if not self.path.startswith(prefix):
            return self.reply(404)
        key = self.path[len(prefix):]
        if self.command == "PUT":
            if self.headers.get("if-none-match") == "*" and key in objects:
                return self.reply(412)
            objects[key] = body
            return self.reply(200)
        if key not in objects:
            return self.reply(404)
        return self.reply(200, objects[key])

    do_GET = do_HEAD = do_PUT = handle_any


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print("listening", server.server_address[1], flush=True)
server.serve_forever()
