// Supabase Edge Function: gerenciar-usuarios
// Deploy with JWT verification enabled. The service-role key is used only here.
import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

const usernamePattern = /^[a-z0-9][a-z0-9._-]{2,29}$/;
const emailFor = (username: string) => `${username}@usuarios.omega.invalid`;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Método não permitido." }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return json({ error: "A função não está configurada no servidor." }, 500);
  }

  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) {
    return json({ error: "Sessão não informada." }, 401);
  }

  const token = authorization.slice("Bearer ".length);
  const authClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authorization } },
  });
  const { data: authData, error: authError } = await authClient.auth.getUser(token);
  if (authError || !authData.user) return json({ error: "Sessão inválida ou expirada." }, 401);

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // A permissão é consultada no banco a cada chamada. Nunca confiar em metadata do JWT.
  const { data: caller, error: callerError } = await admin
    .from("omega_acessos")
    .select("user_id, ativo, pode_gerenciar_usuarios")
    .eq("user_id", authData.user.id)
    .maybeSingle();

  if (callerError) return json({ error: "Não foi possível validar as permissões." }, 500);
  if (!caller?.ativo || !caller.pode_gerenciar_usuarios) {
    return json({ error: "Apenas Marcos ou outro administrador ativo pode gerenciar usuários." }, 403);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Corpo da solicitação inválido." }, 400);
  }

  const action = body.action;

  if (action === "list") {
    const { data: accessRows, error } = await admin
      .from("omega_acessos")
      .select("user_id, mecanico_id, usuario, pode_gerenciar_usuarios, ativo, criado_em")
      .order("usuario");
    if (error) return json({ error: "Não foi possível listar os usuários." }, 500);

    const mechanicIds = (accessRows ?? []).map((row) => row.mecanico_id);
    const { data: mechanics, error: mechanicError } = mechanicIds.length
      ? await admin.from("mecanicos").select("id, nome").in("id", mechanicIds)
      : { data: [], error: null };
    if (mechanicError) return json({ error: "Não foi possível carregar os nomes dos funcionários." }, 500);

    const names = new Map((mechanics ?? []).map((m) => [m.id, m.nome]));
    return json({
      users: (accessRows ?? []).map((row) => ({
        ...row,
        nome: names.get(row.mecanico_id) ?? "Funcionário sem nome",
      })),
    });
  }

  if (action === "create") {
    const username = String(body.username ?? "").trim().toLowerCase();
    const name = String(body.name ?? "").trim();
    const password = String(body.password ?? "");
    if (!usernamePattern.test(username)) {
      return json({ error: "Usuário deve ter 3 a 30 caracteres: letras minúsculas, números, ponto, hífen ou sublinhado." }, 400);
    }
    if (name.length < 2 || name.length > 100) return json({ error: "Informe o nome completo do funcionário." }, 400);
    if (password.length < 8 || password.length > 128) return json({ error: "A senha inicial deve ter pelo menos 8 caracteres." }, 400);

    const { data: existing } = await admin.from("omega_acessos").select("user_id").eq("usuario", username).maybeSingle();
    if (existing) return json({ error: "Esse nome de usuário já está em uso." }, 409);

    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email: emailFor(username),
      password,
      email_confirm: true,
      user_metadata: {},
    });
    if (createError || !created.user) {
      return json({ error: createError?.message ?? "Não foi possível criar a conta." }, 400);
    }

    const mechanicId = crypto.randomUUID();
    const { error: mechanicError } = await admin.from("mecanicos").insert({ id: mechanicId, nome: name });
    if (mechanicError) {
      await admin.auth.admin.deleteUser(created.user.id);
      return json({ error: "A conta foi iniciada, mas não foi possível criar o cadastro do funcionário. Tente novamente." }, 500);
    }

    const { error: accessError } = await admin.from("omega_acessos").insert({
      user_id: created.user.id,
      mecanico_id: mechanicId,
      usuario: username,
      pode_gerenciar_usuarios: false,
      ativo: true,
    });
    if (accessError) {
      await admin.from("mecanicos").delete().eq("id", mechanicId);
      await admin.auth.admin.deleteUser(created.user.id);
      return json({ error: "Não foi possível vincular o acesso ao funcionário. Nenhuma conta parcial foi mantida." }, 500);
    }

    return json({ success: true, user_id: created.user.id, username });
  }

  if (action === "set_active") {
    const userId = String(body.user_id ?? "");
    const active = body.active;
    if (!/^[0-9a-f-]{36}$/i.test(userId) || typeof active !== "boolean") {
      return json({ error: "Informe o usuário e o estado desejado." }, 400);
    }
    if (userId === authData.user.id && !active) {
      return json({ error: "Você não pode desativar a própria conta enquanto está conectado." }, 400);
    }

    const { data: target, error: targetError } = await admin
      .from("omega_acessos")
      .select("user_id, ativo")
      .eq("user_id", userId)
      .maybeSingle();
    if (targetError) return json({ error: "Não foi possível localizar a conta." }, 500);
    if (!target) return json({ error: "Usuário não encontrado." }, 404);

    const { error: authUpdateError } = await admin.auth.admin.updateUserById(userId, {
      ban_duration: active ? "none" : "876000h",
    });
    if (authUpdateError) return json({ error: "Não foi possível atualizar o estado da conta no Auth." }, 500);

    const { error: accessUpdateError } = await admin
      .from("omega_acessos")
      .update({ ativo: active })
      .eq("user_id", userId);
    if (accessUpdateError) {
      await admin.auth.admin.updateUserById(userId, { ban_duration: target.ativo ? "none" : "876000h" });
      return json({ error: "Não foi possível atualizar o acesso no cadastro. A alteração no Auth foi revertida." }, 500);
    }
    return json({ success: true, active });
  }

  if (action === "reset_password") {
    const userId = String(body.user_id ?? "");
    const password = String(body.password ?? "");
    if (!/^[0-9a-f-]{36}$/i.test(userId) || password.length < 8 || password.length > 128) {
      return json({ error: "Informe o usuário e uma nova senha com pelo menos 8 caracteres." }, 400);
    }
    const { data: target, error: targetError } = await admin
      .from("omega_acessos")
      .select("user_id")
      .eq("user_id", userId)
      .maybeSingle();
    if (targetError) return json({ error: "Não foi possível localizar a conta." }, 500);
    if (!target) return json({ error: "Usuário não encontrado." }, 404);

    const { error } = await admin.auth.admin.updateUserById(userId, { password });
    if (error) return json({ error: "Não foi possível redefinir a senha." }, 400);
    return json({ success: true });
  }

  return json({ error: "Ação desconhecida." }, 400);
});
