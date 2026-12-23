#!/bin/bash
# Task-local compatibility wrapper for kimi-webbridge screenshot.sh.
# Some daemon builds return a saved image path, others inline base64.
# Keep payloads out of the agent context; use the existing authorized daemon.
set -euo pipefail
session=''; output=''; format=jpeg; quality=65
while getopts 's:o:f:q:' arg; do
  case "$arg" in s) session=$OPTARG;;o) output=$OPTARG;;f) format=$OPTARG;;q) quality=$OPTARG;;esac
done
[[ -n "$output" && -n "$session" ]]
python3 - "$session" "$output" "$format" "$quality" <<'PY'
import base64,json,sys,urllib.request
from pathlib import Path
session,dest,fmt,quality=sys.argv[1:]
op=urllib.request.build_opener(urllib.request.ProxyHandler({}))
req=urllib.request.Request('http://127.0.0.1:10086/command',json.dumps({'session':session,'action':'screenshot','args':{'format':fmt,'quality':int(quality)}}).encode(),{'Content-Type':'application/json'})
with op.open(req,timeout=25) as r:obj=json.load(r)
if not obj.get('ok'):raise SystemExit('Screenshot daemon failed')
data=obj.get('data',{})
if isinstance(data.get('path'),str):
 p=Path(data['path'])
 if not p.is_file() or p.stat().st_size>30000000:raise SystemExit('Invalid screenshot asset')
 raw=p.read_bytes()
elif isinstance(data.get('data'),str):raw=base64.b64decode(data['data'],validate=True)
else:raise SystemExit('Unsupported screenshot response shape')
if not (raw.startswith(b'\xff\xd8\xff') or raw.startswith(b'\x89PNG\r\n\x1a\n')):raise SystemExit('Screenshot was not a PNG/JPEG')
p=Path(dest);p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(raw);print(str(p))
PY
