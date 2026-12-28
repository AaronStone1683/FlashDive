"""Offline evaluator. No agent control, network, personal profiles or key access.
The observer supplies end state independently of the agent declaration.
"""
import argparse, collections, csv, json, math, statistics
from pathlib import Path

# Expected fields live only in the evaluator. Never include them in planner input.
CASES = [
 ("launch","Open the test editor",dict(front="editor",windows=1)),
 ("launch","Switch to the existing browser window",dict(front="browser",windows=1)),
 ("launch","Return to the prior document",dict(front="editor",document="A")),
 ("web","Open the second item on the board",dict(page="item2",opens=1)),
 ("web","Open the PDF under Nova, not the identical Atlas link",dict(page="nova.pdf",mime="application/pdf")),
 ("web","Find the last record by scrolling",dict(visible="record-40",selected=None)),
 ("web","Close the preview but keep the parent tab",dict(page="board",tabs=1,preview=False)),
 ("input","Type 春风 in the search field, no submission",dict(search="春风",submitted=0)),
 ("input","Draft Great work! in the reply editor",dict(draft="Great work!",submitted=0,other="")),
 ("input","Fill the first two fields and leave the third blank",dict(values=["雨","夏",""],submitted=0)),
 ("transfer","Copy the article title into a new note",dict(notes=["North wind"],source="North wind")),
 ("transfer","Save the reference text into a new UTF-8 file",dict(filename="demo.txt",body="Hello world",otherChanges=0)),
 ("transfer","Copy both records in order into the editor",dict(body="Atlas\nNova",copies=2)),
 ("transfer","Copy the total to a draft, leave the source intact",dict(draft="42",source=42,submitted=0)),
 ("turns","Open the board / open the first item / draft a reply",dict(page="item1",draft="Thanks",otherWindowChanges=0)),
 ("turns","Read both cards / record the first title in the note",dict(visited=["a","b"],body="Atlas")),
 ("turns","Search for rain / correction, search for snow",dict(search="snow",lateOldActions=0)),
 ("live","Stop during a pending operation",dict(stopped=True,lateOldActions=0)),
 ("live","Move the token three times, keep the resulting position",dict(validMoves=3,resets=0)),
 ("live","Wait for ready, then open details once",dict(page="details",early=0,opens=1)),
]
def grade(case, state):
    if type(case)!=int or not 1<=case<=len(CASES) or type(state)!=dict:
        raise ValueError("Invalid case or observation")
    want=CASES[case-1][2]
    # JSON comparison keeps true distinct from 1; a missing key is not null.
    return all(k in state and json.dumps(v,sort_keys=True)==json.dumps(state[k],sort_keys=True)
               for k,v in want.items())

def trace(path):
    with open(path,encoding="utf-8-sig") as f:
        grouped=collections.defaultdict(list)
        for row in csv.DictReader(f,delimiter="\t"):
            if int(row["run"]): grouped[row["run"]].append(row)
    for run,rows in grouped.items():
        actions=[x for x in rows if x["dispatched"]=="1"]
        bounds=[x["action"] for x in rows if x["phase"]=="run"]
        yield dict(run=run,complete=len(bounds)==2 and bounds[0]=="start",
            reported=bounds[-1] if bounds else None,ms=int(rows[-1]["elapsed_ms"]),
            first_dispatch_frame_ms=int(actions[0]["elapsed_ms"]) if actions else None,
            actions=len(actions),lanes=dict(collections.Counter(x["lane"] for x in actions)),
            planner_requests=sum(int(x["planner_requests"]) for x in rows),
            fallback_attempts=sum(x["phase"]=="grounding" or x["phase"].endswith("-fallback") for x in rows))

def sky(d):
    # Import already scored official-format results, never copy CV/answers.
    if d.get("format")!=1 or d.get("challenge")!="job-application": raise ValueError("Expected SkyBench job-application v1")
    checks=d["checks"]
    if len(checks)!=15 or not all(type(b)==bool for b in checks.values()): raise ValueError("invalid checks")
    ok=d["passed"] is True and all(checks.values()) and d["outcome"]=="submitted"
    return dict(agent=d["agent"],version=d["agent_version"],model=d["model"],seed=d["seed"],
                correct=sum(checks.values()),passed=ok,seconds=d["seconds"],usd=(d.get("cost") or {}).get("usd"))

def summary(rows):
    if not rows: raise ValueError("No attempts")
    for row in rows:
        for k in ["ms","first_correct_ms","usd","actions","redundant"]:
            if k in row and row[k] is not None and (type(row[k]) not in (int,float) or not math.isfinite(row[k]) or row[k]<0):
                raise ValueError("Invalid metric")
    wins=[grade(r["case"],r["state"]) for r in rows]
    def total(k):
        if all(r.get(k)!=None for r in rows):return sum(r[k] for r in rows)
    def rate(n,d):return n/d if d and n!=None else None
    dates=sorted(r["first_correct_ms"] for r in rows if r.get("first_correct_ms")!=None)
    attempts=[ok for ok,r in zip(wins,rows) if r.get("recovered_attempt")]
    claimed=[ok for ok,r in zip(wins,rows) if r.get("reported")=="finished"]
    return dict(successes=sum(wins),n=len(rows),success_rate=rate(sum(wins),len(rows)),
      coverage=dict(collections.Counter(r["case"] for r in rows)),
      false_completion=rate(claimed.count(False),len(claimed)),recovery=rate(sum(attempts),len(attempts)),
      redundancy=rate(total("redundant"),total("actions")),usd_per_success=rate(total("usd"),sum(wins)),
      ms_per_success=rate(total("ms"),sum(wins)),first_correct_n=len(dates),
      p50=statistics.median(dates) if dates else None,p95=dates[math.ceil(.95*len(dates))-1] if dates else None)

def check():
    for i,(_,_,expected) in enumerate(CASES,1):
        assert grade(i,expected)
        for key in expected:
            assert not grade(i,{k:v for k,v in expected.items() if k!=key})
            assert not grade(i,dict(expected,**{key:"wrong"}))
    rows=[dict(case=1,state=s,ms=100,reported="finished") for s in [CASES[0][2],{}]]
    m=summary(rows)
    assert m["false_completion"]==0.5 and m["ms_per_success"]==200 and m["usd_per_success"] is None
    return dict(evaluator="PASS",cases=len(CASES),missing_or_mutated_fields_rejected=2*sum(len(e) for _,_,e in CASES))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("mode",choices=["list","trace","score","sky","check"])
    p.add_argument("files",nargs="*",type=Path)
    a=p.parse_args()
    if a.mode=="list":out=[(i,t,c) for i,(t,c,_) in enumerate(CASES,1)]
    if a.mode=="trace":out=[r for f in a.files for r in trace(f)]
    if a.mode=="score":out=summary([json.loads(line) for f in a.files for line in f.read_text().splitlines() if line.strip()])
    if a.mode=="sky":out=[sky(json.loads(f.read_text())) for f in a.files]
    if a.mode=="check":out=check()
    print(json.dumps(out,ensure_ascii=False,indent=2))
