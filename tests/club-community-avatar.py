import io
import hashlib
import json
import tempfile
import threading
import unittest
import http.client
from pathlib import Path
from http.server import ThreadingHTTPServer
from urllib.parse import urlencode

from PIL import Image
from avatar_service import Store,handler,Denied,ORIGIN,MAX_UPLOAD

A="11111111-1111-1111-1111-111111111111"
B="22222222-2222-2222-2222-222222222222"
OWNER="33333333-3333-3333-3333-333333333333"

class Auth:
    def user(self,bearer):
        users={"Bearer user-a":A,"Bearer user-b":B,"Bearer owner":OWNER}
        if bearer not in users: raise Denied(401,"Invalid")
        return users[bearer]
    keys={}
    def member_digest(self,bearer,plato_id):
        if plato_id not in self.keys: raise Denied(404,"Not found")
        return hashlib.sha256(self.keys[plato_id].encode()).hexdigest()
    def owner(self,bearer): return bearer=="Bearer owner"

def picture(fmt="JPEG",size=(600,400)):
    buf=io.BytesIO()
    Image.new("RGB",size,"blue").save(buf,format=fmt)
    return buf.getvalue()

class Tests(unittest.TestCase):
    def setUp(self):
        Auth.keys={}
        self.temp=tempfile.TemporaryDirectory()
        self.store=Store(Path(self.temp.name),min_free=0,interval=0)
        self.server=ThreadingHTTPServer(("127.0.0.1",0),handler(Auth(),self.store))
        self.worker=threading.Thread(target=self.server.serve_forever,daemon=True)
        self.worker.start()
    def tearDown(self):
        self.server.shutdown();self.server.server_close();self.worker.join();self.temp.cleanup()
    def request(self,verb="GET",path="/avatar",token="user-a",origin=ORIGIN,data=None,mime=None):
        h={}
        if token is not None:h["Authorization"]="Bearer "+token
        if origin is not None:h["Origin"]=origin
        if mime:h["Content-Type"]=mime
        conn=http.client.HTTPConnection("127.0.0.1",self.server.server_address[1],timeout=5)
        conn.request(verb,path,body=data,headers=h)
        resp=conn.getresponse();result=(resp.status,dict(resp.getheaders()),resp.read());conn.close();return result
    def upload(self,data=None):
        st,h,b=self.request("POST",data=data or picture(),mime="image/jpeg")
        self.assertEqual(st,200);return json.loads(b)
    def test_roundtrip(self):
        photo=picture();receipt=self.upload(photo);self.assertEqual(receipt["size"],len(photo))
        path="/avatar?"+urlencode({"key":receipt["key"]})
        st,h,b=self.request(path=path);self.assertEqual((st,b),(200,photo));self.assertEqual(h["Content-Type"],"image/jpeg");self.assertIn("no-store",h["Cache-Control"]);self.assertEqual(h["X-Content-Type-Options"],"nosniff")
        st,h,b=self.request("HEAD",path);self.assertEqual((st,b,int(h["Content-Length"])),(200,b"",len(photo)))
    def test_auth_and_origin(self):
        path="/avatar?"+urlencode({"key":self.upload()["key"]})
        for token,status in [(None,401),("invalid",401),("user-b",403),("owner",403)]:
            self.assertEqual(self.request(path=path,token=token)[0],status)
        self.assertEqual(self.request(path=path,origin="https://evil.invalid")[0],403)
        self.assertEqual(self.request("POST",origin=None,data=picture(),mime="image/jpeg")[0],403)
    def test_owner_metadata_only(self):
        key=self.upload()["key"]
        path="/avatar?"+urlencode({"key":key,"award_audit":"1","account_id":A})
        self.assertEqual(self.request(path=path,token="user-b")[0],403)
        st,h,b=self.request(path=path,token="owner");self.assertEqual(st,200);self.assertEqual(json.loads(b)["contentType"],"image/jpeg");self.assertTrue(json.loads(b)["verified"])
        self.assertEqual(self.request("HEAD",path,token="owner")[0],400)
    def test_member_derivative(self):
        raw=picture()
        key=self.upload(raw)["key"];Auth.keys["fixture_a"]=key
        path="/avatar?member=fixture_a"
        st,h,b=self.request(path=path,token="user-b")
        self.assertEqual(st,200);self.assertNotEqual(b,raw);self.assertIn("no-store",h["Cache-Control"])
        with Image.open(io.BytesIO(b)) as im:
            self.assertEqual(im.format,"JPEG");self.assertLessEqual(max(im.size),256);self.assertFalse(im.getexif())
        self.assertEqual(self.request(path=path,token=None)[0],401)
        self.assertEqual(self.request(path=path,origin="https://evil.invalid",token="user-b")[0],403)
        self.assertEqual(self.request(path=path+"&key="+key,token="user-b")[0],400)
        self.assertEqual(self.request("POST",path,data=raw,mime="image/jpeg")[0],403)
        # A hash is never accepted as an original key and the replacement supersedes the old derivative.
        digest=hashlib.sha256(key.encode()).hexdigest()
        self.assertEqual(self.request(path="/avatar?key="+digest,token="user-b")[0],400)
        replacement=self.upload(picture(size=(200,100)))["key"];Auth.keys["fixture_a"]=replacement
        self.assertNotEqual(self.request(path=path,token="user-b")[2],b)
        del Auth.keys["fixture_a"]
        self.assertEqual(self.request(path=path,token="user-b")[0],404)
    def test_member_missing_and_arbitrary_path(self):
        self.assertEqual(self.request(path="/avatar?member=missing",token="user-b")[0],404)
        self.assertEqual(self.request(path="/avatar?member=../../etc/passwd",token="user-b")[0],400)
        Auth.keys["fixture_a"]=f"plato-land/accounts/{A}/avatars/{B}.jpg"
        self.assertEqual(self.request(path="/avatar?member=fixture_a",token="user-b")[0],404)
    def test_bad_inputs(self):
        for data,mime,status in [(b"x","image/jpeg",415),(picture("PNG"),"image/jpeg",415),(picture(),"image/png",415),(b"x"*(MAX_UPLOAD+1),"image/jpeg",413),(picture(size=(1100,600)),"image/jpeg",415)]:
            self.assertEqual(self.request("POST",data=data,mime=mime)[0],status)
        self.assertEqual(self.request(path="/avatar?key=../../etc/passwd")[0],400)
        self.assertEqual(self.request("DELETE")[0],405)
    def test_preserve_old_copy(self):
        key=f"plato-land/accounts/{A}/avatars/{B}.png";data=picture("PNG")
        self.store.import_existing(key,data);self.store.import_existing(key,data)
        self.assertEqual(self.store.read(key),(data,"image/png"))
        with self.assertRaises(Denied): self.store.import_existing(key,picture("PNG",(200,200)))
        self.assertEqual(self.store.read(key),(data,"image/png"))
    def test_replacement_does_not_destroy_old(self):
        previous=self.upload();new=self.upload()
        self.assertNotEqual(previous["key"],new["key"])
        self.assertEqual(self.store.read(previous["key"])[0],picture())

if __name__=="__main__":unittest.main(verbosity=2)
