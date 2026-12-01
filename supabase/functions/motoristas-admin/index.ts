import { createSupabaseContext } from "npm:@supabase/server@1";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info, x-omega-cron-timestamp, x-omega-cron-signature","Access-Control-Allow-Methods":"POST, OPTIONS"};
const json=(v:unknown,s=200)=>new Response(JSON.stringify(v),{status:s,headers:{...cors,"Content-Type":"application/json"}});
const rand=(n=24)=>{const b=new Uint8Array(n);crypto.getRandomValues(b);return btoa(String.fromCharCode(...b)).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/g,"");};
const toHex=(v:ArrayBuffer)=>Array.from(new Uint8Array(v),b=>b.toString(16).padStart(2,"0")).join("");
const equalSafe=(a:string,b:string)=>{if(a.length!==b.length)return false;let diff=0;for(let i=0;i<a.length;i++)diff|=a.charCodeAt(i)^b.charCodeAt(i);return diff===0};
const verifyCron=async(secret:string,timestamp:string,signature:string,bodyText:string)=>{
 const seconds=Number(timestamp);
 if(!Number.isSafeInteger(seconds)||Math.abs(Date.now()/1000-seconds)>300||! /^[0-9a-f]{64}$/i.test(signature))return false;
 const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
 const mac=await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(timestamp+"."+bodyText));
 return equalSafe(toHex(mac),signature.toLowerCase());
};
const email="motoristas@usuarios.omega.invalid";
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({error:"Método não permitido."},405);
 const {data:ctx,error:ctxError}=await createSupabaseContext(req,{auth:["user","publishable"]});
 if(ctxError)return json(ctxError.toJSON(),ctxError.status);
 const admin=ctx.supabaseAdmin;
 let bodyText="",body:any={};
 try{bodyText=await req.text();body=JSON.parse(bodyText)}catch{return json({error:"Solicitação inválida."},400)}
 // HMAC usa JSON canônico para não depender dos espaços adicionados pelo serializador JSONB do PostgreSQL.
 const canonicalBody=JSON.stringify(body);
 const action=String(body.action||"");
 const cronCall=ctx.authMode==="publishable";
 if(cronCall){
  const timestamp=req.headers.get("x-omega-cron-timestamp")||"";
  const signature=req.headers.get("x-omega-cron-signature")||"";
  const {data:cronSecret,error:secretError}=await admin.rpc("omega_motoristas_get_secret",{p_name:"omega_motoristas_cron_secret"});
  if(action!=="rotate"||secretError||typeof cronSecret!=="string"||!await verifyCron(cronSecret,timestamp,signature,canonicalBody))return json({error:"Assinatura de agendamento inválida ou expirada."},401);
 }else{
  const actorId=String(ctx.userClaims?.sub||"");
  if(!actorId)return json({error:"Sessão inválida."},401);
  const {data:row,error:e}=await admin.from("omega_acessos").select("user_id,ativo,pode_gerenciar_usuarios,tipo_perfil,usuario").eq("user_id",actorId).maybeSingle();
  if(e||!row?.ativo||!row.pode_gerenciar_usuarios||row.tipo_perfil==="motorista"||row.usuario!=="marcos")return json({error:"Apenas administrador ativo pode consultar ou configurar a senha."},403);
 }
 const generate=async()=>{
  const password=rand(30)+"aA9!";
  const {data:found,error:findErr}=await admin.from("omega_acessos").select("user_id").eq("usuario","motoristas").maybeSingle();
  if(findErr)throw new Error("Falha ao localizar a conta de motoristas.");
  let userId=found?.user_id;
  let createdUser=false;
  let oldPassword:string|null=null;
  let oldAccess:any=null;

  if(userId){
   const {data:access,error:accessReadErr}=await admin.from("omega_acessos").select("user_id,mecanico_id,tipo_perfil,pode_gerenciar_usuarios,ativo").eq("user_id",userId).maybeSingle();
   if(accessReadErr||!access)throw new Error("Não foi possível validar o cadastro atual dos motoristas.");
   if(!access.ativo)throw new Error("A conta de motoristas está desativada. A rotação não irá reativá-la.");
   oldAccess=access;

   const {data:storedPassword,error:storedErr}=await admin.rpc("omega_motoristas_get_secret",{p_name:"omega_motoristas_password"});
   if(storedErr)throw new Error("Não foi possível recuperar a senha anterior do Vault. A senha atual não foi alterada.");
   oldPassword=typeof storedPassword==="string"?storedPassword:null;
   if(!oldPassword)throw new Error("Não existe senha anterior recuperável no Vault. A rotação foi interrompida sem alterar a conta.");

   const {error:authErr}=await admin.auth.admin.updateUserById(userId,{password});
   if(authErr)throw new Error("Não foi possível renovar a senha no Auth.");

   const {error:secretErr}=await admin.rpc("omega_motoristas_set_secret",{p_name:"omega_motoristas_password",p_secret:password});
   if(secretErr){
    const rollback=await admin.auth.admin.updateUserById(userId,{password:oldPassword});
    if(rollback.error)throw new Error("Falha ao salvar a senha no Vault e a reversão da senha também falhou. Suspenda o acesso dos motoristas e faça recuperação administrativa.");
    throw new Error("Falha ao salvar a nova senha no Vault. A senha anterior foi restaurada.");
   }

   const {error:accessErr}=await admin.from("omega_acessos").update({tipo_perfil:"motorista",mecanico_id:null,pode_gerenciar_usuarios:false}).eq("user_id",userId);
   if(accessErr){
    const [secretRollback,authRollback]=await Promise.all([
     admin.rpc("omega_motoristas_set_secret",{p_name:"omega_motoristas_password",p_secret:oldPassword}),
     admin.auth.admin.updateUserById(userId,{password:oldPassword})
    ]);
    if(secretRollback.error||authRollback.error)throw new Error("Falha ao atualizar o perfil e a reversão automática não foi concluída. Suspenda o acesso e faça recuperação administrativa.");
    throw new Error("Não foi possível confirmar o perfil de motorista. A senha anterior foi restaurada.");
   }
  }else{
   const {data:created,error:createErr}=await admin.auth.admin.createUser({email,password,email_confirm:true,user_metadata:{omega_role:"motorista"}});
   if(createErr||!created.user)throw new Error("Não foi possível criar a conta de autenticação de motoristas.");
   userId=created.user.id;
   createdUser=true;

   const {error:insertErr}=await admin.from("omega_acessos").insert({user_id:userId,mecanico_id:null,usuario:"motoristas",tipo_perfil:"motorista",pode_gerenciar_usuarios:false,ativo:true});
   if(insertErr){
    await admin.auth.admin.deleteUser(userId);
    throw new Error("Não foi possível registrar o perfil de motorista.");
   }

   const {error:secretErr}=await admin.rpc("omega_motoristas_set_secret",{p_name:"omega_motoristas_password",p_secret:password});
   if(secretErr){
    await admin.from("omega_acessos").delete().eq("user_id",userId);
    await admin.auth.admin.deleteUser(userId);
    throw new Error("Não foi possível armazenar a senha no Vault. A conta recém-criada foi removida.");
   }
  }

  const expires=new Date(Date.now()+7*24*60*60*1000).toISOString();
  const {error:cfgErr}=await admin.from("omega_motoristas_config").upsert({singleton:true,user_id:userId,senha_expira_em:expires,atualizado_em:new Date().toISOString()},{onConflict:"singleton"});
  if(cfgErr){
   if(createdUser){
    await admin.from("omega_acessos").delete().eq("user_id",userId);
    await admin.auth.admin.deleteUser(userId);
   }else{
    const [secretRollback,authRollback,accessRollback]=await Promise.all([
     admin.rpc("omega_motoristas_set_secret",{p_name:"omega_motoristas_password",p_secret:oldPassword!}),
     admin.auth.admin.updateUserById(userId!,{password:oldPassword!}),
     admin.from("omega_acessos").update({mecanico_id:oldAccess.mecanico_id,tipo_perfil:oldAccess.tipo_perfil,pode_gerenciar_usuarios:oldAccess.pode_gerenciar_usuarios,ativo:oldAccess.ativo}).eq("user_id",userId!)
    ]);
    if(secretRollback.error||authRollback.error||accessRollback.error)throw new Error("Falha ao atualizar a validade e a reversão automática não foi concluída. Suspenda o acesso e faça recuperação administrativa.");
   }
   throw new Error("Não foi possível atualizar a validade da senha. A alteração da conta foi revertida.");
  }
  return {userId,expires,password};
 };
 try{
  if(cronCall){const {data:cfg}=await admin.from("omega_motoristas_config").select("senha_expira_em").eq("singleton",true).maybeSingle();if(cfg?.senha_expira_em&&new Date(cfg.senha_expira_em).getTime()>Date.now())return json({success:true,skipped:true,expires_at:cfg.senha_expira_em});}
  if(action==="setup"||action==="rotate"){
   if(action==="setup"){
    const cron=rand(40);
    const {error}=await admin.rpc("omega_motoristas_set_secret",{p_name:"omega_motoristas_cron_secret",p_secret:cron});
    if(error)return json({error:"Não foi possível preparar o segredo do agendamento. A conta não foi alterada."},500);
   }
   const result=await generate();
   if(action==="setup"){
    return json({success:true,password:result.password,expires_at:result.expires,username:"motoristas",schedule:"A configuração do agendamento será verificada pelo servidor."});
   }
   return json({success:true,...(cronCall?{}:{password:result.password}),expires_at:result.expires});
  }
  if(action==="status"){
   const {data:cfg}=await admin.from("omega_motoristas_config").select("senha_expira_em,atualizado_em,user_id").eq("singleton",true).maybeSingle();
   const {data:user}=await admin.from("omega_acessos").select("ativo").eq("usuario","motoristas").maybeSingle();
   const {data:secret}=await admin.rpc("omega_motoristas_get_secret",{p_name:"omega_motoristas_password"});
   return json({exists:!!cfg&&!!secret,active:!!user?.ativo,expires_at:cfg?.senha_expira_em||null,password:secret||null});
  }
  if(action==="rotate_now"){
   const result=await generate();return json({success:true,password:result.password,expires_at:result.expires});
  }
  return json({error:"Ação desconhecida."},400);
 }catch(e){return json({error:e instanceof Error?e.message:"Erro interno."},500)}
});