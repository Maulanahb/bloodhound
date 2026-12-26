"""Check the audit contract against the local server from run-tests.sh."""
from copy import deepcopy
import json
import os
import shutil
from pathlib import Path
import subprocess
import sys

scripts = Path(__file__).resolve().parents[1] / "skills/bloodhound/scripts"
base_url, work_dir, dead_port = sys.argv[1:]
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

def audit(page, name, strict=True, shots=False, shell="sh", env=None):
    path = work / name
    url = f"http://127.0.0.1:{dead_port}/" if page == "unreachable" else f"{base_url}/{page}.html"
    if shell == "sh":
        cmd = ["sh", str(scripts / "audit.sh"), "--sarif", "--settle-ms", "200"]
        if strict:
            cmd.append("--fail-on-warnings")
        if not shots:
            cmd.append("--no-screenshots")
        cmd.extend([url, str(path)])
    else:
        cmd = [shell, "-NoProfile", "-File", str(scripts / "audit.ps1"),
               "-Url", url, "-OutDir", str(path), "-Sarif", "-SettleMs", "200"]
        if strict:
            cmd.append("-FailOnWarnings")
        if not shots:
            cmd.append("-NoScreenshots")
    run = subprocess.run(cmd, capture_output=True, text=True, env=env)
    assert (path / "report.json").exists(), (page, run.stderr, run.stdout)
    report = json.loads((path / "report.json").read_text(encoding="utf-8"))
    sarif = json.loads((path / "report.sarif").read_text(encoding="utf-8"))
    assert not list(path.glob(".audit-merge*"))
    return run.returncode, report, sarif["runs"][0], run.stdout


cases = {
    "mobile": ("BH016", ["mobile-light"]),
    "dark": ("BH014", ["desktop-dark"]),
    "language": ("BH006", ["desktop-light", "desktop-dark", "mobile-light"]),
}
for page, (rule, ids) in cases.items():
    for strict in (True, False):
        rc, report, sarif, summary = audit(page, page, strict=strict)
        assert rc == int(strict) and report["ok"] is True, (page, rc, summary)
        assert len(report["findings"]) == len(report["warnings"]) == len(sarif["results"]) == 1
        finding, result = report["findings"][0], sarif["results"][0]
        assert result["ruleId"] == finding["ruleId"] == rule
        assert result["properties"]["passes"] == finding["passes"] == ids
        assert finding["message"] in summary and report["screenshots"] == []
        if page == "mobile":
            assert report["a11y"]["contrast"]["totalFailCount"] == 0
            assert report["coverage"]["passes"][2]["contrast"]["failCount"] == 1
        if page == "dark":
            assert finding["evidence"]["overflowPx"] > 0
print("PASS: audit strict/default gates, single-pass regressions and deduplication")

# Verify TMPDIR with spaces, # and % encodes cleanly into file:// merge URIs.
special_tmp = work / "tmp #1 50%"
special_tmp.mkdir()
tmp_env = dict(os.environ, TMPDIR=str(special_tmp))
rc, report, sarif, _ = audit("mobile", "special-tmp", strict=True, env=tmp_env)
assert rc == 1 and report["ok"] is True and report["findings"][0]["ruleId"] == "BH016", (rc, report)
print("PASS: POSIX merge URI preserves spaces, # and % in TMPDIR")

# Inject failures at the CLI boundary after a success in the same output directory.
shim = work / "blood-browser"
shim.write_text("""#!/bin/sh
case "$FAULT:$1:$*" in
  mobile:render:*390x844*) echo '{"data":{}}'; exit 0 ;;
  png:render:*390x844*) echo '{"data":{"screenshot":{"base64":"bad"}}}'; exit 0 ;;
  count:eval:*warningCount*) exit 5 ;;
  report:eval:*__AUDIT.report*) echo null; exit 0 ;;
esac
exec "$REAL_BROWSER" "$@"
""", encoding="utf-8")
shim.chmod(0o700)
for fault in ("mobile", "png", "count", "report"):
    env = dict(os.environ, REAL_BROWSER=shutil.which("blood-browser"), FAULT=fault,
               PATH=str(work) + os.pathsep + os.environ["PATH"])
    assert audit("clean-dark", "stale", shots=True)[0] == 0
    rc, fatal, sarif, stdout = audit("clean-dark", "stale", shots=(fault in ("png", "count")), env=env)
    assert rc == 6 and fatal["ok"] is False and fatal["exitCode"] == 6, (fault, rc, fatal)
    assert [r["ruleId"] for r in sarif["results"]] == ["BH000"]
    assert not list((work / "stale").glob("*.png")), (fault, list((work / "stale").glob("*.png")))
    assert stdout == "", (fault, stdout)
# Fresh output directory must also stay free of partial/0-byte PNGs on capture failure.
png_env = dict(os.environ, REAL_BROWSER=shutil.which("blood-browser"), FAULT="png",
               PATH=str(work) + os.pathsep + os.environ["PATH"])
rc, fatal, sarif, stdout = audit("clean-dark", "fresh-png-fault", shots=True, env=png_env)
assert rc == 6 and fatal["ok"] is False and stdout == ""
assert not list((work / "fresh-png-fault").glob("*.png"))
print("PASS: audit failures replace stale success artifacts and leave no partial PNGs")

def normalized(output):
    rc, report, scan, _ = output
    report.pop("renderMs", None)
    report["screenshots"] = [Path(path).name for path in report["screenshots"]]
    # The operating system supplies the fatal error text.
    if not report["ok"]:
        assert len(scan["results"]) == 1 and scan["results"][0]["ruleId"] == "BH000"
        return rc, report["exitCode"], report["errorKind"], scan["results"][0]["level"]
    return rc, report, scan


if shutil.which("pwsh"):
    for page in (*cases, "clean-dark", "buggy", "date", "injection", "unreachable"):
        shots = page == "clean-dark"
        unix = normalized(audit(page, "shell #1 50%", shots=shots))
        ps = normalized(audit(page, "pwsh #1 50%", shots=shots, shell="pwsh"))
        assert unix == ps, (page, unix, ps)
        if page == "unreachable":
            assert unix[:3] == (4, 4, "load_or_network_error")
            continue
        assert unix[1]["ok"], (page, unix)
        if page == "date":
            assert unix[1]["seo"]["title"] == "2026-01-01T00:00:00Z"
        if shots:
            assert len(unix[1]["screenshots"]) == 3
    print("PASS: parity between native POSIX and PowerShell reports")
else:
    print("SKIP: native PowerShell parity (pwsh unavailable)")
