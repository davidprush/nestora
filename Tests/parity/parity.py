#!/usr/bin/env python3
"""Compares Nestora with Dirlume 2.0.0-b1 on the same made-up folders.

Run it with the Python of an environment that has Dirlume installed (nothing is installed or changed there):
    python parity.py --nestoractl .build/debug/nestoractl --work /tmp/nestora-parity --out report.json
Every folder used is synthetic and is made inside --work."""
import argparse, collections, hashlib, json, os, pathlib, shutil, socket, subprocess, sys

ap = argparse.ArgumentParser()
ap.add_argument("--nestoractl", required=True)
ap.add_argument("--work", required=True)
ap.add_argument("--out", required=True)
ap.add_argument("--show", type=int, default=6)
a = ap.parse_args()
CTL, WORK = str(pathlib.Path(a.nestoractl).resolve()), pathlib.Path(a.work).resolve()
if WORK.exists() and any(WORK.iterdir()) and not (WORK / ".nestora-parity").exists():
    sys.exit("--work must be new or empty")
shutil.rmtree(WORK, ignore_errors=True)
WORK.mkdir(parents=True)
(WORK / ".nestora-parity").touch()
os.environ.update(XDG_CONFIG_HOME=str(WORK / "cfg"), XDG_CACHE_HOME=str(WORK / "cache"), NESTORA_TRASH_DIR=str(WORK / "trash"), PYTHONHASHSEED="0")
(WORK / "cfg" / "dirlume").mkdir(parents=True)
# The baseline limits applying to named Macs; this scratch settings file names the one it runs on.
(WORK / "cfg" / "dirlume" / "settings.json").write_text(json.dumps({"apply": {"hosts": [socket.gethostname().split(".")[0].lower()]}}))
# Nestora 2.0.0 caps model use with per-run and daily budgets. The parity harness compares the same model answers as the baseline, so its budgets are unlimited (0).
(WORK / "cfg" / "nestora").mkdir(parents=True, exist_ok=True)
PARITY_AI = {"per_run_tokens": 0, "daily_tokens": 0, "per_run_calls": 0, "daily_calls": 0}
(WORK / "cfg" / "nestora" / "settings.json").write_text(json.dumps({"ai": PARITY_AI}))

from dirlume import naming, review, rulesfirst, testtree, tidy, partition, sensitive          # noqa: E402
from dirlume.deepscan import DeepConfig                                            # noqa: E402
from dirlume.insights import stats as folder_stats, search                                  # noqa: E402
from dirlume.workspace import Workspace                                            # noqa: E402

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import mock_model                                                                       # noqa: E402

RESULTS = []
def ctl(*args, ok=(0,)):
    r = subprocess.run([CTL, *map(str, args)], capture_output=True, text=True)
    if r.returncode not in ok:
        raise RuntimeError(f"nestoractl {args[0]} exit {r.returncode}: {r.stderr.strip()[-400:]}")
    return r.stdout
def check(area, name, same, total=0, equal=0, diff=()):
    diff = list(diff)
    RESULTS.append(dict(area=area, name=name, same=bool(same), total=total, equal=equal, diff=list(diff)[:a.show]))
    print(("same " if same else "DIFF ") + f"{area:12} {name:44} {equal}/{total}")
    for d in ([] if same else list(diff)[:a.show]):
        print("       ", d)
def compare(area, name, base, new):
    keys = sorted(set(base) | set(new), key=str)
    bad = [k for k in keys if base.get(k, "<none>") != new.get(k, "<none>")]
    def only(v, o):
        return {k: x for k, x in v.items() if x != o.get(k)} if isinstance(v, dict) and isinstance(o, dict) else v
    base, new = {k: only(v, new.get(k)) for k, v in base.items()}, {k: only(v, base.get(k)) for k, v in new.items()}
    check(area, name, not bad, len(keys), len(keys) - len(bad), (f"{k!r}: baseline {base.get(k, '<none>')!r} | nestora {new.get(k, '<none>')!r}" for k in bad))
def tree(root):
    out = {}
    for p in sorted(pathlib.Path(root).rglob("*")):
        rel = p.relative_to(root).as_posix()
        if rel == ".dirlume" or rel.startswith(".dirlume/"):
            continue
        out[rel] = hashlib.sha256(p.read_bytes()).hexdigest()[:16] if p.is_file() and not p.is_symlink() else ("link" if p.is_symlink() else "dir")
    return out
def fresh(kind):
    shutil.rmtree(R, ignore_errors=True)
    shutil.copytree(WORK / "src" / kind, R, symlinks=True)
def attempt(area, name, fn):
    try:
        fn()
    except Exception as e:                       # a crash is a difference, not a pass
        check(area, name, False, 1, 0, [f"{type(e).__name__}: {str(e)[:500]}"])

R = WORK / "Sample"
(WORK / "src").mkdir()
testtree.make_tree(WORK / "src" / "demo", 260, 7)
testtree.make_rules_corpus(WORK / "src" / "corpus")
x = WORK / "src" / "mixed"                       # names, copies, sensitive stand-ins and kept-together folders
F = {"2024-03-01 Kickoff.md": "kick off notes", "Documents/Rent  Ledger.xlsx": "not a real sheet", "Documents/Copy of Rent Letter.docx": "x", "Documents/old  /a.txt": "old text", "Documents/report.pdf.pdf": "p",
     "Documents/Lease.pdf": "lease text 1", "Documents/old  /Lease (1).pdf": "lease text 1", "Downloads/Seed List (1).csv": "seed,qty\nbean,4\n", "Projects/Garden Plan/Seed List.csv": "seed,qty\nbean,4\n",
     "Photos/2025-06-14 Harbour Wall.jpg": "jpg1", "Photos/IMG_0417.jpg": "jpg2", "Photos/map copy.png": "png1", "Photos/map.png": "png1", "Downloads/api.env": "API_" + "KEY=" + "sk" + "_test_" + "4eC39HqLyjWDarjtT1zdp7dc\n",
     "Downloads/bank form.txt": "Routing number: 021000021\nAccount number: 000123456789\n", "Downloads/key.pem": "-----BEGIN RSA PRIVATE KEY-----\nMIIEfake\n-----END RSA PRIVATE KEY-----\n", "Documents/people.txt": "SSN 219-09-9999 for the made-up person\n",
     "Code/tool/package.json": "{}", "Code/tool/src/a b  c.js": "1", "Notes/.obsidian/app.json": "{}", "Notes/2024-01-01 day.md": "vault note", "zero.txt": "", "tmp/.DS_Store": "x", "Documents/scan0001.pdf": "s",
     "Documents/CON.txt": "reserved", "Documents/bad:name?.txt": "chars", "Documents/  spaced  out  .txt": "sp", "Trip/20240912_reykjavik-photo.jpg": "t1", "Trip/reykjavik.txt": "Trip itinerary: flight to Reykjavik"}
for i, (n, body) in enumerate(F.items()):
    p = x / n
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(body)
    os.utime(p, (1736942400 + i * 86400,) * 2)
(x / "Empty").mkdir()
os.symlink("zero.txt", x / "link.txt")

FIELDS = ("src", "para", "subfolder", "name", "change", "action", "keeper", "sensitive", "kind", "source", "why_para", "why_name", "why_subfolder", "conf_para", "conf_subfolder", "conf_name", "sha256", "size", "status", "rule")
def items(plan_json, fields=FIELDS):
    out, words = {}, {"date-prefixed name from rules": "name from rules"}      # reworded on purpose: Nestora never puts a date first
    for i in plan_json["items"]:
        out[i["src"]] = {f: words.get(i.get(f), i.get(f)) if isinstance(i.get(f), str) and i.get(f) else i.get(f) or None for f in fields}
    return out
def plan_file():
    return json.loads((R / ".dirlume" / "review" / "plan.json").read_text())

def scans(kind):
    fresh(kind)
    ws = Workspace(R); ws.scan(); ws.rank_strategies()
    compare("strategies", f"{kind}: 13 scores and reasons", {s.id: [round(s.score, 4), s.reasons] for s in ws.strategies}, {s["id"]: [round(s["score"], 4), s["reasons"]] for s in json.loads(ctl("scan", R, "--json"))["strategies"]})
    nf = {f["rel"]: f for f in json.loads(ctl("dump", R, "--format", "facts", "--algorithm", "rules"))}
    bf = {f.rel: ws.facts[f.id] for f in ws.tree.files}
    for k in ("para", "topic", "project", "kind", "date", "reason"):
        compare("facts", f"{kind}: {k}", {r: getattr(v, k) or "" for r, v in bf.items()}, {r: v[k] for r, v in nf.items()})
    compare("facts", f"{kind}: confidence", {r: round(v.confidence, 3) for r, v in bf.items()}, {r: round(v["confidence"], 3) for r, v in nf.items()})
    compare("facts", f"{kind}: text read from each file", {f.rel: f.excerpt for f in ws.tree.files}, {r: v["text"] for r, v in nf.items()})
    ids = {f.id: f.rel for f in ws.tree.files}
    for sid in [s.id for s in ws.strategies] + ["para>type", "chrono>type", "@agglomerative", "@date"]:
        def one(sid=sid):
            p = ws.proposal_for(sid)
            new = json.loads(ctl("dump", R, "--format", "targets", "--method", sid, "--which", "1"))
            base = {ids[k]: v for k, v in p.targets.items()}
            if sid in ("@tfidf", "@agglomerative"):   # names of tied clusters depend on Python's hash order: compare the groups
                g = lambda t: {r: tuple(sorted(o for o in t if t[o].rpartition("/")[0] == v.rpartition("/")[0])) for r, v in t.items()}
                compare("proposals", f"{kind}: {sid} (same groups)", g(base), g(new))
            else:
                compare("proposals", f"{kind}: {sid}", base, new)
        attempt("proposals", f"{kind}: {sid}", one)
    st, ns = folder_stats(ws.tree, ws.facts), json.loads(ctl("stats", R, "--json"))
    keys = [k for k in st if k in ns and not isinstance(st[k], (list, dict))]
    compare("insights", f"{kind}: totals", {k: st[k] for k in keys}, {k: ns[k] for k in keys})
    for q in ("invoice", "ext:pdf", "kind:Images", "size>1KB", "after:2024-01-01 -tax", "path:Doc name:notes", '"payment due"', "-ext:pdf,txt", "topic:tax", "before:2022"):
        out = ctl("search", R, q, "--limit", 9999)
        compare("search", f"{kind}: {q}", {f.rel: 1 for f in search(ws.tree, ws.facts, q)}, {l.split("\t")[0]: 1 for l in out.splitlines()})

def tidies(kind, **cfg):
    label = kind + ("" if not cfg else " " + ",".join(f"{k}={v}" for k, v in cfg.items()))
    fresh(kind)
    before = tree(R)
    ws = Workspace(R)
    tc = tidy.TidyConfig(**cfg)
    bp = ws.tidy(tc)
    bi = items(plan_file())
    rep = bp.report or {}
    bp.accept_all(); bh = bp.finalize(); bp.save()
    compare("tidy", f"{label}: nothing moved by the scan", before, tree(R))
    ws.review = bp
    trash = WORK / "trash"
    if cfg.get("identical") != "trash":
        ws.apply_reviewed(bh); bt = tree(R); ws.undo(); compare("undo", f"{label}: baseline undo", before, tree(R))
    fresh(kind)
    args = []
    if cfg.get("stray"): args.append("--stray")
    if cfg.get("identical"): args += ["--identical", cfg["identical"]]
    if cfg.get("move_dates") is False: args.append("--keep-leading-dates")
    ctl("tidy", R, *args)
    np = plan_file()
    compare("tidy", f"{label}: every proposed item", bi, items(np))
    for k in ("unfixable", "junk", "empty", "zero_byte", "name_taken"):
        norm = lambda v: {json.dumps(e, sort_keys=True) if isinstance(e, (dict, list)) else e: 1 for e in (v or [])}
        compare("tidy", f"{label}: report {k}", norm(rep.get(k)), norm(np["report"].get(k)))
    compare("tidy", f"{label}: nothing moved by nestora", before, tree(R))
    out = ctl("review", R, "--accept-all", "--finalize")
    nh = out.split("plan hash: ")[1].split()[0]
    check("plan hash", f"{label}: same SHA-256", nh == bh, 1, int(nh == bh), [f"baseline {bh[:16]} nestora {nh[:16]}"])
    ctl("apply-plan", R, "--hash", nh, "--yes")
    after = tree(R)
    if cfg.get("identical") != "trash":
        compare("apply", f"{label}: folder after apply", bt, after)
        ctl("tidy", R, *args)
        again = [i for i in plan_file()["items"]]
        check("tidy", f"{label}: second run proposes nothing", not again, 1, int(not again), [i["src"] for i in again])
    ctl("undo", R)
    compare("undo", f"{label}: folder after undo", before, tree(R))

def deep(kind):
    fresh(kind)
    ws = Workspace(R)
    bp = ws.deep_scan(DeepConfig(chat_model="", vision_model="", embed_model="", ocr="off"))
    bi = plan_file()
    fresh(kind)
    ctl("deep-scan", R, "--para-scan", "--rules-only", "--no-ocr")
    f = tuple(k for k in FIELDS if k not in ("rule",))
    cl = {c for i in bi["items"] for c in [i.get("cluster")] if c}
    # A subfolder that comes from a tied cluster name is compared as "from cluster".
    def soft(p, names):
        o = items(p, f)
        by = {i["src"]: i for i in p["items"]}
        for s, v in o.items():
            c = by[s].get("cluster") or ""
            if v["subfolder"] and c and v["subfolder"].lower().replace("-", " ") == c.lower():
                v["subfolder"] = "<cluster name>"
        return o
    compare("deep scan", f"{kind}: rules-only items", soft(bi, cl), soft(plan_file(), cl))

def corpus_rules():
    fresh("corpus")
    before = tree(R)
    c = json.loads(ctl("rules-first", R, "--json").split("\n", 1)[1])
    compare("rules-first", "published corpus answers", dict(files=200, claimed=169, leftovers=31, dupe_groups=8, surplus=10, sensitive=4), {k: c[k] for k in ("files", "claimed", "leftovers", "dupe_groups", "surplus", "sensitive")})
    nh = ctl("review", R, "--accept-all", "--finalize").split("plan hash: ")[1].split()[0]
    compare("rules-first", "nothing moved before apply", before, tree(R))
    ctl("apply-plan", R, "--hash", nh, "--yes"); ctl("undo", R)
    compare("undo", "corpus rules-first (extra copies to Trash)", before, tree(R))
def corpus_tree():
    p = WORK / "made"
    ctl("demo-tree", p, "--rules-corpus")
    compare("corpus", "same 200 files, byte for byte", tree(WORK / "src" / "corpus"), tree(p))
def namings():
    names = ["Report FINAL v2.docx", "2024-03-01 Kickoff.md", "parts__list.xlsx", "IMG_0417.jpg", "Lease.pdf", "camelCaseName v1.2.txt", "Ünïcödé Datei (3).pdf", "a & b + c.md", "20240912 trip.JPG", "no_extension", "CON.txt", "multi.dots.in.name.tar.gz"]
    for pid in naming.PRESETS:
        for vf in ("v01", "v1.0", "rev1"):
            c = naming.preset(pid)
            c.version_format = vf
            base = {}
            for n in names:
                from dirlume.names import split_ext, find_date
                s, e = split_ext(n)
                base[n] = naming.render(c, naming.NameContext(orig=n, ext=e, date=find_date(s) or ""))
            out = ctl("naming", "--naming", pid, "--version-format", vf, *names)
            compare("naming", f"{pid} · {vf}", base, dict(l.split("  ->  ") for l in out.splitlines()))
def parts():
    for by in ("both", "subfolder", "count"):
        fresh("demo")
        b = partition.build(R, by, 40)
        base = {p.id: [p.label.replace("exact duplicates", "identical files"), p.kind, p.count] for p in b.parts}
        ctl("partition", R, "--by", by, "--max-files", 40)
        n = json.loads((R / ".dirlume" / "partitions.json").read_text())
        compare("partition", f"split by {by}", base, {p["id"]: [p["label"], p["kind"], p["count"]] for p in n["parts"]})
        if by != "count":
            for x in b.parts:                       # what each part proposes on its own
                Workspace(R).tidy(b.tidy_config(x.id)); bi = items(plan_file())
                ctl("tidy", R, "--part", x.id)
                compare("partition", f"{by} {x.id}: every proposed item", bi, items(plan_file()))
def with_models():
    """The same questions with a pretend local model (mock_model.py), so model features are compared too."""
    from dirlume.llm import LLMConfig
    srv, url = mock_model.start()
    st = WORK / "model-settings"; (st / "nestora").mkdir(parents=True, exist_ok=True)
    keep = os.environ.get("XDG_CONFIG_HOME"); os.environ["XDG_CONFIG_HOME"] = str(st)
    try:
        (st / "nestora" / "settings.json").write_text(json.dumps({"llm": {"provider": "ollama", "endpoint": url, "ollama_url": url, "model": mock_model.CHAT, "rules_only": False, "batch": 12}, "cluster": {"embed_model": mock_model.EMBED},
            "deep": {"endpoint": url, "chat_model": mock_model.CHAT}, "ai": PARITY_AI}))
        for kind in ("demo", "corpus"):
            ws = Workspace(fresh(kind) or R); ws.llm = LLMConfig(provider="ollama", endpoint=url, model=mock_model.CHAT, batch=12); ws.embed_model = mock_model.EMBED; ws.scan()
            ws.rank_strategies()
            s = json.loads(ctl("scan", R, "--json", "--rank-model"))["strategies"]
            compare("models", f"{kind}: ranking with a model", {x.id: [round(x.score, 3), x.reasons] for x in ws.strategies}, {x["id"]: [round(x["score"], 3), x["reasons"]] for x in s})
            ws.analyse_llm()
            for alg in ("llm", "hybrid"):
                ws.set_algorithm(alg)
                nf = {f["rel"]: f for f in json.loads(ctl("dump", R, "--format", "facts", "--algorithm", alg, "--model", mock_model.CHAT))}
                for k in ("para", "topic", "project", "date", "reason", "confidence"):
                    r = (lambda v: round(v, 3)) if k == "confidence" else (lambda v: v)
                    compare("models", f"{kind}: {alg} {k}", {f.rel: r(getattr(ws.facts[f.id], k) or "" if k != "confidence" else ws.facts[f.id].confidence) for f in ws.tree.files}, {a_: r(v[k]) for a_, v in nf.items()})
                p = ws.proposal_for("para"); ids = {f.id: f.rel for f in ws.tree.files}
                compare("models", f"{kind}: PARA by {alg}", {ids[k]: v for k, v in p.targets.items()}, json.loads(ctl("dump", R, "--format", "targets", "--method", "para", "--which", "1", "--algorithm", alg, "--model", mock_model.CHAT)))
            g = lambda t: {r: tuple(sorted(o for o in t if t[o].rpartition("/")[0] == v.rpartition("/")[0])) for r, v in t.items()}
            ws.set_algorithm("rules"); p = ws.proposal_for("@embed")
            compare("models", f"{kind}: clusters by meaning (same groups)", g({ids[k]: v for k, v in p.targets.items()}), g(json.loads(ctl("dump", R, "--format", "targets", "--method", "@embed", "--which", "1", "--algorithm", "rules"))))
        for kind in ("mixed", "corpus"):
            fresh(kind); Workspace(R).tidy(tidy.TidyConfig(titles=True, chat_model=mock_model.CHAT, endpoint=url)); bi = items(plan_file())
            fresh(kind); ctl("tidy", R, "--titles"); compare("models", f"{kind}: tidy with titles", bi, items(plan_file()))
            fresh(kind); Workspace(R).deep_scan(DeepConfig(endpoint=url, chat_model=mock_model.CHAT, vision_model="", embed_model="", ocr="off")); bi = items(plan_file(), tuple(k for k in FIELDS if k != "rule"))
            fresh(kind); ctl("deep-scan", R, "--para-scan", "--no-ocr", "--chat-model", mock_model.CHAT, "--embed-model", ""); compare("models", f"{kind}: deep scan with a model", bi, items(plan_file(), tuple(k for k in FIELDS if k != "rule")))
    finally:
        srv.shutdown()
        if keep is None: os.environ.pop("XDG_CONFIG_HOME")
        else: os.environ["XDG_CONFIG_HOME"] = keep
def extra_trees():
    """Two more invented folders: papers for the optional classifier, and loose files whose text belongs to one of several folders."""
    long = " This page was made up for a comparison and describes nobody at all, only a pretend household and its papers."
    P = {"Health/clinic visit.txt": "Clinic letter. The diagnosis is a mild cold." + long, "Health/reaction list.txt": "Allergy list for the pretend family." + long, "Letters/page one.txt": "Diary of a quiet week." + long,
         "Letters/fruit article.txt": "How an orchard is planted." + long, "Letters/short.txt": "diary", "examples/people.txt": "SSN 219-09-9999 for the made-up person." + long, "examples/people copy.txt": "SSN 219-09-9999 for the made-up person." + long,
         "Code/tool/package.json": "{}", "Code/tool/form.txt": "Routing number: 021000021\nAccount number: 000123456789\n"}
    pdfs = {"Bank/statement.pdf": "Bank form. Routing number: 021000021 Account number: 000123456789 for the made-up person." + long, "examples/form.pdf": "SSN 219-09-9999 for the made-up person." + long, "Bank/plan.pdf": "How an orchard is paid for." + long}
    S = {"Garden/beds.txt": "garden soil seeds beds compost watering", "Garden/seeds.txt": "seeds sowing garden soil spring beds", "Kiln/glaze.txt": "kiln glaze firing clay cone shelf", "Kiln/firing.txt": "firing clay kiln cone temperature glaze",
         "Ana's Harbour/boats.txt": "harbour boats tide mooring rope wall", "Ana's Harbour/tide.txt": "tide table harbour boats mooring", "Recipes/soup.txt": "recipe soup onion stock simmer pot", "Recipes/bread.txt": "recipe bread flour oven dough",
         "one.txt": "sowing seeds garden soil beds compost", "two.txt": "clay glaze kiln firing cone", "three.txt": "mooring boats harbour tide rope", "Garden/four.txt": "onion soup recipe stock pot simmer", "Kiln/five.txt": "boats tide harbour mooring rope wall"}
    for kind, files in (("papers", P), ("loose", S)):
        for n, body in files.items():
            p = WORK / "src" / kind / n; p.parent.mkdir(parents=True, exist_ok=True); p.write_text(body)
    for n, body in pdfs.items():
        p = WORK / "src" / "papers" / n; p.parent.mkdir(parents=True, exist_ok=True); p.write_bytes(testtree.minimal_pdf(body))
def flat(d, pre=""):
    out = {}
    for k, v in d.items():
        if isinstance(v, dict) and v: out.update(flat(v, pre + k + "."))
        else: out[pre + k] = v
    return out
def with_classifier_and_meaning():
    """Tidy with the optional local classifier, and strays found by meaning: the whole sensitive report and every reason text."""
    extra_trees(); srv, url = mock_model.start()
    st = WORK / "model-settings-2"; (st / "nestora").mkdir(parents=True, exist_ok=True); keep = os.environ.get("XDG_CONFIG_HOME"); os.environ["XDG_CONFIG_HOME"] = str(st)
    (st / "nestora" / "settings.json").write_text(json.dumps({"llm": {"provider": "ollama", "endpoint": url, "ollama_url": url, "model": mock_model.CHAT, "rules_only": False}, "cluster": {"embed_model": mock_model.EMBED}, "ai": PARITY_AI}))
    asked = lambda: sorted(d["messages"][-1]["content"] for p, d in mock_model.SEEN if "chat" in p)
    try:
        for kind in ("papers", "mixed", "demo", "corpus"):
            for name, cfg, args in (("", {}, []), (", Other allowed", dict(sensitive_ai_other=True), ["--sensitive-ai-other"])):
                fresh(kind); mock_model.SEEN.clear(); ws = Workspace(R); tc = tidy.TidyConfig(sensitive_ai=True, sensitive_model=mock_model.CHAT, endpoint=url, **cfg)
                ws.tidy(tc); b, basked = plan_file(), asked(); ws.tidy(tc); b2 = plan_file()
                fresh(kind); mock_model.SEEN.clear(); run = lambda: ctl("tidy", R, "--sensitive-ai", "--sensitive-model", mock_model.CHAT, *args)
                run(); n, nasked = plan_file(), asked(); run(); n2 = plan_file()
                compare("classifier", f"{kind}{name}: whole sensitive report", flat(b["report"]["sensitive"]), flat(n["report"]["sensitive"]))
                compare("classifier", f"{kind}{name}: report from saved answers", flat(b2["report"]["sensitive"]), flat(n2["report"]["sensitive"]))
                compare("classifier", f"{kind}{name}: every proposed item", items(b), items(n))
                compare("classifier", f"{kind}{name}: texts shown to the model", dict(collections.Counter(basked)), dict(collections.Counter(nasked)))
        for kind in ("loose", "mixed", "demo", "corpus"):
            fresh(kind); Workspace(R).tidy(tidy.TidyConfig(stray=True, stray_method="embed", embed_model=mock_model.EMBED, endpoint=url)); b = items(plan_file())
            fresh(kind); ctl("tidy", R, "--stray-method", "embed"); n = items(plan_file())
            compare("strays", f"{kind}: every item, by meaning", b, n)
            why = lambda t: {k: v["why_para"] for k, v in t.items() if v["change"] == "stray"}
            if kind == "loose" and not any("next best" in v for v in why(b).values()): raise RuntimeError("the folder gives no runner-up to compare")
            compare("strays", f"{kind}: reason texts ({len(why(b))})", why(b), why(n))
    finally:
        srv.shutdown()
        if keep is None: os.environ.pop("XDG_CONFIG_HOME")
        else: os.environ["XDG_CONFIG_HOME"] = keep
def copies():
    """A full proposal goes to a separate copy and the original stays as it was."""
    fresh("demo"); before = tree(R)
    ws = Workspace(R); ws.scan(); p = ws.proposal_for("para"); ws.proposals = [p]
    ws.apply(p.id, "copy", str(WORK / "out-base")); bt = tree(WORK / "out-base")
    fresh("demo")
    ctl("apply", R, "--method", "para", "--mode", "copy", "--dest", WORK / "out-new", "--yes")
    compare("apply", "PARA to a separate copy", bt, tree(WORK / "out-new")); compare("apply", "original untouched by the copy", before, tree(R))
    fresh("demo"); ws = Workspace(R); ws.scan(); p = ws.proposal_for("para"); ws.proposals = [p]; ws.apply(p.id, "in-place"); bt = tree(R)
    fresh("demo"); ctl("apply", R, "--method", "para", "--mode", "in-place", "--yes"); compare("apply", "PARA in place", bt, tree(R)); ctl("undo", R); compare("undo", "PARA in place", before, tree(R))

for k in ("demo", "corpus", "mixed"):
    attempt("scan", k, lambda: scans(k))
    attempt("tidy", k, lambda: tidies(k))
    attempt("deep scan", k, lambda: deep(k))
attempt("tidy", "mixed strays", lambda: tidies("mixed", stray=True))
attempt("tidy", "mixed trash", lambda: tidies("mixed", identical="trash"))
attempt("tidy", "mixed keep dates", lambda: tidies("mixed", move_dates=False))
attempt("rules-first", "corpus", corpus_rules)
attempt("corpus", "same files", corpus_tree)
attempt("naming", "presets", namings)
attempt("partition", "modes", parts)
attempt("apply", "copy and in place", copies)
attempt("models", "pretend local model", with_models)
attempt("classifier", "classifier and meaning", with_classifier_and_meaning)
s = sum(r["same"] for r in RESULTS)
print(f"\n{s} of {len(RESULTS)} comparisons are the same; {len(RESULTS) - s} differ")
pathlib.Path(a.out).write_text(json.dumps(dict(same=s, total=len(RESULTS), results=RESULTS), indent=1, ensure_ascii=False))
sys.exit(0 if s == len(RESULTS) else 1)
