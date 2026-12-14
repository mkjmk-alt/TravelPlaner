"""In-memory HTTPS fixture for NativeTripUITests. Bind only to IPv4 loopback."""
import json
import ssl
import sys
import time
import uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

READ_ONLY = "6d03c68a-ba53-4ddd-85f1-742508eea755"
COLLABORATIVE = "9c1564e8-61aa-466d-a9b0-da4b7e28b918"
EMAIL = "fixture@example.invalid"
TOKEN = "only-a-fixture"


def timestamp():
    return datetime.now(timezone.utc).isoformat(timespec="microseconds").replace("+00:00", "Z")


def share(key, data):
    return {"id": key, "trip_data": data, "updated_at": timestamp()}


shares = {
    READ_ONLY: share(READ_ONLY, {"name": "Fixture itinerary", "shareMode": "readOnly",
                                "itinerary": [{"day": 1, "items": [{"name": "Station"}]}]}),
    COLLABORATIVE: share(COLLABORATIVE, {"name": "Editing fixture", "shareMode": "collaborative",
                                        "itinerary": [{"day": 1, "items": [{"id": 17, "displayName": "Station"}]}]})
}
records = {}


class Fixture(BaseHTTPRequestHandler):
    def respond(self, status, payload):
        data = b"" if status == 204 else json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def handle_api(self):
        url = urlparse(self.path)
        query = parse_qs(url.query)
        key = query.get("id", [""])[0]
        method = self.command
        path = url.path
        authorized = self.server.signed_in and self.headers.get("Authorization") == "Bearer " + TOKEN
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
            if not isinstance(body, dict):
                return self.respond(400, {})
        except (ValueError, UnicodeDecodeError):
            return self.respond(400, {})
        if method == "GET" and path == "/api/config":
            return self.respond(200, {"supabaseUrl": f"https://localhost:{self.server.server_port}", "supabaseAnonKey": "fixture"})
        if method == "POST" and path == "/auth/v1/token":
            grant = query.get("grant_type", [""])[0]
            if grant == "password" and body.get("email") == EMAIL and body.get("password") == "fixture-only":
                self.server.signed_in = True
            elif not (grant == "refresh_token" and self.server.signed_in and body.get("refresh_token") == "fixture-refresh"):
                return self.respond(400, {"error_code": "invalid_grant"})
            return self.respond(200, {"access_token": TOKEN, "refresh_token": "fixture-refresh",
                                      "expires_at": int(time.time()) + 3600, "user": {"id": READ_ONLY, "email": EMAIL}})
        if method == "POST" and path == "/auth/v1/logout":
            if not authorized:
                return self.respond(401, {})
            self.server.signed_in = False
            return self.respond(204, None)
        if path == "/api/road-routes" and method == "GET":
            if not authorized:
                return self.respond(401, {"code": "LOGIN_REQUIRED"})
            return self.respond(200, {"plan": "free", "canTest": False, "limit": 20,
                                      "remaining": 17, "resetsOn": "2027-01-01"})
        if path.startswith("/rest/v1/") and not authorized:
            return self.respond(401, {})
        if method == "GET" and path == "/rest/v1/user_state":
            return self.respond(200, [])
        if method == "GET" and path == "/rest/v1/user_sync_records":
            rows = list(records.values())
            offset = int(query.get("offset", [0])[0])
            return self.respond(200, rows[offset:offset + int(query.get("limit", [500])[0])])
        if method == "GET" and path == "/rest/v1/rpc/account_sync_fingerprint":
            return self.respond(200, str(sum(row["revision"] for row in records.values())))
        if method == "POST" and path == "/rest/v1/rpc/apply_user_sync_operation":
            identity = (body.get("p_record_type"), body.get("p_record_id"))
            previous = records.get(identity, {})
            revision = previous.get("revision", 0)
            if body.get("p_expected_revision") != revision:
                return self.respond(200, {"status": "conflict", "record": previous or None})
            record = {"record_type": identity[0], "record_id": identity[1], "payload": body.get("p_payload"),
                      "revision": revision + 1, "updated_at": timestamp(), "deleted_at": body.get("p_deleted_at")}
            records[identity] = record
            return self.respond(200, {"status": "applied", "record": record})
        if method == "DELETE" and path == "/api/account":
            if not authorized:
                return self.respond(401, {})
            self.server.signed_in = False
            records.clear()
            return self.respond(200, {"deleted": True})
        if path == "/api/shared-trips":
            if method == "GET" and key in shares:
                return self.respond(200, {"trip": shares[key]})
            if method in ("POST", "PATCH") and not isinstance(body.get("trip_data"), dict):
                return self.respond(400, {})
            if method == "POST":
                key = str(uuid.uuid4())
                shares[key] = share(key, body["trip_data"])
                return self.respond(201, {"trip": shares[key], "management_token": "mock-" + key})
            if method == "PATCH" and key == COLLABORATIVE:
                if body.get("expected_updated_at") != shares[key]["updated_at"]:
                    return self.respond(409, {"error": {"message": "Shared trip modified"}})
                shares[key] = share(key, body["trip_data"])
                return self.respond(200, {"trip": shares[key]})
            if method == "DELETE" and key in shares:
                if key in (READ_ONLY, COLLABORATIVE) or self.headers.get("x-travelplaner-management-token") != "mock-" + key:
                    return self.respond(403, {})
                del shares[key]
                return self.respond(200, {"id": key, "deleted": True})
        self.respond(404, {})

    do_GET = do_POST = do_PATCH = do_DELETE = handle_api


if __name__ == "__main__":
    # A separate port allows host-side smoke tests while the simulator fixture is running.
    port = int(sys.argv[3]) if len(sys.argv) > 3 else 19471
    with HTTPServer(("127.0.0.1", port), Fixture) as server:
        server.signed_in = False
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(sys.argv[1], sys.argv[2])
        server.socket = context.wrap_socket(server.socket, server_side=True)
        server.serve_forever()
