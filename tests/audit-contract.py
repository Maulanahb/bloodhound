"""Check the audit contract against the local server from run-tests.sh."""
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
