import json
import subprocess
import sys

raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
data = json.loads(raw)["devices"]

best = None
for runtime, devices in data.items():
    for dev in devices:
        if not dev.get("isAvailable") or not dev["name"].startswith("iPhone"):
            continue
        if "iOS-18" in runtime:
            score = 3
        elif "iOS-17" in runtime:
            score = 2
        elif "iOS-16" in runtime:
            score = 1
        else:
            score = 0
        if best is None or score > best[0]:
            best = (score, runtime, dev["name"], dev["udid"])

if best is None:
    sys.exit("no iPhone simulator available")

print(best[1], best[2], best[3])
open("/tmp/udid", "w").write(best[3])
