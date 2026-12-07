// Supabase Edge Function: gerenciar-usuarios
// Deploy with JWT verification enabled. The service-role key is used only here.
import { createClient } from "npm:@supabase/supabase-js@2";
import { isSharedMotoristAccount } from "../_shared/motorist-access.ts";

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
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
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
    .select("user_id, mecanico_id, usuario, ativo, pode_gerenciar_usuarios, tipo_perfil")
    .eq("user_id", authData.user.id)
    .maybeSingle();

  if (callerError) return json({ error: "Não foi possível validar as permissões." }, 500);
  if (!caller?.ativo || caller.usuario !== "marcos" || caller.tipo_perfil !== "administrador" || caller.pode_gerenciar_usuarios !== true) {
    return json({ error: "Apenas um administrador ativo pode gerenciar usuários." }, 403);
  }

  const { data: callerMechanic, error: callerMechanicError } = await admin
    .from("mecanicos")
    .select("nome")
    .eq("id", caller.mecanico_id)
    .maybeSingle();
  if (callerMechanicError) return json({ error: "Não foi possível identificar o administrador." }, 500);

  // Escritas administrativas usam service_role e não carregam auth.uid() no banco.
  // O ator é obtido da sessão validada acima, nunca do corpo enviado pelo navegador.
  // Senhas e tokens nunca são incluídos no histórico.
  const registrarAuditoria = async (entry: {
    tabela: string;
    registro_id: string;
    operacao: "INSERT" | "UPDATE" | "DELETE";
    dados_anteriores?: unknown;
    dados_novos?: unknown;
  }) => {
    const { error } = await admin.from("omega_auditoria").insert({
      ...entry,
      ator_id: authData.user.id,
      ator_usuario: caller.usuario,
      ator_nome: callerMechanic?.nome ?? null,
    });
    return error;
  };

  let body: Record<string, unknown>;
  try {
    const parsed: unknown = await req.json();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return json({ error: "Corpo da solicitação inválido." }, 400);
    }
    body = parsed as Record<string, unknown>;
  } catch {
    return json({ error: "Corpo da solicitação inválido." }, 400);
  }

  const action = body.action;

  if (action === "list") {
    const { data: accessRows, error } = await admin
      .from("omega_acessos")
      .select("user_id, mecanico_id, usuario, pode_gerenciar_usuarios, ativo, criado_em, tipo_perfil")
      .neq("tipo_perfil", "motorista")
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
    if (username === "motoristas") return json({ error: "Esse nome é reservado para o acesso compartilhado dos motoristas." }, 409);
    if (!usernamePattern.test(username)) {
      return json({ error: "Usuário deve ter 3 a 30 caracteres: letras minúsculas, números, ponto, hífen ou sublinhado." }, 400);
    }
    if (name.length < 2 || name.length > 100) return json({ error: "Informe o nome completo do funcionário." }, 400);
    if (password.length < 8 || password.length > 128) return json({ error: "A senha inicial deve ter pelo menos 8 caracteres." }, 400);

    const { data: existing, error: existingError } = await admin
      .from("omega_acessos")
      .select("user_id")
      .eq("usuario", username)
      .maybeSingle();
    if (existingError) return json({ error: "Não foi possível verificar se o nome de usuário já existe." }, 500);
    if (existing) return json({ error: "Esse nome de usuário já está em uso." }, 409);

    // Reutiliza um perfil de mecânico existente com o mesmo nome, se ainda não tiver conta.
    // Isso evita duplicar pessoas que já aparecem na equipe/histórico do sistema.
    const { data: matchingMechanics, error: mechanicLookupError } = await admin
      .from("mecanicos")
      .select("id, nome")
      .eq("nome", name)
      .limit(2);
    if (mechanicLookupError) return json({ error: "Não foi possível verificar o cadastro do funcionário." }, 500);
    if ((matchingMechanics ?? []).length > 1) {
      return json({ error: "Há mais de um perfil com esse nome. Corrija os cadastros duplicados antes de criar o acesso." }, 409);
    }

    let mechanicId: string;
    let createdMechanic = false;
    if (matchingMechanics?.length === 1) {
      mechanicId = matchingMechanics[0].id;
      const { data: linked, error: linkedError } = await admin
        .from("omega_acessos")
        .select("user_id")
        .eq("mecanico_id", mechanicId)
        .maybeSingle();
      if (linkedError) return json({ error: "Não foi possível verificar se o perfil já possui uma conta." }, 500);
      if (linked) return json({ error: "Esse perfil já está vinculado a uma conta. Use outro perfil ou confira a lista de usuários." }, 409);
    } else {
      mechanicId = crypto.randomUUID();
      const { error: mechanicError } = await admin.from("mecanicos").insert({ id: mechanicId, nome: name });
      if (mechanicError) {
        return json({ error: "Não foi possível criar o cadastro do funcionário. Confira os campos obrigatórios da tabela de mecânicos." }, 500);
      }
      createdMechanic = true;
    }

    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email: emailFor(username),
      password,
      email_confirm: true,
      user_metadata: {},
    });
    if (createError || !created.user) {
      if (createdMechanic) await admin.from("mecanicos").delete().eq("id", mechanicId);
      const duplicate = /already|registered|exists|duplicate/i.test(createError?.message ?? "");
      return json({
        error: duplicate
          ? "Esse nome de usuário já está cadastrado no serviço de autenticação."
          : "Não foi possível criar a conta. Confira as regras de senha do Supabase.",
      }, duplicate ? 409 : 400);
    }

    const { error: accessError } = await admin.from("omega_acessos").insert({
      user_id: created.user.id,
      mecanico_id: mechanicId,
      usuario: username,
      tipo_perfil: "mecanico",
      pode_gerenciar_usuarios: false,
      ativo: true,
    });
    if (accessError) {
      if (createdMechanic) await admin.from("mecanicos").delete().eq("id", mechanicId);
      await admin.auth.admin.deleteUser(created.user.id);
      const duplicate = accessError.code === "23505";
      return json({
        error: duplicate
          ? "O nome de usuário ou o perfil já foi vinculado a outra conta. Atualize a lista e tente novamente."
          : "Não foi possível vincular o acesso ao funcionário. A conta parcial foi revertida.",
      }, duplicate ? 409 : 500);
    }

    const auditRows = [
      ...(createdMechanic ? [{
        tabela: "mecanicos",
        registro_id: mechanicId,
        operacao: "INSERT",
        ator_id: authData.user.id,
        ator_usuario: caller.usuario,
        ator_nome: callerMechanic?.nome ?? null,
        dados_anteriores: null,
        dados_novos: { id: mechanicId, nome: name },
      }] : []),
      {
        tabela: "omega_acessos",
        registro_id: created.user.id,
        operacao: "INSERT",
        ator_id: authData.user.id,
        ator_usuario: caller.usuario,
        ator_nome: callerMechanic?.nome ?? null,
        dados_anteriores: null,
        dados_novos: {
          user_id: created.user.id,
          mecanico_id: mechanicId,
          usuario: username,
          pode_gerenciar_usuarios: false,
          ativo: true,
        },
      },
    ];
    const { error: auditError } = await admin.from("omega_auditoria").insert(auditRows);
    if (auditError) {
      await admin.from("omega_acessos").delete().eq("user_id", created.user.id);
      await admin.auth.admin.deleteUser(created.user.id);
      if (createdMechanic) await admin.from("mecanicos").delete().eq("id", mechanicId);
      return json({ error: "A conta não foi concluída porque o histórico de auditoria falhou. A criação foi revertida." }, 500);
    }

    return json({ success: true, user_id: created.user.id, username });
  }

  if (action === "set_active") {
    const userId = String(body.user_id ?? "");
    const active = body.active;
    if (!uuidPattern.test(userId) || typeof active !== "boolean") {
      return json({ error: "Informe o usuário e o estado desejado." }, 400);
    }
    if (userId === authData.user.id && !active) {
      return json({ error: "Você não pode desativar a própria conta enquanto está conectado." }, 400);
    }

    const { data: target, error: targetError } = await admin
      .from("omega_acessos")
      .select("user_id, usuario, tipo_perfil, ativo")
      .eq("user_id", userId)
      .maybeSingle();
    if (targetError) return json({ error: "Não foi possível localizar a conta." }, 500);
    if (!target) return json({ error: "Usuário não encontrado." }, 404);
    if (isSharedMotoristAccount(target)) {
      return json({ error: "A conta compartilhada dos motoristas só pode ser administrada pelo painel específico de motoristas." }, 409);
    }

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

    const auditError = await registrarAuditoria({
      tabela: "omega_acessos",
      registro_id: userId,
      operacao: "UPDATE",
      dados_anteriores: { user_id: userId, ativo: target.ativo },
      dados_novos: { user_id: userId, ativo: active },
    });
    if (auditError) {
      await admin.from("omega_acessos").update({ ativo: target.ativo }).eq("user_id", userId);
      await admin.auth.admin.updateUserById(userId, { ban_duration: target.ativo ? "none" : "876000h" });
      return json({ error: "O histórico falhou; a alteração de acesso foi revertida." }, 500);
    }
    return json({ success: true, active });
  }

  if (action === "reset_password") {
    const userId = String(body.user_id ?? "");
    const password = String(body.password ?? "");
    if (!uuidPattern.test(userId) || password.length < 8 || password.length > 128) {
      return json({ error: "Informe o usuário e uma nova senha com pelo menos 8 caracteres." }, 400);
    }
    const { data: target, error: targetError } = await admin
      .from("omega_acessos")
      .select("user_id, usuario, tipo_perfil")
      .eq("user_id", userId)
      .maybeSingle();
    if (targetError) return json({ error: "Não foi possível localizar a conta." }, 500);
    if (!target) return json({ error: "Usuário não encontrado." }, 404);
    if (isSharedMotoristAccount(target)) {
      return json({ error: "A senha da conta compartilhada deve ser alterada pelo painel específico de motoristas, para manter o Auth e o Vault sincronizados." }, 409);
    }

    const { error } = await admin.auth.admin.updateUserById(userId, { password });
    if (error) return json({ error: "Não foi possível redefinir a senha. Confira as regras de senha do Supabase." }, 400);

    const auditError = await registrarAuditoria({
      tabela: "auth.users",
      registro_id: userId,
      operacao: "UPDATE",
      dados_anteriores: null,
      dados_novos: { evento: "redefinicao_de_senha", user_id: userId },
    });
    if (auditError) {
      return json({ error: "A senha foi alterada, mas não foi possível registrar a auditoria. Avise o administrador do sistema." }, 500);
    }
    return json({ success: true });
  }

  return json({ error: "Ação desconhecida." }, 400);
});
