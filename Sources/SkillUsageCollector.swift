import Foundation

enum SkillUsageCollector {
    static let source = #"""
import os, sys, json, re, time, hashlib, sqlite3, tempfile, subprocess, shlex, ast
from pathlib import Path
MAX_SEEN = 256
MAX_RECORD = 16*1024*1024

def count_add(counts,name,metric,timestamp=None,amount=1):
    if not isinstance(name,str) or not name or len(name)>160: return
    entry=counts.setdefault(name,{"calls":0,"reads":0,"failures":0,"last":None})
    entry[metric]=max(0,entry.get(metric,0)+amount)
    if isinstance(timestamp,str) and (not entry.get("last") or timestamp>entry["last"]): entry["last"]=timestamp

def skill_name(path):
    if not isinstance(path,str) or not path.replace("\\","/").endswith("/SKILL.md"): return None
    return path.replace("\\","/").split("/")[-2]

def js_calls(source):
    # Quoted documents/comments are not tool executions.
    pattern=r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|\x60(?:\\.|[^\x60\\])*\x60|[A-Za-z_$][\w$]*|[{}().,:]'
    tokens=[]
    for match in re.finditer(pattern,source):
        value=match.group(0)
        if value.startswith("//") or value.startswith("/*"): continue
        if value[0] in "\"'"+chr(96):
            try: decoded=json.loads(value) if value[0]=='"' else ast.literal_eval(value)
            except Exception: decoded=None
            tokens.append(("string",decoded))
        else: tokens.append(("code",value))
    out=[]
    for i,token in enumerate(tokens):
        if token[0]!="code" or token[1] not in {"mcp__local__read_file","read_file","exec_command","mcp__local__bash"}: continue
        if tokens[i+1:i+3]!=[("code","("),("code","{")]: continue
        depth=1; fields={}; j=i+3
        while j<len(tokens) and depth:
            kind,value=tokens[j]
            if kind=="code" and value=="{": depth+=1
            if kind=="code" and value=="}": depth-=1
            if depth==1 and value in ["path","file_path","cmd","command"] and tokens[j+1:j+2]==[("code",":")]:
                if j+2<len(tokens) and tokens[j+2][0]=="string": fields[value]=tokens[j+2][1]
            j+=1
        out.append((token[1],fields))
    return out

def read_targets(name,args):
    args=args if isinstance(args,dict) else {}
    if name in ["read","read_file"] or name.endswith("read_file"):
        result=skill_name(args.get("path",args.get("file_path")))
        return [result] if result else []
    if name in ["bash","exec_command","run_shell_command"] or name.endswith("__bash"):
        try: parts=shlex.split(args.get("command",args.get("cmd","")))
        except (ValueError,TypeError): return []
        if parts and parts[0] in ["cat","/bin/cat"]: return [n for n in (skill_name(x) for x in parts[1:]) if n]
    return []

def consume_record(agent,record,cursor):
    counts=cursor.setdefault("counts",{}); seen=cursor.setdefault("seen",[]); known=set(seen); pending=cursor.setdefault("pending",{})
    def add(key,name,metric,timestamp):
        if not name or key in known: return
        count_add(counts,name,metric,timestamp); seen.append(key); known.add(key)
    timestamp=record.get("timestamp")
    if agent=="Qwen":
        message=record.get("message",{})
        for part in message.get("parts",[]) if isinstance(message,dict) else []:
            call=part.get("functionCall",{}); response=part.get("functionResponse",{})
            if record.get("type")=="assistant" and call:
                name=call.get("name",""); args=call.get("args",{})
                call_id=call.get("id") or record.get("uuid") or hashlib.sha256(json.dumps(call).encode()).hexdigest()
                if name=="skill":
                    skill=args.get("skill",args.get("name")); add(call_id+":call",skill,"calls",timestamp)
                    if skill: pending[call_id]=skill
                for skill in read_targets(name,args): add(call_id+":read:"+skill,skill,"reads",timestamp)
            if response.get("name")=="skill":
                call_id=response.get("id"); skill=pending.pop(call_id,None)
                if record.get("toolCallResult",{}).get("status") in ["error","failed","failure"]: add(str(call_id)+":error",skill,"failures",timestamp)
    elif agent=="Pi":
        message=record.get("message",{})
        for call in message.get("content",[]) if isinstance(message,dict) and isinstance(message.get("content"),list) else []:
            if not isinstance(call,dict) or call.get("type")!="toolCall": continue
            call_id=call.get("id") or record.get("id") or hashlib.sha256(json.dumps(call).encode()).hexdigest()
            for skill in read_targets(call.get("name",""),call.get("arguments",{})): add(str(call_id)+":read:"+skill,skill,"reads",timestamp)
    elif agent=="CloudCLI":
        payload=record.get("payload",{})
        if not isinstance(payload,dict) or payload.get("type") not in ["function_call","custom_tool_call"]: return
        name=payload.get("name",""); raw=payload.get("arguments",payload.get("input",""))
        call_id=payload.get("call_id") or payload.get("id") or hashlib.sha256(str(raw).encode()).hexdigest()
        try: args=json.loads(raw) if isinstance(raw,str) else raw
        except (ValueError,TypeError): args={}
        if name=="skill" and isinstance(args,dict): add(str(call_id)+":call",args.get("skill",args.get("name")),"calls",timestamp)
        targets=read_targets(name,args)
        if name in ["exec","functions.exec"] and isinstance(raw,str):
            source=raw if payload.get("type")=="custom_tool_call" else args.get("code",args.get("js_source","")) if isinstance(args,dict) else ""
            for tool,fields in js_calls(source): targets.extend(read_targets(tool,fields))
        for skill in set(targets): add(str(call_id)+":read:"+skill,skill,"reads",timestamp)
    cursor["seen"]=seen[-MAX_SEEN:]
    if len(pending)>MAX_SEEN: cursor["pending"]=dict(list(pending.items())[-MAX_SEEN:])

def scan_logs(agent,state,paths,budget=8*1024*1024):
    files=state.setdefault("files",{}); used=0; has_more=False
    ordered=sorted(set(str(Path(p).resolve()) for p in paths),key=lambda p:Path(p).stat().st_mtime,reverse=True)
    for name in ordered:
        path=Path(name); stat=path.stat(); identity=str(stat.st_dev)+":"+str(stat.st_ino); old=files.get(name,{})
        if old.get("identity")==identity and old.get("mtime")==stat.st_mtime_ns and old.get("offset")==stat.st_size: continue
        with path.open("rb") as stream:
            prefix_length=old.get("prefixLength",min(4096,stat.st_size)) or min(4096,stat.st_size)
            prefix=hashlib.sha256(stream.read(prefix_length)).hexdigest() if prefix_length else None
            reset=old.get("identity")!=identity or stat.st_size<old.get("offset",0)
            if old.get("prefix") and prefix and old["prefix"]!=prefix: reset=True
            cursor={"offset":0,"counts":{},"seen":[],"pending":{}} if reset else old
            cursor["identity"]=identity; cursor["prefix"]=prefix; cursor["prefixLength"]=prefix_length; offset=cursor.get("offset",0)
            if used>=budget and offset<stat.st_size:
                has_more=True; files[name]=cursor; continue
            stream.seek(offset); data=stream.read(min(max(1,budget-used),MAX_RECORD)); cut=data.rfind(b"\n")
            if cut<0 and data and offset+len(data)<stat.st_size:
                data+=stream.readline(max(0,MAX_RECORD-len(data))); cut=data.rfind(b"\n")
            if cut>=0:
                for line in data[:cut+1].splitlines():
                    if b"SKILL.md" not in line and b'"skill"' not in line: continue
                    try: record=json.loads(line)
                    except (ValueError,UnicodeError): continue
                    if isinstance(record,dict):
                        try: consume_record(agent,record,cursor)
                        except (ValueError,TypeError,AttributeError,KeyError): continue
                cursor["offset"]=offset+cut+1; used+=cut+1
            elif len(data)>=MAX_RECORD:
                while data and not data.endswith(b"\n"): data=stream.readline(65536)
                cursor["offset"]=stream.tell(); cursor["oversized"]=cursor.get("oversized",0)+1; used+=MAX_RECORD
            cursor["mtime"]=stat.st_mtime_ns; files[name]=cursor
            # Do not busy-loop on an incomplete last line.
            if stream.tell()<stat.st_size or (cursor["offset"]<stat.st_size and used>=budget): has_more=True
    return used,has_more

def aggregate(state):
    total={}
    sources=[f.get("counts",{}) for f in state.get("files",{}).values()]+[state.get("nativeCounts",{}),state.get("db",{}).get("counts",{})]
    for counts in sources:
        for name,value in counts.items():
            total.setdefault(name,{"calls":0,"reads":0,"failures":0,"last":value.get("last")})
            for metric in ["calls","reads","failures"]:
                amount=value.get(metric,0)
                if amount: count_add(total,name,metric,value.get("last"),amount)
    return total

def opencode_batch(state,database,limit=10000):
    db=state.setdefault("db",{}); conn=sqlite3.connect("file:"+str(database)+"?mode=ro",uri=True,timeout=1)
    try:
        stat=database.stat(); identity=str(stat.st_dev)+":"+str(stat.st_ino)
        maximum=conn.execute("SELECT COALESCE(MAX(rowid),0) FROM part").fetchone()[0]
        if db.get("identity")!=identity or maximum<db.get("rowid",0):
            db.clear(); db.update({"rowid":0,"counts":{},"seen":[],"pending":[]})
        db["identity"]=identity; counts=db.setdefault("counts",{}); seen=db.setdefault("seen",[]); known=set(seen); pending=set(db.get("pending",[])); pending_counted=db.setdefault("pendingCounted",{})
        def consume(part_id,data):
            try: part=json.loads(data)
            except ValueError: return
            if part.get("type")!="tool" or part.get("tool")!="skill": return
            stage=part.get("state",{}); name=stage.get("input",{}).get("name"); stamp=stage.get("time",{}).get("start")
            timestamp=time.strftime("%Y-%m-%dT%H:%M:%SZ",time.gmtime(stamp/1000)) if isinstance(stamp,(int,float)) else None
            if name and part_id not in known and not pending_counted.get(part_id):
                count_add(counts,name,"calls",timestamp); seen.append(part_id); known.add(part_id)
            if name and stage.get("status")=="error" and part_id+":error" not in known:
                count_add(counts,name,"failures",timestamp); seen.append(part_id+":error"); known.add(part_id+":error")
            if stage.get("status") not in ["completed","error"] or not name:
                pending.add(part_id)
                if name: pending_counted[part_id]=True
            else:
                pending.discard(part_id); pending_counted.pop(part_id,None)
        rows=conn.execute("""SELECT rowid,id,CASE WHEN data LIKE '%"skill"%' THEN data ELSE NULL END
                             FROM part WHERE rowid>? ORDER BY rowid LIMIT ?""",(db.get("rowid",0),limit))
        for rowid,part_id,data in rows:
            if data: consume(part_id,data)
            db["rowid"]=rowid
        ids=list(pending)[:128]
        if ids:
            for part_id,data in conn.execute("SELECT id,data FROM part WHERE id IN ("+",".join("?" for _ in ids)+")",ids): consume(part_id,data)
        db["seen"]=seen[-1024:]; db["pending"]=list(pending)[-128:]
        db["pendingCounted"]={key:value for key,value in pending_counted.items() if key in db["pending"]}
        return db.get("rowid",0)<maximum
    finally: conn.close()

def metadata(path,category):
    text=path.read_text(errors="replace"); header=text.split("---",2)[1] if text.startswith("---") and text.count("---")>=2 else ""
    name=re.search(r"(?m)^name:\s*[\"']?([^\"'\n]+)",header); desc=re.search(r"(?m)^description:\s*(.*)",header)
    return {"name":name.group(1).strip() if name else path.parent.name,"description":(desc.group(1).strip().strip("\"'") if desc else "")[:400],
            "path":str(path),"category":category,"content":None}

def cloud_homes(home):
    values=[Path(os.environ["CODEX_HOME"])] if os.getenv("CODEX_HOME") else []
    values+=sorted((home/".aone-cloud-cli/codex-runner").glob("*/code"))+[home/".codex"]
    return list(dict.fromkeys(values))

def configured_cloud_home(home):
    core=home/".config/herdr-core/config.toml"
    if not core.exists():
        if os.getenv("CODEX_HOME"): return Path(os.environ["CODEX_HOME"])
        raise RuntimeError("CloudCLI configured home unavailable")
    import tomllib, importlib.util, importlib.machinery
    shell=tomllib.loads(core.read_text()).get("shell")
    if not isinstance(shell,list) or len(shell)!=3: raise RuntimeError("CloudCLI shell binding changed")
    environment=os.environ.copy()
    lexer=shlex.shlex(shell[2],posix=True,punctuation_chars=";"); lexer.whitespace_split=True
    for token in list(lexer):
        if token.startswith("AONE_RUNNER_") and "=" in token:
            key,value=token.split("=",1); environment[key]=value
    loader=importlib.machinery.SourceFileLoader("dboard_usage_launcher",str(home/".local/bin/herdr-codex-launch"))
    spec=importlib.util.spec_from_loader(loader.name,loader); module=importlib.util.module_from_spec(spec); loader.exec_module(module)
    root,_=module.paths(environment)
    return Path(root)

def inventory(agent,state,home):
    if state.get("inventoryVersion")==2 and time.time()-state.get("inventoryAt",0)<900: return state.get("skills",[])
    skills={}
    if agent=="CloudCLI":
        for base in [configured_cloud_home(home)]:
            for root in [base/"skills",base/"skills/.system",home/".agents/skills"]:
                if root.exists():
                    for path in root.glob("*/SKILL.md"):
                        item=metadata(path,"系统内置" if ".system" in str(path) else "云端技能"); skills.setdefault(item["name"],item)
    elif agent=="OpenCodeCLI":
        with tempfile.TemporaryFile() as output:
            result=subprocess.run(["opencode","debug","skill"],stdout=output,stderr=subprocess.PIPE,timeout=12)
            if result.returncode: raise RuntimeError("OpenCode inventory unavailable")
            output.seek(0); values=json.load(output)
        for item in values if isinstance(values,list) else values.values():
            name=item.get("name")
            if not isinstance(name,str): continue
            location=item.get("location",""); builtin=location=="<built-in>"
            skills[name]={"name":name,"description":str(item.get("description",""))[:400],"path":location,
                          "category":"系统内置" if builtin else ("公司工具" if name.startswith("luban-") else "云端技能"),
                          "content":str(item.get("content",""))[:131072] if builtin else None}
    state["inventoryAt"]=time.time(); state["inventoryVersion"]=2
    return list(skills.values())

def collect(agent,state,home,budget=8*1024*1024):
    available=False; more=False; used=0; skills=state.get("skills",[])
    if agent=="Qwen":
        root=home/".qwen/projects"; paths=list(root.glob("*/chats/*.jsonl")) if root.exists() else []
        available=bool(paths); used,more=scan_logs(agent,state,paths,budget)
    elif agent=="Pi":
        root=home/".pi/agent/sessions"; paths=list(root.rglob("*.jsonl")) if root.exists() else []
        available=bool(paths); used,more=scan_logs(agent,state,paths,budget)
    elif agent=="Qoder CN":
        path=home/".qoder-cn/skill-usage.json"; available=path.is_file()
        if available:
            stat=path.stat()
            if state.get("nativeMtime")!=stat.st_mtime_ns:
                raw=json.loads(path.read_text()); native={}
                if not isinstance(raw,dict): raise ValueError("invalid Qoder usage schema")
                for name,value in raw.items():
                    count=value.get("usageCount") if isinstance(value,dict) else None
                    if isinstance(count,int) and count>=0:
                        stamp=value.get("lastUsedAt")
                        timestamp=time.strftime("%Y-%m-%dT%H:%M:%SZ",time.gmtime(stamp/1000)) if isinstance(stamp,(int,float)) else None
                        native[name]={"calls":count,"reads":0,"failures":0,"last":timestamp}
                state["nativeCounts"]=native; state["nativeMtime"]=stat.st_mtime_ns
    elif agent=="CloudCLI":
        paths=[p for base in cloud_homes(home) if (base/"sessions").exists() for p in (base/"sessions").rglob("*.jsonl")]
        available=bool(paths); used,more=scan_logs(agent,state,paths,budget)
        try: skills=inventory(agent,state,home)
        except Exception: pass
    elif agent=="OpenCodeCLI":
        path=home/".local/share/opencode/opencode.db"; available=path.is_file()
        if available: more=opencode_batch(state,path)
        try: skills=inventory(agent,state,home)
        except Exception: state["inventoryError"]=True
    else: raise ValueError("unknown agent")
    state["skills"]=skills; state["hasMore"]=more
    state["summary"]={"agent":agent,"available":available,"complete":not more,"checkedAt":time.time(),
                      "mode":"reads" if agent=="Pi" else ("reads-partial" if agent=="CloudCLI" else ("cumulative" if agent=="Qoder CN" else "calls")),
                      "counts":aggregate(state),"skills":skills,"error":None}
    state["bytesRead"]=used
    return state

def main():
    agent=sys.argv[1]; expected=sys.argv[2] if len(sys.argv)>2 else ""
    if expected and os.uname().nodename!=expected: raise RuntimeError("cloud host binding changed")
    state=json.load(sys.stdin)
    if not isinstance(state,dict): raise ValueError("invalid cursor")
    print(json.dumps(collect(agent,state,Path.home(),2*1024*1024 if expected else 8*1024*1024),ensure_ascii=True,separators=(",",":")))

if __name__=="__main__": main()

"""#
}
