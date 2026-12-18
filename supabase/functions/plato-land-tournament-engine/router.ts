type Handler = (request: Request) => Promise<Response>;
type Verify = (token: string) => Promise<{ id: string } | null>;
type BoundHandlers = (identity: { id: string } | null) => {
  admin: Handler; publication: Handler; prediction: Handler;
};

const prefix = '/plato-land-tournament-engine/';
const origin = 'https://platoland.ir';
const routes = {
  'adaptive-tournament': { handler: 'admin', methods: ['GET','POST'], anonymous: false },
  'published-tournaments': { handler: 'publication', methods: ['GET'], anonymous: true },
  'tournament-announcements': { handler: 'publication', methods: ['GET','POST'], anonymous: false },
  'universal-prediction': { handler: 'prediction', methods: ['GET','POST'], anonymous: true },
  'universal-prediction-admin': { handler: 'prediction', methods: ['GET','POST'], anonymous: false },
} as const;
const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;

export function createTournamentRouter(verify: Verify, handlers: BoundHandlers) {
  return async (request: Request): Promise<Response> => {
    const headers = new Headers({ 'Cache-Control':'no-store', Vary:'Origin' });
    const incoming = request.headers.get('Origin');
    if (incoming === origin) headers.set('Access-Control-Allow-Origin',origin);
    const reject = (status:number) => Response.json({error:'درخواست موتور مسابقات پذیرفته نشد.'},{status,headers});
    if (incoming && incoming !== origin) return reject(403);
    const url = new URL(request.url);
    const pathname = url.pathname.replace(/^\/functions\/v1(?=\/)/,'');
    if (!pathname.startsWith(prefix)) return reject(404);
    const name = pathname.slice(prefix.length);
    if (!Object.hasOwn(routes,name)) return reject(404);
    const route = routes[name as keyof typeof routes];
    const isAllowed = (method:string) => (route.methods as readonly string[]).includes(method);
    if (request.method==='OPTIONS') {
      if (incoming!==origin || !isAllowed(request.headers.get('Access-Control-Request-Method')??'')) return reject(403);
      headers.set('Access-Control-Allow-Methods',route.methods.join(', '));
      headers.set('Access-Control-Allow-Headers','authorization, apikey, content-type');
      return new Response(null,{status:204,headers});
    }
    if (!isAllowed(request.method)) return reject(405);
    const authorization=request.headers.get('Authorization');
    let identity: { id:string } | null = null;
    if (authorization!==null) {
      const match=/^Bearer ([^\s,]+)$/i.exec(authorization);
      if(!match)return reject(401);
      try { identity=await verify(match[1]); }
      catch { return reject(503); }
      if (!identity || !uuid.test(identity.id)) return reject(401);
    } else if (request.method!=='GET'||!route.anonymous) return reject(401);

    url.pathname='/api/'+name;
    // The verified identity is passed out-of-band. Caller headers cannot
    // impersonate an actor or be forwarded into another authentication lane.
    try {
      const normalized = new Request(url, {method:request.method,
        headers:{'Content-Type':request.headers.get('Content-Type')??'application/json'},
        ...(request.body ? {body:await request.arrayBuffer()} : {})});
      const result=await handlers(identity)[route.handler](normalized);
      const responseHeaders=new Headers(result.headers);
      for(const [key,value] of headers)responseHeaders.set(key,value);
      return new Response(result.body,{status:result.status,headers:responseHeaders});
    } catch { return reject(503); }
  };
}
