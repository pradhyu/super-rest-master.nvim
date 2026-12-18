#!/usr/bin/env python3
"""
Comprehensive REST API Test Server for super-rest-master.nvim testing.
Zero external dependencies (uses Python standard library http.server).
Supports Auth/JWT, Users, Products/Catalog, Payments/Stripe, and Invoices.
"""

import http.server
import json
import socketserver
import time
import urllib.parse

PORT = 8765

# In-memory mock data
users_db = [
    {"id": 1, "name": "Alice Smith", "email": "alice@example.com", "role": "admin", "department": "Engineering"},
    {"id": 2, "name": "Bob Jones", "email": "bob@example.com", "role": "developer", "department": "Engineering"},
    {"id": 3, "name": "Carol Danvers", "email": "carol@example.com", "role": "viewer", "department": "Design"},
]

products_db = [
    {
        "id": "prod_101",
        "title": "Ergonomic Mechanical Keyboard",
        "category": "electronics",
        "price": 149.99,
        "stock": 42,
        "tags": ["hardware", "typing", "rgb"],
        "attributes": {"switch": "cherry-brown", "layout": "75%", "wireless": True},
    },
    {
        "id": "prod_102",
        "title": "Ultra-wide 4K Monitor",
        "category": "electronics",
        "price": 699.00,
        "stock": 15,
        "tags": ["hardware", "display", "hdr"],
        "attributes": {"resolution": "3840x2160", "refresh_rate_hz": 144, "usb_c": True},
    },
    {
        "id": "prod_103",
        "title": "Noise-Canceling Wireless Headphones",
        "category": "audio",
        "price": 279.50,
        "stock": 60,
        "tags": ["audio", "bluetooth", "travel"],
        "attributes": {"anc": True, "battery_hours": 30, "codec": "LDAC"},
    },
]

charges_db = [
    {
        "id": "ch_3PqR9sL2k",
        "amount": 4999,
        "currency": "usd",
        "status": "succeeded",
        "customer": "cus_98741",
        "created": int(time.time()) - 3600,
        "metadata": {"order_id": "ord_881", "env": "testing"},
    }
]


class RestTestHandler(http.server.BaseHTTPRequestHandler):
    def _send_json(self, status_code, data, extra_headers=None):
        payload = json.dumps(data, indent=2).encode("utf-8")
        self.send_response(status_code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("X-Powered-By", "super-rest-master-test-server")
        self.send_header("Access-Control-Allow-Origin", "*")
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(payload)

    def _read_body_json(self):
        content_len = int(self.headers.get("Content-Length", 0))
        if content_len > 0:
            raw = self.rfile.read(content_len).decode("utf-8")
            try:
                return json.loads(raw)
            except Exception:
                return {"_raw": raw}
        return {}

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Requested-With, X-Client")
        self.end_headers()

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        query = urllib.parse.parse_qs(parsed.query)

        # 1. Health & Meta
        if path == "/" or path == "/health":
            self._send_json(200, {
                "status": "healthy",
                "service": "super-rest-master test server",
                "port": PORT,
                "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                "endpoints": [
                    "/api/users",
                    "/api/products",
                    "/api/payments/charges",
                    "/api/auth/me",
                    "/api/echo",
                    "/api/slow",
                ],
            })

        # 2. Users
        elif path == "/api/users":
            res = list(users_db)
            if "role" in query:
                role = query["role"][0]
                res = [u for u in res if u["role"] == role]
            self._send_json(200, {"users": res, "total": len(res)})

        elif path.startswith("/api/users/"):
            user_id = path.split("/")[-1]
            found = next((u for u in users_db if str(u["id"]) == user_id), None)
            if found:
                self._send_json(200, found)
            else:
                self._send_json(404, {"error": "UserNotFound", "message": f"User with ID {user_id} does not exist"})

        # 3. Products / Catalog with Query Filtering
        elif path == "/api/products":
            items = list(products_db)
            if "category" in query:
                cat = query["category"][0]
                items = [p for p in items if p["category"] == cat]
            if "max_price" in query:
                try:
                    mp = float(query["max_price"][0])
                    items = [p for p in items if p["price"] <= mp]
                except ValueError:
                    pass
            self._send_json(200, {
                "products": items,
                "count": len(items),
                "query_applied": query,
            })

        elif path.startswith("/api/products/"):
            pid = path.split("/")[-1]
            found = next((p for p in products_db if p["id"] == pid), None)
            if found:
                self._send_json(200, found)
            else:
                self._send_json(404, {"error": "ProductNotFound", "product_id": pid})

        # 4. Payments / Charges
        elif path == "/api/payments/charges":
            self._send_json(200, {
                "object": "list",
                "data": charges_db,
                "has_more": False,
            })

        # 5. Auth / Me
        elif path == "/api/auth/me":
            auth = self.headers.get("Authorization", "")
            if auth.startswith("Bearer ") and len(auth) > 10:
                self._send_json(200, {
                    "user_id": "usr_99841",
                    "username": "lead_dev",
                    "email": "dev@company.com",
                    "permissions": ["read:all", "write:all", "admin:billing"],
                    "session_expires_in": 3600,
                })
            else:
                self._send_json(401, {
                    "error": "Unauthorized",
                    "message": "Valid Bearer token required in Authorization header",
                })

        # 6. Invoices
        elif path == "/api/invoices":
            self._send_json(200, {
                "invoices": [
                    {"id": "inv_001", "amount_due": 12000, "status": "paid", "customer": "Alice"},
                    {"id": "inv_002", "amount_due": 4500, "status": "open", "customer": "Bob"},
                ]
            })

        # 7. Slow response for testing spinner
        elif path == "/api/slow":
            delay = 0.5
            if "ms" in query:
                try:
                    delay = float(query["ms"][0]) / 1000.0
                except ValueError:
                    pass
            time.sleep(delay)
            self._send_json(200, {
                "message": "Delayed response completed",
                "delay_seconds": delay,
            })

        # 8. Error test
        elif path == "/api/error":
            code = 500
            if "code" in query:
                try:
                    code = int(query["code"][0])
                except ValueError:
                    pass
            self._send_json(code, {
                "error": "SimulatedError",
                "status_code": code,
                "timestamp": time.time(),
            })

        else:
            self._send_json(404, {"error": "NotFound", "path": path})

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        body = self._read_body_json()

        # 1. Auth / Login
        if path == "/api/auth/login":
            username = body.get("username", "")
            password = body.get("password", "")
            if username and password:
                self._send_json(200, {
                    "token": "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkFsaWNlIn0.test_sig",
                    "refresh_token": "rt_88921_secret_refresh",
                    "token_type": "Bearer",
                    "expires_in": 7200,
                    "user": {"id": 1, "username": username, "email": f"{username}@example.com"},
                })
            else:
                self._send_json(400, {"error": "BadRequest", "message": "username and password are required"})

        # 2. Auth / Refresh
        elif path == "/api/auth/refresh":
            ref = body.get("refresh_token")
            if ref:
                self._send_json(200, {
                    "token": "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.renewed_token_string.signature",
                    "expires_in": 7200,
                })
            else:
                self._send_json(400, {"error": "MissingRefreshToken"})

        # 3. Create User
        elif path == "/api/users":
            new_id = max([u["id"] for u in users_db], default=0) + 1
            new_user = {
                "id": new_id,
                "name": body.get("name", f"User {new_id}"),
                "email": body.get("email", f"user{new_id}@example.com"),
                "role": body.get("role", "developer"),
                "department": body.get("department", "General"),
                "created_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            }
            users_db.append(new_user)
            self._send_json(201, new_user, {"Location": f"/api/users/{new_id}"})

        # 4. Create Product
        elif path == "/api/products":
            new_pid = f"prod_{int(time.time()) % 10000}"
            new_prod = {
                "id": new_pid,
                "title": body.get("title", "Untitled Product"),
                "category": body.get("category", "general"),
                "price": float(body.get("price", 0.0)),
                "stock": int(body.get("stock", 0)),
                "tags": body.get("tags", []),
                "attributes": body.get("attributes", {}),
            }
            products_db.append(new_prod)
            self._send_json(201, new_prod, {"Location": f"/api/products/{new_pid}"})

        # 5. Create Payment Charge
        elif path == "/api/payments/charges":
            ch_id = f"ch_{int(time.time() * 1000) % 1000000}"
            charge = {
                "id": ch_id,
                "amount": body.get("amount", 1000),
                "currency": body.get("currency", "usd"),
                "status": "succeeded",
                "payment_method": body.get("payment_method", "card_visa"),
                "customer": body.get("customer", "cus_default"),
                "created": int(time.time()),
                "receipt_url": f"https://receipts.example.com/{ch_id}",
            }
            charges_db.append(charge)
            self._send_json(201, charge)

        # 6. Echo
        elif path == "/api/echo":
            self._send_json(200, {
                "method": "POST",
                "path": self.path,
                "headers": dict(self.headers),
                "body": body,
                "server_time": time.time(),
            })

        else:
            self._send_json(404, {"error": "NotFound", "path": path})

    def do_PUT(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        body = self._read_body_json()

        if path.startswith("/api/products/"):
            pid = path.split("/")[-1]
            found = next((p for p in products_db if p["id"] == pid), None)
            if found:
                found.update(body)
                found["id"] = pid
                self._send_json(200, found)
            else:
                self._send_json(404, {"error": "ProductNotFound", "product_id": pid})
        else:
            self._send_json(404, {"error": "NotFound", "path": path})

    def do_PATCH(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        body = self._read_body_json()

        if path.startswith("/api/users/"):
            user_id = path.split("/")[-1]
            found = next((u for u in users_db if str(u["id"]) == user_id), None)
            if found:
                for k, v in body.items():
                    if k != "id":
                        found[k] = v
                self._send_json(200, found)
            else:
                self._send_json(404, {"error": "UserNotFound", "id": user_id})
        else:
            self._send_json(404, {"error": "NotFound", "path": path})

    def do_DELETE(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path.startswith("/api/users/"):
            user_id = path.split("/")[-1]
            idx = next((i for i, u in enumerate(users_db) if str(u["id"]) == user_id), None)
            if idx is not None:
                deleted = users_db.pop(idx)
                self._send_json(200, {"deleted": True, "user": deleted})
            else:
                self._send_json(404, {"error": "UserNotFound", "id": user_id})

        elif path.startswith("/api/products/"):
            pid = path.split("/")[-1]
            idx = next((i for i, p in enumerate(products_db) if p["id"] == pid), None)
            if idx is not None:
                deleted = products_db.pop(idx)
                self._send_json(200, {"deleted": True, "product": deleted})
            else:
                self._send_json(404, {"error": "ProductNotFound", "product_id": pid})
        else:
            self._send_json(404, {"error": "NotFound", "path": path})

    def log_message(self, format, *args):
        pass


def run_server():
    socketserver.TCPServer.allow_reuse_address = True
    with socketserver.TCPServer(("127.0.0.1", PORT), RestTestHandler) as httpd:
        print(f"🚀 super-rest-master test server running at http://127.0.0.1:{PORT}")
        httpd.serve_forever()


if __name__ == "__main__":
    run_server()
