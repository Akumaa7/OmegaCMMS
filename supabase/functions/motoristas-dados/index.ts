import { createClient } from "npm:@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS"};
const json=(v:unknown,s=200)=>new Response(JSON.stringify(v),{status:s,headers:{...cors,"Content-Type":"application/json"}});
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({error:"Método não permitido."},405);
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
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
 const [v,o,r]=await Promise.all([
  admin.from("veiculos").select("id,placa,chassi,marca,modelo,ano,cor,km,hs,setor,prox_km,prox_hs,prox_data").order("placa"),
  admin.from("ordens_servico").select("id,veiculo_id,km,hs,descricao,prioridade,solicitante,data,status,aberta_em,resolvida_em,resolvida_em_hora,categoria").order("data",{ascending:false}),
  admin.from("revisoes").select("id,veiculo_id,data,registrada_em,tipo,km,hs,descricao,pecas,prox_km,prox_hs,prox_data,os_id").order("data",{ascending:false})
 ]);
 if(v.error||o.error||r.error)return json({error:"Não foi possível carregar os dados autorizados."},500);
 return json({veiculos:v.data||[],ordens_servico:o.data||[],revisoes:r.data||[]});
});