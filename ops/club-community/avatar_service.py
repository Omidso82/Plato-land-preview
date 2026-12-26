"""Private IR avatar service candidate. Fixed loopback endpoint; never serve from webroot."""
import io
import hashlib
import hmac
import json
import os
import re
import shutil
import stat
import sys
import threading
import time
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit, parse_qs

# Only the fixed root-owned private dependency directory is used in production.
_vendor = Path(__file__).resolve().parent / "vendor"
if _vendor.is_dir():
    sys.path.insert(0, str(_vendor))
elif Path(__file__).resolve().parent == Path("/opt/plato-avatar"):
    raise RuntimeError("Private image decoder dependency missing")
from PIL import Image, UnidentifiedImageError

ORIGIN = "https://platoland.ir"
AUTH_BASE = "https://dfrppbapaaydbjeflozw.supabase.co"
ROUTE = "/avatar"
MAX_UPLOAD = 500 * 1024
MAX_IMPORT = 2 * 1024 * 1024
MAX_USER = 20 * 1024 * 1024
SINGLE_ID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
KEY = re.compile(r"plato-land/accounts/(" + SINGLE_ID + r")/avatars/(" + SINGLE_ID + r")\.(jpg|png|webp)")
USER = re.compile(SINGLE_ID)
TYPES = {"jpg":"image/jpeg","png":"image/png","webp":"image/webp"}
PIL_FORMATS = {"jpg":"JPEG","png":"PNG","webp":"WEBP"}
TOKEN = re.compile(r"Bearer [A-Za-z0-9_.-]{1,8192}")
Image.MAX_IMAGE_PIXELS = 64_000_000

class Denied(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

class Auth:
    def __init__(self, publishable_key):
        if not publishable_key.startswith("sb_publishable_"):
            raise RuntimeError("Missing Supabase client key")
        self.key = publishable_key
        self.opener = urllib.request.build_opener(NoRedirect())
    def call(self, endpoint, bearer, data=None):
        headers={"apikey":self.key,"Authorization":bearer}
        if data is not None: headers["Content-Type"]="application/json"
        req=urllib.request.Request(AUTH_BASE+endpoint,data=data,headers=headers)
        try:
            with self.opener.open(req,timeout=6) as res:
                raw=res.read(64*1024+1)
                if len(raw)>64*1024: raise Denied(503,"Auth unavailable")
                return json.loads(raw)
        except urllib.error.HTTPError as error:
            if error.code in (401,403): raise Denied(401,"Invalid session")
            raise Denied(503,"Auth unavailable")
        except (OSError,ValueError): raise Denied(503,"Auth unavailable")
    def user(self,bearer):
        if not TOKEN.fullmatch(bearer): raise Denied(401,"Authentication required")
        data=self.call("/auth/v1/user",bearer)
        uid=data.get("id","")
        if not isinstance(uid,str) or not USER.fullmatch(uid) or not data.get("email_confirmed_at") or data.get("is_anonymous"):
            raise Denied(403,"Confirmed account required")
        if data.get("banned_until"):
            try:
                if datetime.fromisoformat(data["banned_until"].replace("Z","+00:00"))>datetime.now(timezone.utc):
                    raise Denied(403,"Account unavailable")
            except (TypeError,ValueError): raise Denied(403,"Account unavailable")
        return uid
    def member_digest(self,bearer,plato_id):
        # SQL authorizes only the current member image, without exposing its object path.
        digest=self.call("/rest/v1/rpc/rewards_club_avatar_digest",bearer,json.dumps({"p_plato_id":plato_id}).encode())
        if not isinstance(digest,str) or not re.fullmatch(r"[0-9a-f]{64}",digest): raise Denied(404,"Not found")
        return digest
    def owner(self,bearer):
        # Only metadata (never another account's image) may be returned to site owner.
        if self.call("/rest/v1/rpc/current_user_role",bearer,b"{}")!="owner": return False
        perms=self.call("/rest/v1/rpc/rewards_manager_capabilities",bearer,b"{}")
        return isinstance(perms,list) and any(isinstance(p,dict) and p.get("permission_key")=="rules.manage" for p in perms)

def parse_key(key):
    m=KEY.fullmatch(key)
    if not m: raise Denied(400,"Invalid key")
    return m.groups()

def check_image(data, ext, imported=False):
    cap=MAX_IMPORT if imported else MAX_UPLOAD
    if not data or len(data)>cap: raise Denied(413,"Invalid size")
    if not imported and ext!="jpg": raise Denied(415,"JPEG required")
    try:
        with Image.open(io.BytesIO(data)) as img:
            width,height=img.size
            if img.format!=PIL_FORMATS[ext] or width<1 or height<1 or width*height>64_000_000:
                raise Denied(415,"Invalid image")
            if not imported and max(width,height)>1024:
                raise Denied(415,"Invalid dimensions")
            if getattr(img,"is_animated",False): raise Denied(415,"Animated image not accepted")
            img.verify()
        with Image.open(io.BytesIO(data)) as img: img.load()
    except (OSError,ValueError,Image.DecompressionBombError,UnidentifiedImageError):
        raise Denied(415,"Invalid image")

class Store:
    def __init__(self, root, min_free=5*1024**3, interval=10):
        self.root=Path(root)
        self.min_free=min_free
        self.interval=interval
        self.lock=threading.Lock()
        self.last={}
        if not self.root.is_dir() or self.root.is_symlink() or self.root.stat().st_mode & 0o077:
            raise RuntimeError("Storage directory must be private and non-symlink")
    def folder(self,uid,create=False):
        if not USER.fullmatch(uid): raise Denied(400,"Invalid account")
        path=self.root/uid
        if create:
            path.mkdir(mode=0o700,exist_ok=True)
        if path.is_symlink(): raise Denied(503,"Storage unavailable")
        return path
    def read(self,key):
        uid,name,ext=parse_key(key)
        path=self.folder(uid)/(name+"."+ext)
        try:
            fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW)
            with os.fdopen(fd,"rb") as file:
                info=os.fstat(file.fileno())
                if not stat.S_ISREG(info.st_mode) or info.st_size<=0 or info.st_size>MAX_IMPORT:
                    raise Denied(503,"Invalid stored object")
                body=file.read(MAX_IMPORT+1)
                if len(body)!=info.st_size: raise Denied(503,"Invalid stored object")
        except FileNotFoundError: raise Denied(404,"Not found")
        except OSError: raise Denied(503,"Storage unavailable")
        return body,TYPES[ext]
    def read_digest(self,digest):
        # Resolve against local canonical filenames only. No original read until
        # exact hash match; no outbound fallback or account UUID disclosure.
        if not isinstance(digest,str) or not re.fullmatch(r"[0-9a-f]{64}",digest):
            raise Denied(404,"Not found")
        seen=0
        try:
            with os.scandir(self.root) as users:
                for user in users:
                    seen+=1
                    if seen>25000: raise Denied(503,"Storage unavailable")
                    if not USER.fullmatch(user.name) or not user.is_dir(follow_symlinks=False):
                        continue
                    with os.scandir(user.path) as files:
                        for file in files:
                            seen+=1
                            if seen>25000: raise Denied(503,"Storage unavailable")
                            key=f"plato-land/accounts/{user.name}/avatars/{file.name}"
                            if not KEY.fullmatch(key) or not file.is_file(follow_symlinks=False):
                                continue
                            if hmac.compare_digest(hashlib.sha256(key.encode("utf-8")).hexdigest(),digest):
                                return self.read(key)
        except OSError:
            raise Denied(503,"Storage unavailable")
        raise Denied(404,"Not found")
    def _save(self,key,data,imported=False):
        uid,name,ext=parse_key(key)
        check_image(data,ext,imported)
        folder=self.folder(uid,create=True)
        if shutil.disk_usage(self.root).free<self.min_free+len(data):
            raise Denied(507,"Storage unavailable")
        if sum(p.stat().st_size for p in folder.iterdir() if p.is_file() and not p.is_symlink())+len(data)>MAX_USER:
            raise Denied(507,"Account storage limit")
        path=folder/(name+"."+ext)
        tmp=folder/("."+str(uuid.uuid4())+".tmp")
        try:
            fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
            with os.fdopen(fd,"wb") as file:
                file.write(data)
                file.flush()
                os.fsync(file.fileno())
            # No overwrite; an identical imported object can be verified idempotently.
            try: os.link(tmp,path,follow_symlinks=False)
            except FileExistsError:
                existing,_=self.read(key)
                if existing!=data: raise Denied(409,"Key conflict")
            stored,_=self.read(key)
            if stored!=data: raise Denied(503,"Storage verification failed")
            dfd=os.open(folder,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW)
            try: os.fsync(dfd)
            finally: os.close(dfd)
            return {"ok":True,"key":key,"size":len(data)}
        finally:
            tmp.unlink(missing_ok=True)
    def put(self,uid,data):
        with self.lock:
            now=time.monotonic()
            if now-self.last.get(uid,-1e20)<self.interval: raise Denied(429,"Retry shortly")
            key=f"plato-land/accounts/{uid}/avatars/{uuid.uuid4()}.jpg"
            receipt=self._save(key,data)
            self.last[uid]=now
            # Keep unreferenced versions until a separate reviewed retention process.
            # Bounded per-account quota prevents unbounded accumulation.
            return receipt
    def import_existing(self,key,data):
        with self.lock: return self._save(key,data,True)

def thumbnail(body):
    try:
        with Image.open(io.BytesIO(body)) as image:
            if getattr(image,"is_animated",False) or image.width*image.height>64_000_000:
                raise Denied(415,"Invalid image")
            image.thumbnail((256,256))
            result=io.BytesIO()
            image.convert("RGB").save(result,format="JPEG",quality=84,optimize=True)
            return result.getvalue()
    except (OSError,ValueError,Image.DecompressionBombError):
        raise Denied(415,"Invalid image")

def handler(auth,store):
    class Handler(BaseHTTPRequestHandler):
        server_version="PLATO-AVATAR"
        sys_version=""
        def log_message(self,*args): pass
        def setup(self):
            super().setup()
            self.connection.settimeout(12)
        def respond(self,status,payload=b"",mime="application/json"):
            self.send_response(status)
            self.send_header("Content-Type",mime)
            self.send_header("Content-Length",str(len(payload)))
            self.send_header("Cache-Control","private, no-store, max-age=0")
            self.send_header("X-Content-Type-Options","nosniff")
            self.send_header("Cross-Origin-Resource-Policy","same-origin")
            self.end_headers()
            if self.command!="HEAD" and payload: self.wfile.write(payload)
        def json(self,status,value):
            self.respond(status,json.dumps(value,separators=(",",":")).encode())
        def process(self):
            try:
                if self.command not in ("GET","HEAD","POST"): raise Denied(405,"Method denied")
                url=urlsplit(self.path)
                if url.path!=ROUTE or url.scheme or url.netloc or url.fragment: raise Denied(404,"Not found")
                if len(self.headers.get_all("Authorization",[]))!=1 or len(self.headers.get_all("Origin",[]))>1:
                    raise Denied(401,"Authentication required")
                origin=self.headers.get("Origin")
                if origin and origin!=ORIGIN: raise Denied(403,"Origin denied")
                bearer=self.headers.get("Authorization","")
                # Validate even with a test auth adapter.
                if not TOKEN.fullmatch(bearer): raise Denied(401,"Authentication required")
                uid=auth.user(bearer)
                if self.command=="POST":
                    if origin!=ORIGIN or url.query: raise Denied(403,"Origin or query denied")
                    if self.headers.get("Content-Type")!="image/jpeg": raise Denied(415,"JPEG required")
                    if self.headers.get("Transfer-Encoding") or len(self.headers.get_all("Content-Length",[]))!=1:
                        raise Denied(411,"Content-Length required")
                    length=self.headers.get("Content-Length","")
                    if not length.isascii() or not length.isdecimal() or len(length)>7: raise Denied(400,"Invalid length")
                    n=int(length)
                    if n<=0 or n>MAX_UPLOAD: raise Denied(413,"Invalid size")
                    data=self.rfile.read(n)
                    if len(data)!=n: raise Denied(400,"Incomplete body")
                    self.json(200,store.put(uid,data))
                    return
                params=parse_qs(url.query,keep_blank_values=True,strict_parsing=True,max_num_fields=3)
                if any(len(v)!=1 for v in params.values()): raise Denied(400,"Invalid query")
                if set(params)=={"member"}:
                    member=params["member"][0]
                    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}",member): raise Denied(400,"Invalid member")
                    digest=auth.member_digest(bearer,member)
                    data,_=store.read_digest(digest)
                    self.respond(200,thumbnail(data),"image/jpeg")
                    return
                key=params.get("key",[""])[0]
                target,_,_=parse_key(key)
                if set(params)=={"key","award_audit","account_id"} and self.command=="GET":
                    if params["award_audit"]!=["1"] or params["account_id"]!=[target] or not auth.owner(bearer):
                        raise Denied(403,"Owner audit denied")
                    data,mime=store.read(key)
                    self.json(200,{"verified":True,"size":len(data),"contentType":mime})
                elif set(params)=={"key"}:
                    if target!=uid: raise Denied(403,"Access denied")
                    data,mime=store.read(key)
                    self.respond(200,data,mime)
                else: raise Denied(400,"Invalid query")
            except Denied as e: self.json(e.status,{"error":str(e)})
            except (ValueError,TimeoutError): self.json(400,{"error":"Invalid request"})
            except (BrokenPipeError,ConnectionResetError): pass
            except Exception:
                # Do not log request path, identity, token or body.
                self.json(503,{"error":"Storage unavailable"})
        do_GET=do_HEAD=do_POST=do_PUT=do_DELETE=do_OPTIONS=process
    return Handler

if __name__=="__main__":
    store=Store(os.environ["AVATAR_PRIVATE_DIR"])
    auth=Auth(os.environ["SUPABASE_CLIENT_KEY"])
    class BoundedServer(ThreadingHTTPServer):
        daemon_threads=True
        request_queue_size=16
        slots=threading.BoundedSemaphore(16)
        def process_request(self,request,client_address):
            if not self.slots.acquire(blocking=False):
                self.shutdown_request(request)
                return
            try: super().process_request(request,client_address)
            except Exception:
                self.slots.release()
                raise
        def process_request_thread(self,request,client_address):
            try: super().process_request_thread(request,client_address)
            finally: self.slots.release()
    BoundedServer(("127.0.0.1",8093),handler(auth,store)).serve_forever()
