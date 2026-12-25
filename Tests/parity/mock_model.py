"""A pretend local model for the comparison: the same question always gets the same answer, so the baseline and Nestora
can be compared with model features on. Speaks the Ollama and the OpenAI-compatible forms. Listens on this machine only."""
import hashlib, json, re, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CHAT, EMBED = "pretend-chat:4b", "pretend-embed:1b"
SEEN = []
PARA = ["Projects", "Areas", "Resources", "Archives"]
WORDS = "garden kiln harbour lease letter budget travel recipe manual photo survey minutes".split()

def h(s, n):
    return int(hashlib.sha256(s.encode()).hexdigest()[:8], 16) % n

def answer(system, user):
    try:
        q = json.loads(user)
    except ValueError:
        q = {}
    if "holds sensitive personal data" in system:
        for word, cat, conf in (("diagnosis", "Medical", 0.85), ("allergy", "Medical", 0.7), ("diary", "Other", 0.85), ("orchard", "none", 0.9)):
            if word in user.lower():
                return {"category": cat, "confidence": conf}
        return {"category": ["none", "Financial", "Other", "Medical", "Keys"][h(user, 5)], "confidence": 0.5 + h(user + "c", 50) / 100}
    if "You name files" in system:
        name = re.search(r"Current name: (.*)", user).group(1)
        return {"title": f"{WORDS[h(name, 12)].title()} {WORDS[h(name + 'b', 12)]} notes", "confidence": 0.55 + h(name, 40) / 100}
    if "strategies" in system and "score" in system:
        ids = re.findall(r'"id": ?"([^"]+)"', user) or list(q.get("rule_scores", {}) or q.get("scores", {}))
        return {"strategies": [{"id": i, "score": 30 + h(i, 60), "reason": f"the profile suits {i}"} for i in dict.fromkeys(ids)]}
    if "folders" in q:
        return {"folders": [{"path": f["path"], "name": WORDS[h(f["path"], 12)] + "-" + WORDS[h(f["path"] + "x", 12)]} for f in q["folders"]]}
    rows = []
    for f in q.get("files", []):
        k = f.get("path") or f.get("name") or str(f["id"])
        w = f"{WORDS[h(k, 12)]} {WORDS[h(k + 'n', 12)]}"
        if "targets" in q:
            t = q["targets"]
            names = list(t) if isinstance(t, dict) else [x if isinstance(x, str) else x.get("name") or x.get("para") for x in t]
            rows.append({"id": f["id"], "para": names[h(k, len(names))], "para_confidence": 0.5 + h(k, 50) / 100, "para_reason": "fits the text", "subfolder": WORDS[h(k + "s", 12)].title(),
                         "subfolder_confidence": 0.6 + h(k + "s", 40) / 100, "subfolder_reason": "same subject", "name": w, "name_confidence": 0.6 + h(k + "n", 40) / 100, "name_reason": "from the text"})
        elif "propose a short" in system:
            rows.append({"id": f["id"], "stem": w})
        else:
            rows.append({"id": f["id"], "name": w.replace(" ", "-"), "stem": w, "topic": WORDS[h(k + "t", 12)].title(), "project": "General" if h(k, 3) else "Garden Plan", "para": PARA[h(k, 4)],
                         "hierarchy": ["Work", "Personal", "Finance", "Reference"][h(k + "h", 4)], "date": "", "reason": "the text says so", "confidence": 0.3 + h(k + "c", 70) / 100})
    return {"files": rows}

def vector(t):
    v = [0.0] * 24
    for w in re.findall(r"[a-z]{3,}", t.lower()):
        v[h(w, 24)] += 1.0
    return v if any(v) else [1.0] + [0.0] * 23

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass
    def send(self, o, code=200):
        b = json.dumps(o).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        if self.path == "/api/tags":
            return self.send({"models": [{"name": m, "model": m, "size": 1 << 30, "details": {"parameter_size": "4B"}} for m in (CHAT, EMBED)]})
        if self.path == "/v1/models":
            return self.send({"data": [{"id": CHAT}, {"id": EMBED}]})
        if self.path == "/api/ps":
            return self.send({"models": []})
        if self.path == "/api/version":
            return self.send({"version": "0.0"})
        self.send({"error": "not found"}, 404)
    def do_POST(self):
        d = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        SEEN.append((self.path, d))
        if self.path in ("/api/chat", "/v1/chat/completions"):
            m = d["messages"]
            t = json.dumps(answer(m[0]["content"], m[-1]["content"]))
            return self.send({"message": {"role": "assistant", "content": t}, "done": True} if self.path == "/api/chat" else {"choices": [{"message": {"role": "assistant", "content": t}, "finish_reason": "stop"}], "usage": {}})
        if self.path in ("/api/embed", "/v1/embeddings"):
            i = d["input"] if isinstance(d["input"], list) else [d["input"]]
            v = [vector(x) for x in i]
            return self.send({"embeddings": v} if self.path == "/api/embed" else {"data": [{"index": n, "embedding": x} for n, x in enumerate(v)]})
        if self.path == "/api/show":
            return self.send({"details": {"parameter_size": "4B"}, "capabilities": ["completion"]})
        self.send({"response": "", "done": True})

def start():
    s = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s, f"http://127.0.0.1:{s.server_address[1]}"
