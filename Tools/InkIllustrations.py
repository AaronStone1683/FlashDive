"""Build FlashDive's offline vector catalog. python3 -m pip install fonttools
Pass the @iconify-json/fluent-emoji-flat 1.2.6 .tgz from npm. No runtime dependency.
Only simple paths are included. Never execute scripts or load external SVG assets.
"""
import base64, hashlib, json, sys, tarfile
from pathlib import Path
from xml.etree import ElementTree as ET
from fontTools.svgLib.path import parse_path
from fontTools.pens.recordingPen import RecordingPen

archive = Path(sys.argv[1])
digest = "RY47RgPb47fYUiyrA64sIOL0+UU02s29sXpNBbIQRBUlPlfNFTKUmZDERGuxDs/7yNGWqQYvuaSYM1M4fRXlUw=="
if hashlib.sha512(archive.read_bytes()).digest() != base64.b64decode(digest):
    sys.exit("Expected @iconify-json/fluent-emoji-flat 1.2.6")
with tarfile.open(archive) as package:
    names = json.load(package.extractfile("package/chars.json"))
    icons = json.load(package.extractfile("package/icons.json"))["icons"]

commands = {"moveTo":0, "lineTo":1, "curveTo":2, "qCurveTo":3, "closePath":4, "endPath":4}
def convert(body):
    rows = []
    tree = ET.fromstring("<svg>" + body + "</svg>")
    for node in tree.iter():
        for child in node:
            if "fill" not in child.attrib: child.set("fill",node.get("fill",""))
        if "transform" in node.attrib or node.tag not in ("svg", "g", "path"):
            return
        if node.tag != "path": continue
        fill = node.get("fill", "")
        if len(fill) == 4 and fill.startswith("#"): fill = "#" + "".join(x*2 for x in fill[1:])
        if len(fill) != 7 or not fill.startswith("#") or node.get("stroke"): return
        row = [int(fill[1:], 16), int(node.get("fill-rule")=="evenodd")]
        pen = RecordingPen()
        try: parse_path(node.get("d"), pen)
        except (AttributeError, ValueError, IndexError): return
        for op, pts in pen.value:
            row.append(commands[op])
            for point in pts: row.extend(round(n*100) for n in point)
        rows.append(row)
    if 0 < len(rows) <= 36 and sum(map(len,rows)) <= 4800: return rows

catalog = {}
for code, name in names.items():
    if name not in icons or "-" in code or len(code)<4: continue
    rows = convert(icons[name]["body"])
    if rows: catalog[code] = rows
output = Path(__file__).resolve().parents[1] / "Assets" / "Sketches.json"
output.write_text(json.dumps(catalog, separators=(",",":"), sort_keys=True))
print(len(catalog), output.stat().st_size)
