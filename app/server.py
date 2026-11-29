import json, os, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "vendor"))
import pymysql

def connect():
    return pymysql.connect(
        host=os.environ["DB_HOST"], user=os.environ["DB_USER"],
        password=os.environ["DB_PASS"], database=os.environ["DB_NAME"],
        connect_timeout=5, autocommit=True, cursorclass=pymysql.cursors.DictCursor)

def query(sql, args=None, fetch=False):
    conn = connect()
    try:
        with conn.cursor() as cur:
            cur.execute(sql, args)
            return cur.fetchall() if fetch else None
    finally:
        conn.close()

def init_db():
    for _ in range(30):
        try:
            query("CREATE TABLE IF NOT EXISTS notes (id INT AUTO_INCREMENT PRIMARY KEY, "
                  "text VARCHAR(255) NOT NULL, created TIMESTAMP DEFAULT CURRENT_TIMESTAMP)")
            return
        except Exception as e:
            print("waiting for database:", e, flush=True)
            time.sleep(10)

class Handler(BaseHTTPRequestHandler):
    def _send(self, code, body):
        data = json.dumps(body, default=str).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        try:
            if self.path == "/api/health":
                query("SELECT 1", fetch=True)
                return self._send(200, {"status": "ok", "db": "up"})
            if self.path == "/api/notes":
                return self._send(200, query("SELECT id, text, created FROM notes ORDER BY id DESC LIMIT 20", fetch=True))
            self._send(404, {"error": "not found"})
        except Exception as e:
            self._send(500, {"error": str(e)})

    def do_POST(self):
        try:
            if self.path != "/api/notes":
                return self._send(404, {"error": "not found"})
            n = int(self.headers.get("Content-Length", 0))
            text = (json.loads(self.rfile.read(n) or b"{}").get("text") or "").strip()[:255]
            if not text:
                return self._send(400, {"error": "text required"})
            query("INSERT INTO notes (text) VALUES (%s)", (text,))
            self._send(201, {"ok": True})
        except Exception as e:
            self._send(500, {"error": str(e)})

if __name__ == "__main__":
    init_db()
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
