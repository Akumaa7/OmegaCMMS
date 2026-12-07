import { createClient } from "npm:@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS"};
const json=(v:unknown,s=200)=>new Response(JSON.stringify(v),{status:s,headers:{...cors,"Content-Type":"application/json"}});
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({error:"Método não permitido."},405);
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
 let knownPhotoIds:string[]=[];try{const body=await req.json();if(Array.isArray(body?.known_photo_ids))knownPhotoIds=body.known_photo_ids.filter((id:unknown)=>typeof id==="string")}catch{}
 const knownPhotoSet=new Set(knownPhotoIds);
 const auth=req.headers.get("Authorization")||"";
 if(!auth.startsWith("Bearer "))return json({error:"Sessão não informada."},401);
 const token=auth.slice(7),client=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:{Authorization:auth}}}),admin=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data:u,error:ue}=await client.auth.getUser(token);
 if(ue||!u.user)return json({error:"Sessão inválida."},401);
 const {data:access,error:ae}=await admin.from("omega_acessos").select("user_id,ativo,tipo_perfil,usuario").eq("user_id",u.user.id).maybeSingle();
 if(ae||!access?.ativo||access.tipo_perfil!=="motorista"||access.usuario!=="motoristas")return json({error:"Acesso exclusivo à conta de motoristas."},403);
 const parts=token.split(".");let claims:any={};try{if(parts.length!==3)throw new Error("jwt");const payload=parts[1].replace(/-/g,"+").replace(/_/g,"/");claims=JSON.parse(atob(payload.padEnd(Math.ceil(payload.length/4)*4,"=")))}catch{return json({error:"Token inválido."},401)}
 if(claims.sub!==u.user.id||typeof claims.session_id!=="string"||! /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(claims.session_id)||!Number.isSafeInteger(Number(claims.iat)))return json({error:"Sessão inválida."},401);
 const {data:cfg,error:ce}=await admin.from("omega_motoristas_config").select("atualizado_em,senha_expira_em").eq("singleton",true).maybeSingle();
 if(ce||!cfg)return json({error:"Conta de motoristas não configurada."},403);
 if(Number(claims.iat||0)*1000 < new Date(cfg.atualizado_em).getTime()-5000)return json({error:"A senha foi renovada. Saia e entre novamente com a senha atual."},401);
 const {data:sessionValid,error:sessionError}=await admin.rpc("omega_motoristas_session_valid",{p_user_id:u.user.id,p_session_id:claims.session_id});
 if(sessionError||sessionValid!==true)return json({error:"Esta sessão é anterior à última troca de senha. Entre novamente com a senha atual."},401);
 if(new Date(cfg.senha_expira_em).getTime()<=Date.now()-5*60*1000)return json({error:"A senha expirou e aguarda renovação automática."},401);
 const [v,o,r,p,c,a,m,cat]=await Promise.all([
  admin.from("veiculos").select("id,placa,chassi,marca,modelo,ano,cor,km,hs,setor,prox_km,prox_hs,prox_data").order("placa"),
  admin.from("ordens_servico").select("id,numero,veiculo_id,km,hs,descricao,prioridade,solicitante,data,status,aberta_em,resolvida_em,resolvida_em_hora,resolvida_por,categoria,tipo,retorno_de,retorno_resp,retornos,criado_por").order("data",{ascending:false}),
  admin.from("revisoes").select("id,veiculo_id,data,registrada_em,tipo,km,hs,descricao,pecas,prox_km,prox_hs,prox_data,os_id,problema_id,mecanico_nome,custo,causa_raiz,retorno_de,retorno_resp,categoria").order("data",{ascending:false}),
  admin.from("os_problemas").select("id,os_id,categoria,tipo,descricao,status,atribuido_mecanico_id,criado_por,criado_em,atualizado_em,resolvido_em,resolvido_por,justificativa_encerramento,retorno_de,retorno_resp,ordem,peca_aguardada,observacao_peca,pecas_solicitadas,observacao_solicitacao").order("ordem"),
  admin.from("os_problema_comentarios").select("id,problema_id,conteudo,criado_por,autor_nome,criado_em").order("criado_em"),
  admin.from("anexos").select("id,os_id,revisao_id,problema_id,etapa,caminho,legenda,criado_em").order("criado_em"),
  admin.from("mecanicos").select("id,nome").order("nome"),
  admin.from("categorias").select("id,nome").order("nome")
 ]);
 if(v.error||o.error||r.error||p.error||c.error||a.error||m.error||cat.error)return json({error:"Não foi possível carregar o histórico completo autorizado."},500);
 const anexos=await Promise.all((a.data||[]).map(async (item)=>{
  if(knownPhotoSet.has(item.id))return item;
  const {data:photo}=await admin.storage.from("os-fotos").createSignedUrl(item.caminho,600);
  return {...item,signed_url:photo?.signedUrl||null};
 }));
 return json({veiculos:v.data||[],ordens_servico:o.data||[],revisoes:r.data||[],os_problemas:p.data||[],os_problema_comentarios:c.data||[],anexos,mecanicos:m.data||[],categorias:cat.data||[]});
});