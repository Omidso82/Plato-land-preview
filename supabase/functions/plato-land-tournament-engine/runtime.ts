import type { GroupPgConnection } from '../../../src/postgresTournamentGroupStore.ts';

type Client = GroupPgConnection & { release(destroy?:boolean):void };

export function limitedTournamentConnection(acquire:()=>Promise<Client>, login:string) {
  return async ():Promise<GroupPgConnection>=>{
    const db=await acquire();
    try {
      const probe=await db.query<{allowed:boolean}>(`
        select current_user=$1 and session_user=$1 and rolcanlogin
          and not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolreplication)
          and not exists (select 1 from pg_roles elevated
            where (elevated.rolname in ('service_role','postgres','supabase_admin','authenticator','anon','authenticated')
              or elevated.rolsuper or elevated.rolbypassrls or elevated.rolcreaterole
              or elevated.rolcreatedb or elevated.rolreplication)
            and pg_has_role(r.oid,elevated.oid,'MEMBER'))
          and coalesce((select pg_has_role(r.oid,w.oid,'SET') and not (w.rolcanlogin or w.rolbypassrls
              or w.rolsuper or w.rolcreaterole or w.rolcreatedb or w.rolreplication)
            from pg_roles w where w.rolname='p08_match_writer'),false)
          and not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
            where n.nspname in ('public','private') and c.relkind in ('r','p')
            and pg_has_role(r.oid,c.relowner,'MEMBER'))
          as allowed from pg_roles r where r.rolname=current_user`,[login]);
      if(probe.rows[0]?.allowed!==true)throw new Error('Tournament runtime role unavailable');
      return {query:(sql,values)=>db.query(sql,values), release:()=>db.release(true)};
    } catch(error) {
      db.release(true);
      throw error;
    }
  };
}
