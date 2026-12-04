"""Build the real read-only usage index once, then measure an unchanged-log refresh.
Generated files are the same statistics cache used by DBoard; no skill/configuration files change.
"""
from pathlib import Path
import json, subprocess, time, os, tempfile
from test_skill_usage import M

HOME=Path.home()
CACHE=HOME/"Library/Application Support/DBoard/SkillUsage/v1"
CACHE.mkdir(parents=True,exist_ok=True)
SOURCE=(Path(__file__).resolve().parent.parent/"Sources/SkillUsageCollector.swift").read_text().split('static let source = #"""',1)[1].split('"""#',1)[0]
HOST=json.loads((HOME/".skills/cloudcli-bridge.json").read_text())["expectedHost"]
summaries={}
report={}
def save(path,data):
    temporary=path.with_suffix(".tmp")
    temporary.write_text(json.dumps(data,separators=(",",":")))
    os.replace(temporary,path)

for agent in ["Qwen","Pi","Qoder CN","CloudCLI","OpenCodeCLI"]:
    path=CACHE/(agent.lower().replace(" ","-")+".json")
    state=json.loads(path.read_text()) if path.exists() else {}
    started=time.perf_counter();total=0;passes=0
    while True:
        if agent in ["CloudCLI","OpenCodeCLI"]:
            machine="cloudcli" if agent=="CloudCLI" else "opencodecli"
            result=subprocess.run([str(HOME/".local/bin/hc"),"exec","--on",machine,"--timeout","15","--stdin",
                                   "python3","-c",SOURCE,agent,HOST],input=json.dumps(state),capture_output=True,text=True,timeout=25)
            if result.returncode: raise RuntimeError(agent+" collection failed")
            state=json.loads(result.stdout)
        else:
            state=M["collect"](agent,state,HOME)
        total+=state.get("bytesRead",0);passes+=1
        if not state["hasMore"]:break
        if passes>300:raise RuntimeError("index did not converge")
    cold=time.perf_counter()-started
    save(path,state);summaries[agent]=state["summary"]
    start=time.perf_counter()
    if agent not in ["CloudCLI","OpenCodeCLI"]:
        warm=M["collect"](agent,state,HOME);warm_ms=(time.perf_counter()-start)*1000;warm_bytes=warm.get("bytesRead",0)
    else:warm_ms=None;warm_bytes=None
    counts=state["summary"]["counts"]
    report[agent]={"passes":passes,"coldSeconds":round(cold,3),"bytesIndexed":total,"warmMilliseconds":round(warm_ms,3) if warm_ms is not None else None,
                   "warmBytesRead":warm_bytes,"calls":sum(v["calls"] for v in counts.values()),"reads":sum(v["reads"] for v in counts.values()),
                   "failures":sum(v["failures"] for v in counts.values()),"independentRemoteSkills":len(state["summary"]["skills"]),"cacheBytes":path.stat().st_size}
    print(json.dumps({agent:report[agent]},ensure_ascii=True),flush=True)
save(CACHE/"summary.json",{"agents":summaries})
Path("/Users/zz/work/code/outputs/dboard-skills-usage-performance.json").write_text(json.dumps(report,indent=2)+"\n")
