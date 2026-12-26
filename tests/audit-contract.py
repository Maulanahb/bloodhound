"""Check the audit contract against the local server from run-tests.sh."""
from copy import deepcopy
import json
from pathlib import Path
import subprocess
import sys

scripts = Path(__file__).resolve().parents[1] / "skills/bloodhound/scripts"
base_url, work_dir = sys.argv[1:]
work = Path(work_dir)
checks = (scripts / "audit-checks.js").read_text(encoding="utf-8").replace("\n", " ")


def render(page, *args):
    raw = subprocess.check_output([
        "blood-browser", "render", "--outputs", "data", "--timings", "--json",
        "--script", checks, *args, f"{base_url}/{page}.html",
    ])
    envelope = json.loads(raw)
    data = envelope["data"]["data"]
    assert [o["message"] for o in data["observations"]] == data["warnings"]
    return envelope


def observations(envelope):
    return envelope["data"]["data"]["observations"]


clean = render("clean-dark")
assert observations(clean) == []
buggy = observations(render("buggy", "--settle-ms", "200"))
assert {"BH005", "BH008", "BH013"} <= {o["ruleId"] for o in buggy}
contrast = next(o for o in observations(render("contrast")) if o["ruleId"] == "BH016")
assert contrast["kind"] == "contrast-light" and contrast["evidence"]["samples"][0]["ratio"] < 4.5
controls = render("clean-dark", "--html", "<button></button>" * 7)
buttons = next(o for o in observations(controls) if o["ruleId"] == "BH011")
assert buttons["evidence"]["count"] == 7 and len(buttons["evidence"]["samples"]) == 5
print("PASS: structured detector observations")


def merge(envelopes):
    meta = dict(outAbs=str(work), reportPath="report.json", sarifPath="report.sarif",
                screenshots=[], failOnWarnings=True, emitSarif=True, version="test")
    harness = work / "contract.html"
    blocks = dict(zip(("dl", "dd", "ml"), envelopes), meta=meta)
    html = '<!doctype html><meta charset="utf-8"><pre id="summary"></pre>'
    for name, value in blocks.items():
        payload = json.dumps(value).replace("<", "\\u003c")
        html += f'<script id="{name}" type="application/json">{payload}</script>'
    source = (scripts / "audit-report.js").read_text(encoding="utf-8")
    harness.write_text(html + "<script>" + source + "</script>", encoding="utf-8")
    proc = subprocess.run(["blood-browser", "eval", harness.as_uri(), "--script",
                           "window.__AUDIT || null"], capture_output=True, text=True)
    return json.loads(proc.stdout) if proc.returncode == 0 else None



passes = [deepcopy(clean) for _ in range(3)]
assert merge(passes)["report"]["findings"] == []
for index, envelope in enumerate(passes):
    envelope["notes"] = ["noindex missing alt </ScRiPt>", "noindex missing alt </ScRiPt>"]
    observations(envelope).extend([
        dict(ruleId="BH006", kind="lang-missing", message=f"Missing language {index}",
             evidence=dict(count=1, samples=[])),
        dict(ruleId="BH011", kind="button-name", message="1 unlabeled button(s)",
             evidence=dict(count=1, samples=["button#mobile" if index == 2 else "button#desktop"])),
    ])
passes[2]["status"] = 503
for kind in ("h1-multiple", "heading-skip"):
    observations(passes[0]).append(dict(ruleId="BH008", kind=kind, message="Heading",
                                        evidence=dict(count=1, samples=[])))
bundle = merge(passes)
assert bundle == merge(passes)
report = bundle["report"]
results = bundle["sarif"]["runs"][0]["results"]
groups = report["findings"]
assert report["schemaVersion"] == "1.0"
assert groups[0]["passes"] == ["desktop-light", "desktop-dark", "mobile-light"]
assert sum(f["ruleId"] == "BH011" for f in groups) == 2
assert sum(f["ruleId"] == "BH008" for f in groups) == 2
assert [r["ruleId"] for r in results if "noindex missing alt" in r["message"]["text"]] == ["BH017"]
assert groups[-1]["severity"] == "note"
http = next(f for f in groups if f["ruleId"] == "BH001")
assert http["passes"] == ["mobile-light"] and http["evidence"]["samples"] == [503]
assert [r["ruleId"] for r in results] == [f["ruleId"] for f in groups]
assert bundle["warningCount"] == len(report["warnings"]) == len(groups) == 7
observations(passes[2])[0]["kind"] = "unrecognized"
assert merge(passes) is None
print("PASS: shared report grouping, status, note identity and validation")
