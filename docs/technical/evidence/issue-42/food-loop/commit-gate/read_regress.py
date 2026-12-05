import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8-sig") as handle:
    data = json.load(handle)

print("head:", data.get("head"))
print("godot:", data.get("godot"))
print("isolation:", data.get("isolation"))
print("total=%s failed=%s" % (data.get("total"), data.get("failed")))
for item in data.get("results", []):
    print("%-12s exit=%-2s %s" % (item["name"], item["exit"], item["summary"][:110]))
