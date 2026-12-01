-- RASCUNHO DE MIGRATION INCREMENTAL PARA PRODUÇÃO
-- NÃO EXECUTAR DIRETAMENTE SEM BACKUP E APROVAÇÃO DA JANELA DE IMPLANTAÇÃO.
-- Compatível com o estado de produção auditado em 2026-11-30.
-- Não cria/recria tabelas operacionais, não apaga dados e não configura cron.
-- Cron/Vault secrets/Edge Functions são etapas separadas do runbook.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.ordens_servico') IS NULL
     OR to_regclass('public.revisoes') IS NULL
     OR to_regclass('public.omega_acessos') IS NULL
     OR to_regclass('public.omega_auditoria') IS NULL
     OR to_regprocedure('omega_private.omega_usuario_ativo()') IS NULL
     OR to_regprocedure('omega_private.omega_pode_gerenciar_usuarios()') IS NULL
  THEN
    RAISE EXCEPTION 'Pre-requisitos do OmegaCMMS ausentes. Interrompendo sem aplicar alterações.';
  END IF;
  IF to_regclass('vault.secrets') IS NULL
     OR to_regclass('vault.decrypted_secrets') IS NULL
  THEN
    RAISE EXCEPTION 'Supabase Vault não está disponível neste projeto.';
  END IF;
END
$preflight$;

-- Campos aditivos usados pelo fluxo atualizado e pela linha do tempo.
ALTER TABLE public.ordens_servico
  ADD COLUMN IF NOT EXISTS aberta_em timestamptz,
  ADD COLUMN IF NOT EXISTS resolvida_em_hora timestamptz,
  ADD COLUMN IF NOT EXISTS retornos jsonb NOT NULL DEFAULT '[]'::jsonb;

ALTER TABLE public.revisoes
  ADD COLUMN IF NOT EXISTS registrada_em timestamptz;

-- Perfil compartilhado de motorista: não possui vínculo com mecânico.
ALTER TABLE public.omega_acessos
  ALTER COLUMN mecanico_id DROP NOT NULL;

ALTER TABLE public.omega_acessos
  ADD COLUMN IF NOT EXISTS tipo_perfil text NOT NULL DEFAULT 'mecanico';

-- Migração segura de uma conta compartilhada preexistente, se houver.
-- Em produção auditada ainda não existe essa conta; o UPDATE fica sem efeito.
UPDATE public.omega_acessos
SET tipo_perfil='motorista'
WHERE usuario='motoristas' AND mecanico_id IS NULL;

UPDATE public.omega_acessos
SET tipo_perfil='administrador'
WHERE pode_gerenciar_usuarios IS TRUE AND usuario <> 'motoristas';

DO $constraint$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='public.omega_acessos'::regclass
      AND conname='omega_acessos_tipo_perfil_check'
  ) THEN
    ALTER TABLE public.omega_acessos
      ADD CONSTRAINT omega_acessos_tipo_perfil_check
      CHECK (tipo_perfil IN ('mecanico','administrador','motorista'));
  END IF;
END
$constraint$;

-- Integridade: somente motorista pode ficar sem vínculo de mecânico.
DO $profile_link$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='public.omega_acessos'::regclass
      AND conname='omega_acessos_perfil_vinculo_check'
  ) THEN
    ALTER TABLE public.omega_acessos
      ADD CONSTRAINT omega_acessos_perfil_vinculo_check
      CHECK (
        (tipo_perfil='motorista' AND mecanico_id IS NULL)
        OR
        (tipo_perfil IN ('mecanico','administrador') AND mecanico_id IS NOT NULL)
      );
  END IF;
END
$profile_link$;

CREATE TABLE IF NOT EXISTS public.omega_motoristas_config (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  senha_expira_em timestamptz,
  atualizado_em timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.omega_motoristas_config ENABLE ROW LEVEL SECURITY;

CREATE INDEX IF NOT EXISTS omega_motoristas_config_user_id_idx
  ON public.omega_motoristas_config(user_id);
CREATE INDEX IF NOT EXISTS ordens_servico_retorno_de_idx
  ON public.ordens_servico(retorno_de);
CREATE INDEX IF NOT EXISTS revisoes_retorno_de_idx
  ON public.revisoes(retorno_de);
REVOKE ALL ON public.omega_motoristas_config FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.omega_motoristas_config TO service_role;

-- Motoristas não consultam as tabelas operacionais diretamente.
-- A leitura permitida a esse perfil é feita pela Edge Function motoristas-dados.
CREATE OR REPLACE FUNCTION omega_private.omega_usuario_ativo()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.omega_acessos oa
    WHERE oa.user_id = auth.uid()
      AND oa.ativo IS TRUE
      AND oa.tipo_perfil <> 'motorista'
  );
$function$;

REVOKE ALL ON FUNCTION omega_private.omega_usuario_ativo() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION omega_private.omega_usuario_ativo() TO authenticated;

-- Defesa em profundidade: motorista nunca satisfaz a função administrativa.
CREATE OR REPLACE FUNCTION omega_private.omega_pode_gerenciar_usuarios()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.omega_acessos oa
    WHERE oa.user_id = auth.uid()
      AND oa.ativo IS TRUE
      AND oa.tipo_perfil <> 'motorista'
      AND oa.pode_gerenciar_usuarios IS TRUE
  );
$function$;

REVOKE ALL ON FUNCTION omega_private.omega_pode_gerenciar_usuarios() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION omega_private.omega_pode_gerenciar_usuarios() TO authenticated;

-- Os RPCs abaixo só podem ser chamados pelo service_role (Edge Functions).
CREATE OR REPLACE FUNCTION public.omega_motoristas_set_secret(p_name text, p_secret text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = vault, public, pg_temp
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'not allowed';
  END IF;
  IF p_name NOT IN ('omega_motoristas_password','omega_motoristas_cron_secret') THEN
    RAISE EXCEPTION 'invalid secret name';
  END IF;
  IF p_secret IS NULL OR length(p_secret) < 20 THEN
    RAISE EXCEPTION 'invalid secret';
  END IF;

  SELECT id INTO v_id FROM vault.secrets WHERE name=p_name LIMIT 1;
  IF v_id IS NULL THEN
    PERFORM vault.create_secret(p_secret,p_name,'Credencial protegida do OmegaCMMS - produção');
  ELSE
    PERFORM vault.update_secret(v_id,p_secret,p_name,'Credencial protegida do OmegaCMMS - produção');
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.omega_motoristas_get_secret(p_name text)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = vault, public, pg_temp
AS $function$
DECLARE
  v text;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') <> 'service_role' THEN
    RAISE EXCEPTION 'not allowed';
  END IF;
  IF p_name NOT IN ('omega_motoristas_password','omega_motoristas_cron_secret') THEN
    RAISE EXCEPTION 'invalid secret name';
  END IF;
  SELECT decrypted_secret INTO v
  FROM vault.decrypted_secrets
  WHERE name=p_name
  LIMIT 1;
  RETURN v;
END;
$function$;

CREATE OR REPLACE FUNCTION public.omega_motoristas_session_valid(p_user_id uuid,p_session_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
SET row_security = off
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM auth.sessions s
    JOIN public.omega_motoristas_config c ON c.singleton IS TRUE
    WHERE s.id=p_session_id
      AND s.user_id=p_user_id
      AND c.user_id=p_user_id
      AND s.created_at >= c.atualizado_em
  );
$function$;

REVOKE ALL ON FUNCTION public.omega_motoristas_set_secret(text,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.omega_motoristas_get_secret(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.omega_motoristas_session_valid(uuid,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.omega_motoristas_set_secret(text,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.omega_motoristas_get_secret(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.omega_motoristas_session_valid(uuid,uuid) TO service_role;