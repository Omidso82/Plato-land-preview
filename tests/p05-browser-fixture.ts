const actor=(n:number)=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
Deno.serve({hostname:'127.0.0.1',port:54321},request=>{
  const headers={'access-control-allow-origin':'http://127.0.0.1:4185',
    'access-control-allow-headers':'authorization,apikey,x-client-info,content-type'};
  if(request.method==='OPTIONS')return new Response(null,{status:204,headers});
  const token=request.headers.get('authorization')?.replace(/^Bearer /,'');
  const account=token==='fixture-owner'?90:token==='fixture-results'?91:93;
  if(!token || !['fixture-owner','fixture-results','fixture-user'].includes(token))return new Response(null,{status:401,headers});
  return Response.json({id:actor(account),aud:'authenticated',role:'authenticated',app_metadata:{},user_metadata:{}},{headers});
});
Deno.env.set('P05_LOCAL_AUTH_URL','http://127.0.0.1:54321');
await import('../ops/universal-tournament/p05/isolatedServer.ts');
