import { createClient } from "npm:@supabase/supabase-js@2";
import { adminDeleteCorsHeaders } from "./cors.ts";

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin");
  const corsHeaders = adminDeleteCorsHeaders(origin);
  if (origin && !corsHeaders) {
    return new Response(JSON.stringify({ error: "Origin not allowed." }), {
      status: 403,
      headers: { "Content-Type": "application/json", "Vary": "Origin", "Cache-Control": "no-store" },
    });
  }
  if (req.method === "OPTIONS") return new Response("ok", { status: 204, headers: corsHeaders! });
  const respond = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...corsHeaders!, "Content-Type": "application/json" },
    });

  if (req.method !== "POST") return respond({ error: "Method not allowed" }, 405);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) return respond({ error: "Unauthorized" }, 401);

    const url = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !serviceKey) throw new Error("Server configuration is incomplete.");

    const admin = createClient(url, serviceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const token = authHeader.slice("Bearer ".length);
    const { data: authData, error: authError } = await admin.auth.getUser(token);
    const caller = authData.user;
    if (authError || !caller) return respond({ error: "Unauthorized" }, 401);

    const { data: callerRole, error: roleError } = await admin
      .from("user_roles")
      .select("role")
      .eq("user_id", caller.id)
      .maybeSingle();
    if (roleError) throw roleError;
    if (!callerRole || !["owner", "مالک کل"].includes(callerRole.role)) {
      return respond({ error: "Only the site owner can delete accounts." }, 403);
    }

    const { user_id } = await req.json();
    if (typeof user_id !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(user_id)) {
      return respond({ error: "Invalid user ID." }, 400);
    }
    if (user_id === caller.id) return respond({ error: "You cannot delete your own account." }, 400);

    const { data: targetRole, error: targetRoleError } = await admin
      .from("user_roles")
      .select("role")
      .eq("user_id", user_id)
      .maybeSingle();
    if (targetRoleError) throw targetRoleError;
    if (targetRole && ["owner", "مالک کل"].includes(targetRole.role)) {
      return respond({ error: "The owner account cannot be deleted from this screen." }, 403);
    }

    const { data: target, error: targetError } = await admin.auth.admin.getUserById(user_id);
    if (targetError || !target.user) return respond({ error: "User not found." }, 404);

    const { error: deleteError } = await admin.auth.admin.deleteUser(user_id);
    if (deleteError) throw deleteError;

    // These tables do not have cascading foreign keys to auth.users in this project.
    const { error: rolesCleanupError } = await admin.from("user_roles").delete().eq("user_id", user_id);
    const { error: profileCleanupError } = await admin.from("profiles").delete().eq("id", user_id);
    if (rolesCleanupError || profileCleanupError) {
      console.error("Account deleted; related row cleanup issue", rolesCleanupError, profileCleanupError);
    }

    return respond({ success: true, deleted_user_id: user_id });
  } catch (error) {
    console.error("admin-delete-user failed", error);
    return respond({ error: error instanceof Error ? error.message : "Unexpected server error." }, 500);
  }
});