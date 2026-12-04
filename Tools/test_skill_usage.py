import unittest, tempfile, json, sqlite3, time
from pathlib import Path

SOURCE = (Path(__file__).resolve().parent.parent/"Sources/SkillUsageCollector.swift").read_text().split('static let source = #"""',1)[1].split('"""#',1)[0]
M = {"__name":"skill_usage_test"}
exec(compile(SOURCE,"SkillUsageCollector","exec"),M)
collect, scan, aggregate = M["collect"],M["scan_logs"],M["aggregate"]

def qwen(call_id,name):
    return {"type":"assistant","timestamp":"2026-12-04T00:00:00Z","message":{"parts":[{"functionCall":{"id":call_id,"name":"skill","args":{"skill":name}}}]}}

def log(path,rows):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text("".join(json.dumps(x)+"\n" for x in rows))

class UsageTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.home=Path(self.temp.name)
    def tearDown(self):self.temp.cleanup()
    def qpath(self):return self.home/".qwen/projects/demo/chats/a.jsonl"

    def test_incremental_deduplicates_and_warm_reads_zero_bytes(self):
        path=self.qpath();log(path,[qwen("1","code-review"),qwen("1","code-review")])
        state=collect("Qwen",{},self.home)
        self.assertEqual(state["summary"]["counts"]["code-review"]["calls"],1)
        self.assertEqual(collect("Qwen",state,self.home)["bytesRead"],0)
        with path.open("a") as out:out.write(json.dumps(qwen("2","code-review"))+"\n")
        state=collect("Qwen",state,self.home)
        self.assertEqual(state["summary"]["counts"]["code-review"]["calls"],2)
        self.assertLess(state["bytesRead"],path.stat().st_size)

    def test_partial_line_waits_without_double_count(self):
        path=self.qpath();log(path,[qwen("1","a")])
        raw=json.dumps(qwen("2","b"))
        with path.open("a") as out:out.write(raw[:40])
        state=collect("Qwen",{},self.home)
        self.assertNotIn("b",state["summary"]["counts"])
        self.assertFalse(state["hasMore"])
        with path.open("a") as out:out.write(raw[40:]+"\n")
        state=collect("Qwen",state,self.home)
        self.assertEqual(state["summary"]["counts"]["b"]["calls"],1)

    def test_truncation_replaces_file_counts(self):
        path=self.qpath();log(path,[qwen(str(i),"old") for i in range(5)])
        state=collect("Qwen",{},self.home);log(path,[qwen("new","new")])
        state=collect("Qwen",state,self.home)
        self.assertNotIn("old",state["summary"]["counts"])
        self.assertEqual(state["summary"]["counts"]["new"]["calls"],1)

    def test_same_size_rewrite_resets_short_file(self):
        path=self.qpath();log(path,[qwen("1","old")])
        state=collect("Qwen",{},self.home);log(path,[qwen("2","new")])
        state=collect("Qwen",state,self.home)
        self.assertNotIn("old",state["summary"]["counts"])
        self.assertEqual(state["summary"]["counts"]["new"]["calls"],1)

    def test_pending_count_survives_recent_id_eviction(self):
        path,c=self.database();c.execute("insert into part values(?,?)",("1",self.part("dws","running")));c.commit()
        state={};M["opencode_batch"](state,path)
        state["db"]["seen"]=[]
        c.execute("update part set data=? where id='1'",(self.part("dws","completed"),));c.commit()
        M["opencode_batch"](state,path)
        self.assertEqual(aggregate(state)["dws"]["calls"],1);c.close()

    def test_budget_resumes_before_eof(self):
        path=self.qpath();log(path,[qwen(str(i),"review") for i in range(20)])
        state=collect("Qwen",{},self.home,budget=300)
        self.assertTrue(state["hasMore"])
        while state["hasMore"]:state=collect("Qwen",state,self.home,budget=300)
        self.assertEqual(state["summary"]["counts"]["review"]["calls"],20)
        self.assertEqual(collect("Qwen",state,self.home)["bytesRead"],0)

    def test_deleted_history_remains_in_cache(self):
        path=self.qpath();log(path,[qwen("1","review")]);state=collect("Qwen",{},self.home);path.unlink()
        state=collect("Qwen",state,self.home)
        self.assertEqual(state["summary"]["counts"]["review"]["calls"],1)
        self.assertFalse(state["summary"]["available"])

    def test_pi_read_is_not_native_invocation(self):
        path=self.home/".pi/agent/sessions/demo/a.jsonl"
        log(path,[{"type":"message","message":{"content":[{"type":"toolCall","id":"1","name":"read","arguments":{"path":"/Users/zz/.agents/skills/git-workflow/SKILL.md"}}]}}])
        counts=collect("Pi",{},self.home)["summary"]["counts"]["git-workflow"]
        self.assertEqual(counts["reads"],1);self.assertEqual(counts["calls"],0)

    def test_cloud_document_strings_are_not_executed_reads(self):
        cursor={}
        code='await tools.mcp__local__read_file({path:"/Users/zz/.skills/skills/dws/SKILL.md"});'
        fake='await tools.mcp__local__write_file({content:'+json.dumps(code)+'});'
        M["consume_record"]("CloudCLI",{"payload":{"type":"custom_tool_call","name":"exec","call_id":"1","input":fake}},cursor)
        self.assertEqual(cursor.get("counts"),{})
        M["consume_record"]("CloudCLI",{"payload":{"type":"custom_tool_call","name":"exec","call_id":"2","input":code}},cursor)
        self.assertEqual(cursor["counts"]["dws"]["reads"],1)

    def test_explicit_native_zero_is_different_from_absent_name(self):
        value=aggregate({"nativeCounts":{"known":{"calls":0,"reads":0,"failures":0,"last":None}}})
        self.assertIn("known",value)
        self.assertNotIn("unknown",value)

    def test_qoder_cumulative_never_accumulates_twice(self):
        path=self.home/".qoder-cn/skill-usage.json";path.parent.mkdir()
        path.write_text(json.dumps({"dws":{"usageCount":7,"lastUsedAt":1700000000000}}))
        state=collect("Qoder CN",{},self.home);state=collect("Qoder CN",state,self.home)
        self.assertEqual(state["summary"]["counts"]["dws"]["calls"],7)

    def database(self):
        path=self.home/"opencode.db";c=sqlite3.connect(path)
        c.execute("create table part(id text primary key,data text)");return path,c
    def part(self,name,status):
        return json.dumps({"type":"tool","tool":"skill","state":{"status":status,"input":{"name":name} if name else {}}})

    def test_opencode_cursor_tracks_pending_completion(self):
        path,c=self.database();c.execute("insert into part values(?,?)",("1",self.part(None,"pending")));c.commit();state={}
        self.assertFalse(M["opencode_batch"](state,path))
        c.execute("update part set data=? where id='1'",(self.part("d-board","error"),));c.commit()
        M["opencode_batch"](state,path);M["opencode_batch"](state,path)
        self.assertEqual(aggregate(state)["d-board"]["calls"],1)
        self.assertEqual(aggregate(state)["d-board"]["failures"],1)
        c.execute("insert into part values(?,?)",("2",self.part("d-board","completed")));c.commit()
        M["opencode_batch"](state,path)
        self.assertEqual(aggregate(state)["d-board"]["calls"],2);c.close()

    def test_opencode_initial_scan_is_bounded(self):
        path,c=self.database()
        for i in range(5):c.execute("insert into part values(?,?)",(str(i),self.part("review","completed")))
        c.commit();state={}
        self.assertTrue(M["opencode_batch"](state,path,limit=2))
        self.assertEqual(aggregate(state)["review"]["calls"],2)
        while M["opencode_batch"](state,path,limit=2):pass
        self.assertEqual(aggregate(state)["review"]["calls"],5);c.close()

if __name__=="__main__":unittest.main()
