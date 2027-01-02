#!/usr/bin/env python3
"""A small S3-compatible server for tests (not for use outside them): path-style PUT/GET/HEAD on one
bucket, AWS Signature Version 4 verified (a wrong key or a tampered request is a 403), and
`If-None-Match: *` honoured (412 when the object exists). Objects live in memory; every request is
logged to stdout as "<METHOD> <key> <status>". POST __test-* operations are unsigned local-test fault injection.

usage: s3_test_server.py <bucket> <access key> <secret key> [region]   (prints "listening <port>")
S3_TEST_CONTROL_BUCKET=<name> serves a second bucket; its keys are logged and held as "<name>:<key>".
S3_TEST_READER=<key>:<secret> is a second credential that may write to the first bucket only.
S3_TEST_SLOW_ENTRY_MS=<n> delays each PUT of an Action result by n milliseconds.
S3_TEST_LATENCY_MS=<n> delays every request by n milliseconds (to look like a remote bucket).
"""
import hashlib, hmac, os, socketserver, sys, time, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

bucket, access, secret = sys.argv[1:4]
region = sys.argv[4] if len(sys.argv) > 4 else "auto"
control = os.environ.get("S3_TEST_CONTROL_BUCKET")
reader = os.environ.get("S3_TEST_READER", "").partition(":")[::2]
objects = {}
modified = {}
busy = []
saved = {}
revoked = set()
# PUTs of keys with these prefixes are refused
denied = []
# [kind, number of requests still to fail]
fault = ["", 0]


def sign(key, msg):
    return hmac.new(key, msg.encode(), hashlib.sha256).digest()


latency = float(os.environ.get("S3_TEST_LATENCY_MS", "0")) / 1000.0
slow_entry = float(os.environ.get("S3_TEST_SLOW_ENTRY_MS", "0")) / 1000.0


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
        secrets = {access: secret}
        if reader[0]:
            secrets[reader[0]] = reader[1]
        if cred[0] not in secrets or cred[1] != amz_date[:8] or cred[2] != region or cred[3:] != ["s3", "aws4_request"]:
            return False
        if self.headers.get("x-amz-content-sha256") != hashlib.sha256(body).hexdigest():
            return False
        canonical = "\n".join([
            self.command, self.path.split("?")[0], self.path.partition("?")[2],
            "".join("%s:%s\n" % (n, self.headers.get(n, "").strip()) for n in names),
            ";".join(names), hashlib.sha256(body).hexdigest()])
        scope = "/".join(cred[1:])
        to_sign = "\n".join(["AWS4-HMAC-SHA256", amz_date, scope, hashlib.sha256(canonical.encode()).hexdigest()])
        k = sign(("AWS4" + secrets[cred[0]]).encode(), cred[1])
        for part in (region, "s3", "aws4_request"):
            k = sign(k, part)
        want = hmac.new(k, to_sign.encode(), hashlib.sha256).hexdigest()
        self.access = cred[0]
        return hmac.compare_digest(want, got)

    def key(self):
        if control and self.path.startswith("/" + control + "/"):
            return control + ":" + self.path[len(control) + 2:]
        return self.path[len("/" + bucket + "/"):]

    def reply(self, status, body=b""):
        key = self.key()
        print(self.command, key, status, flush=True)
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        if status == 200 and self.command in ("GET", "HEAD"):
            self.send_header("Last-Modified", self.date_time_string(modified.get(key, time.time())))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def handle_any(self):
        n = int(self.headers.get("content-length", "0"))
        body = self.rfile.read(n) if n else b""
        if not self.verified(body):
            return self.reply(403, b"signature mismatch")
        if self.access in revoked:
            return self.reply(403, b"revoked")
        in_control = control is not None and self.path.startswith("/" + control + "/")
        if not in_control and not self.path.startswith("/" + bucket + "/"):
            return self.reply(404)
        if in_control and self.command == "PUT" and self.access == reader[0]:
            return self.reply(403, b"read-only")
        key = self.key()
        if fault[1] > 0:
            fault[1] -= 1
            kind = fault[0]
            print("FAULT", kind, self.command, key, flush=True)
            self.close_connection = True
            if kind == "500":
                return self.reply(503, b"try again")
            if kind == "hang":
                time.sleep(20)
            if kind == "cut" and self.command != "HEAD":
                self.send_response(200)
                self.send_header("Content-Length", "1000000")
                self.end_headers()
                self.wfile.write(b"partial")
            # "drop" and "hang" close without a response
            return
        if self.command == "PUT" and any(key.startswith(p) for p in denied):
            return self.reply(403, b"denied by the test")
        if self.command == "PUT" and key.startswith("action-cache/") and slow_entry:
            time.sleep(slow_entry)
        source = self.headers.get("x-amz-copy-source")
        if self.command == "PUT" and source is not None:
            if source != self.path or key not in objects:
                return self.reply(404)
            if busy:
                return self.reply(429, b"Reduce your concurrent request rate for the same object.")
            modified[key] = time.time()
            print("COPY", key, flush=True)
            return self.reply(200)
        if self.command == "PUT":
            if self.headers.get("if-none-match") == "*" and key in objects:
                return self.reply(412)
            objects[key] = body
            modified[key] = time.time()
            return self.reply(200)
        query = urllib.parse.parse_qs(self.path.partition("?")[2])
        if self.command == "GET" and query.get("list-type") == ["2"]:
            # two keys a page, so that a test sees the continuation
            base = control + ":" if in_control else ""
            prefix = base + query.get("prefix", [""])[0]
            after = query.get("continuation-token", [""])[0]
            found = sorted(k[len(base):] for k in objects if k.startswith(prefix) and k[len(base):] > after)
            page = found[:2]
            xml = "<ListBucketResult>" + "".join("<Contents><Key>%s</Key></Contents>" % k for k in page)
            if len(found) > len(page):
                xml += "<IsTruncated>true</IsTruncated><NextContinuationToken>%s</NextContinuationToken>" % page[-1]
            return self.reply(200, (xml + "</ListBucketResult>").encode())
        if self.command == "DELETE":
            if in_control and self.access == reader[0]:
                return self.reply(403, b"read-only")
            objects.pop(key, None)
            return self.reply(204)
        if key not in objects:
            return self.reply(404)
        return self.reply(200, objects[key])

    do_GET = do_HEAD = do_PUT = do_DELETE = handle_any

    def do_POST(self):
        # Test-only fault injection outside the signed S3 API; production clients never send POST.
        key = self.path[len("/" + bucket + "/"):]
        parts = key.split("/", 1)
        if len(parts) != 2:
            return self.reply(404)
        operation, object_key = parts
        if operation == "__test-fault":
            # object_key is <kind>/<count>: the next <count> signed requests fail that way
            kind, count = object_key.split("/")
            fault[:] = [kind, int(count)]
            return self.reply(200)
        if operation == "__test-revoke":
            # object_key is an access key id: its signed requests are refused from now on
            revoked.add(object_key)
            return self.reply(200)
        if operation == "__test-deny":
            # object_key is a key prefix, or "off"
            denied[:] = [] if object_key == "off" else [object_key]
            return self.reply(200)
        if operation == "__test-busy":
            busy[:] = [True] if object_key == "on" else []
            return self.reply(200)
        if operation == "__test-expire":
            # what a lifecycle rule does: every object under the prefix disappears
            for k in [k for k in objects if k.startswith(object_key)]:
                del objects[k]
            return self.reply(200)
        if object_key not in objects and not (operation == "__test-restore" and object_key in saved):
            return self.reply(404)
        if operation == "__test-corrupt":
            saved[object_key] = objects[object_key]
            body = objects[object_key]
            objects[object_key] = bytes([body[0] ^ 1]) + body[1:] if body else b"corrupt"
        elif operation == "__test-corrupt-member":
            # Preserve chunk-level integrity while invalidating a manifest member. The v2 index has
            # canonical text, total and list-count fields before its first 32-byte chunk digest.
            index = objects[object_key]
            magic_size = int.from_bytes(index[:8], "big")
            if index[8:8 + magic_size] != b"cantor-tree-pack-index-v2":
                return self.reply(400)
            pos = 8 + magic_size + 8
            count = int.from_bytes(index[pos:pos + 8], "big")
            pos += 8
            digest_size = int.from_bytes(index[pos:pos + 8], "big")
            pos += 8
            if count == 0 or digest_size != 32:
                return self.reply(400)
            old_digest = index[pos:pos + 32]
            old_key = "pack-chunks/%s/%s" % (old_digest.hex()[:2], old_digest.hex())
            if old_key not in objects:
                return self.reply(404)
            body = objects[old_key]
            member = body.find(b"0\n")
            if member < 0:
                return self.reply(409)
            changed = body[:member] + b"X" + body[member + 1:]
            new_digest = hashlib.sha256(changed).digest()
            new_key = "pack-chunks/%s/%s" % (new_digest.hex()[:2], new_digest.hex())
            saved[object_key] = index
            objects[new_key] = changed
            objects[object_key] = index[:pos] + new_digest + index[pos + 32:]
        elif operation == "__test-oversized-magic":
            # Declare an enormous stream-magic length without changing chunk-level integrity.
            index = objects[object_key]
            magic_size = int.from_bytes(index[:8], "big")
            if index[8:8 + magic_size] != b"cantor-tree-pack-index-v2":
                return self.reply(400)
            pos = 8 + magic_size + 8
            count = int.from_bytes(index[pos:pos + 8], "big")
            pos += 8
            digest_size = int.from_bytes(index[pos:pos + 8], "big")
            pos += 8
            if count == 0 or digest_size != 32:
                return self.reply(400)
            old_digest = index[pos:pos + 32]
            old_key = "pack-chunks/%s/%s" % (old_digest.hex()[:2], old_digest.hex())
            if old_key not in objects:
                return self.reply(404)
            body = objects[old_key]
            stream_magic = b"cantor-tree-pack-v1"
            if body[8:8 + len(stream_magic)] != stream_magic:
                return self.reply(400)
            changed = (2**64 - 1).to_bytes(8, "big") + body[8:]
            new_digest = hashlib.sha256(changed).digest()
            new_key = "pack-chunks/%s/%s" % (new_digest.hex()[:2], new_digest.hex())
            saved[object_key] = index
            objects[new_key] = changed
            objects[object_key] = index[:pos] + new_digest + index[pos + 32:]
        elif operation == "__test-trailing":
            # Add one logical byte after the final member while keeping the index internally valid.
            index = objects[object_key]
            magic_size = int.from_bytes(index[:8], "big")
            if index[8:8 + magic_size] != b"cantor-tree-pack-index-v2":
                return self.reply(400)
            total_pos = 8 + magic_size
            total = int.from_bytes(index[total_pos:total_pos + 8], "big")
            pos = total_pos + 8
            count = int.from_bytes(index[pos:pos + 8], "big")
            pos += 8
            for _ in range(count):
                digest_size = int.from_bytes(index[pos:pos + 8], "big")
                pos += 8
                if digest_size != 32:
                    return self.reply(400)
                digest_pos = pos
                old_digest = index[pos:pos + 32]
                pos += 32
                length_pos = pos
                chunk_size = int.from_bytes(index[pos:pos + 8], "big")
                pos += 8
            if count == 0 or pos != len(index):
                return self.reply(400)
            old_key = "pack-chunks/%s/%s" % (old_digest.hex()[:2], old_digest.hex())
            if old_key not in objects:
                return self.reply(404)
            changed = objects[old_key] + b"x"
            new_digest = hashlib.sha256(changed).digest()
            new_key = "pack-chunks/%s/%s" % (new_digest.hex()[:2], new_digest.hex())
            changed_index = index[:total_pos] + (total + 1).to_bytes(8, "big") + index[total_pos + 8:]
            changed_index = changed_index[:digest_pos] + new_digest + changed_index[digest_pos + 32:]
            changed_index = changed_index[:length_pos] + (chunk_size + 1).to_bytes(8, "big") + changed_index[length_pos + 8:]
            saved[object_key] = index
            objects[new_key] = changed
            objects[object_key] = changed_index
        elif operation == "__test-remove":
            saved[object_key] = objects.pop(object_key)
        elif operation == "__test-restore" and object_key in saved:
            objects[object_key] = saved.pop(object_key)
        else:
            return self.reply(400)
        self.reply(200)


class Server(ThreadingHTTPServer):
    # HTTPServer resolves the name of its address here, which takes many seconds on some macOS hosts
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


server = Server((os.environ.get("S3_TEST_BIND", "127.0.0.1"), 0), Handler)
print("listening", server.server_address[1], flush=True)
server.serve_forever()
