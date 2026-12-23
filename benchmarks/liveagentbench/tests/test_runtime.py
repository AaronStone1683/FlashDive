import json, tempfile, threading, unittest, urllib.request, urllib.error
from pathlib import Path
from core import server

class RuntimeTests(unittest.TestCase):
    def setUp(self):
        self.oldroot=server.ROOT
        self.temp=tempfile.TemporaryDirectory(dir=self.oldroot/'tmp')
        server.ROOT=Path(self.temp.name)
        for d in ('scenarios','tasks','core','results'): (server.ROOT/d).mkdir()
        for name in ('shared.js','server.py','evaluate.py'): (server.ROOT/'core'/name).write_text('// fixture')
        (server.ROOT/'scenarios'/'A1.html').write_text('<html>fixture</html>')
        (server.ROOT/'tasks'/'A1.json').write_text(json.dumps({'id':'A1','duration_seconds':90}))
        server.RUNS.clear()
        self.srv=server.ThreadingHTTPServer(('127.0.0.1',0),server.Handler)
        self.thread=threading.Thread(target=self.srv.serve_forever,daemon=True);self.thread.start()
        self.url=f'http://127.0.0.1:{self.srv.server_port}'
        self.opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
    def tearDown(self):
        self.srv.shutdown();self.srv.server_close();self.thread.join()
        server.ROOT=self.oldroot;server.RUNS.clear();self.temp.cleanup()
    def post(self,path,data,headers=None):
        req=urllib.request.Request(self.url+path,json.dumps(data).encode(),{'Content-Type':'application/json',**(headers or {})})
        with self.open_response(req) as response:return json.load(response)
    def open_response(self,req):
        try:return self.opener.open(req,timeout=3)
        except urllib.error.HTTPError as error:
            error.close()
            raise
    def create(self):return self.post('/api/create',{'task':'A1','context':{'product':'fixture'}})['run_id']
    def test_provenance_and_no_answer_serving(self):
        rid=self.create();self.assertTrue((server.ROOT/'results'/rid/'provenance'/'scenarios'/'A1.html').is_file())
        for path in ('/core/server.py','/tasks/A1.json','/results/'+rid+'/manifest.json','/../core/server.py'):
            with self.assertRaises(urllib.error.HTTPError):self.open_response(self.url+path)
    def test_order_dedup_and_gap(self):
        rid=self.create();e={'kind':'start','seq':1,'t':0,'data':{}}
        self.assertEqual(self.post('/api/event',{'run':rid,'events':[e]})['ack'],1)
        self.assertEqual(self.post('/api/event',{'run':rid,'events':[e]})['ack'],1)
        with self.assertRaises(urllib.error.HTTPError):self.post('/api/event',{'run':rid,'events':[{**e,'seq':3}]})
        self.assertEqual(len(server.RUNS[rid]['events']),1)
    def test_foreign_origin_and_duplicate_start(self):
        rid=self.create()
        with self.assertRaises(urllib.error.HTTPError):self.post('/api/control',{'run':rid,'command':{'type':'start'}},{'Origin':'https://example.org'})
        self.post('/api/control',{'run':rid,'command':{'type':'start'}})
        with self.assertRaises(urllib.error.HTTPError):self.post('/api/control',{'run':rid,'command':{'type':'start'}})
    def test_controller_never_consumes_scene_sequence(self):
        rid=self.create();self.post('/api/note',{'run':rid,'kind':'setup','data':{}})
        self.post('/api/event',{'run':rid,'events':[{'kind':'ready','seq':1,'t':0,'data':{}}]})
        self.assertEqual(server.RUNS[rid]['last_seq'],1)
    def test_invalid_task(self):
        for name in ('../../secrets','G1','A0','A3'):
            with self.assertRaises(urllib.error.HTTPError):self.post('/api/create',{'task':name})

if __name__=='__main__':unittest.main()
