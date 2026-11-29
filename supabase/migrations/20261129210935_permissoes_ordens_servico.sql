-- OmegaCMMS: autoria e permissões de Ordens de Serviço
-- ALVO: branch permissoes-os-dev; aplicar primeiro no ambiente de testes.
-- Esta migração NÃO foi executada. Não altera nem apaga OS existentes.
--
-- Regra:
--   Marcos (pode_gerenciar_usuarios=true): pode editar e excluir qualquer OS.
--   Demais usuários ativos: podem editar somente OS criada pela própria conta.
--   Demais usuários ativos: não podem excluir OS.
--   Todos os usuários ativos continuam podendo consultar e abrir OS.
--
-- OS antigas ficam com criado_por NULL. Como não há autoria confiável,
-- somente Marcos poderá editá-las ou excluí-las.
--
-- Pré-requisito: as funções omega_private.omega_usuario_ativo() e
-- omega_private.omega_pode_gerenciar_usuarios() já existem no projeto.

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('omega_private.omega_usuario_ativo()') IS NULL
     OR to_regprocedure('omega_private.omega_pode_gerenciar_usuarios()') IS NULL THEN
    RAISE EXCEPTION 'Funções de segurança Omega ausentes. Aplique/revise primeiro a migração de segurança e auditoria.';
  END IF;
END;
$$;

ALTER TABLE public.ordens_servico
  ADD COLUMN IF NOT EXISTS criado_por uuid
  REFERENCES auth.users(id) ON DELETE SET NULL;

COMMENT ON COLUMN public.ordens_servico.criado_por IS
  'UUID Auth de quem abriu originalmente a OS. NULL identifica OS legadas sem autoria recuperável.';

CREATE INDEX IF NOT EXISTS ordens_servico_criado_por_idx
  ON public.ordens_servico (criado_por);

-- A autoria vem sempre da sessão validada pelo Supabase, nunca do formulário.
-- Em UPDATE, o valor original é preservado para impedir transferência da autoria.
CREATE OR REPLACE FUNCTION omega_private.omega_os_definir_criador()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.criado_por := auth.uid();
  ELSE
    NEW.criado_por := OLD.criado_por;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION omega_private.omega_os_definir_criador() FROM PUBLIC;

DROP TRIGGER IF EXISTS omega_os_definir_criador ON public.ordens_servico;
CREATE TRIGGER omega_os_definir_criador
BEFORE INSERT OR UPDATE ON public.ordens_servico
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_os_definir_criador();

-- Substitui a política FOR ALL anterior por uma política para cada operação.
DROP POLICY IF EXISTS omega_usuarios_ativos ON public.ordens_servico;
DROP POLICY IF EXISTS omega_os_leitura_ativos ON public.ordens_servico;
DROP POLICY IF EXISTS omega_os_criar_propria ON public.ordens_servico;
DROP POLICY IF EXISTS omega_os_editar_propria_ou_admin ON public.ordens_servico;
DROP POLICY IF EXISTS omega_os_excluir_admin ON public.ordens_servico;

CREATE POLICY omega_os_leitura_ativos
ON public.ordens_servico
FOR SELECT TO authenticated
USING (omega_private.omega_usuario_ativo());

CREATE POLICY omega_os_criar_propria
ON public.ordens_servico
FOR INSERT TO authenticated
WITH CHECK (
  omega_private.omega_usuario_ativo()
  AND criado_por = (SELECT auth.uid())
);

CREATE POLICY omega_os_editar_propria_ou_admin
ON public.ordens_servico
FOR UPDATE TO authenticated
USING (
  omega_private.omega_usuario_ativo()
  AND (
    criado_por = (SELECT auth.uid())
    OR omega_private.omega_pode_gerenciar_usuarios()
  )
)
WITH CHECK (
  omega_private.omega_usuario_ativo()
  AND (
    criado_por = (SELECT auth.uid())
    OR omega_private.omega_pode_gerenciar_usuarios()
  )
);

CREATE POLICY omega_os_excluir_admin
ON public.ordens_servico
FOR DELETE TO authenticated
USING (omega_private.omega_pode_gerenciar_usuarios());

COMMIT;
