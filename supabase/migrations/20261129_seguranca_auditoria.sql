-- OmegaCMMS: primeira migração de segurança e auditoria
-- ALVO: branch auth-individual-dev
-- IMPORTANTE: este arquivo NÃO foi executado no Supabase.
-- Revise e faça backup antes de executar em qualquer ambiente.
--
-- O que faz:
-- 1. Cria verificadores seguros de usuário ativo e administrador.
-- 2. Substitui as políticas permissivas "logados" nas tabelas operacionais e aplica autoria/permissões específicas às OS.
-- 3. Restringe a leitura de omega_auditoria a administradores ativos.
-- 4. Mantém omega_acessos com leitura apenas do próprio usuário.
-- 5. Cria auditoria automática de INSERT/UPDATE/DELETE nas seis tabelas operacionais.
--
-- O que NÃO faz:
-- - Não cria usuários no Supabase Auth.
-- - Não altera nem apaga registros existentes.
-- - Não altera a interface/login do aplicativo.
-- - Não atribui autoria retroativa às OS antigas: elas ficam sem criador conhecido e só Marcos pode editá-las/excluí-las.
-- - Não implementa ainda a gestão de usuários pelo Marcos.
--
-- Pré-requisitos conferidos no diagnóstico:
-- - omega_auditoria.id é identity ALWAYS.
-- - omega_auditoria.operacao aceita INSERT, UPDATE e DELETE.
-- - omega_acessos.mecanico_id referencia mecanicos.id.
-- - As tabelas já possuem RLS habilitado.
--
-- Execute somente depois de revisar o arquivo e confirmar backup.

BEGIN;

-- Funções privilegiadas ficam em schema não exposto pela API.
CREATE SCHEMA IF NOT EXISTS omega_private;
REVOKE ALL ON SCHEMA omega_private FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA omega_private TO authenticated;

-- 1) Função interna: verifica se o usuário autenticado tem acesso ativo.
-- SECURITY DEFINER permite consultar omega_acessos sem recursão de RLS.
CREATE OR REPLACE FUNCTION omega_private.omega_usuario_ativo()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.omega_acessos oa
    WHERE oa.user_id = auth.uid()
      AND oa.ativo IS TRUE
  );
$$;

-- 2) Função interna: verifica se o usuário ativo pode gerenciar contas.
CREATE OR REPLACE FUNCTION omega_private.omega_pode_gerenciar_usuarios()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.omega_acessos oa
    WHERE oa.user_id = auth.uid()
      AND oa.ativo IS TRUE
      AND oa.pode_gerenciar_usuarios IS TRUE
  );
$$;

-- As funções só precisam ser chamadas pelas políticas de usuários autenticados.
REVOKE ALL ON FUNCTION omega_private.omega_usuario_ativo() FROM PUBLIC;
REVOKE ALL ON FUNCTION omega_private.omega_pode_gerenciar_usuarios() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION omega_private.omega_usuario_ativo() TO authenticated;
GRANT EXECUTE ON FUNCTION omega_private.omega_pode_gerenciar_usuarios() TO authenticated;

-- 3) Remove as políticas antigas conhecidas e cria políticas de usuário ativo.
DROP POLICY IF EXISTS logados ON public.anexos;
DROP POLICY IF EXISTS logados ON public.categorias;
DROP POLICY IF EXISTS logados ON public.mecanicos;
DROP POLICY IF EXISTS logados ON public.ordens_servico;
DROP POLICY IF EXISTS logados ON public.revisoes;
DROP POLICY IF EXISTS logados ON public.veiculos;

DROP POLICY IF EXISTS omega_usuarios_ativos ON public.anexos;
CREATE POLICY omega_usuarios_ativos
ON public.anexos
FOR ALL TO authenticated
USING (omega_private.omega_usuario_ativo())
WITH CHECK (omega_private.omega_usuario_ativo());

DROP POLICY IF EXISTS omega_usuarios_ativos ON public.categorias;
CREATE POLICY omega_usuarios_ativos
ON public.categorias
FOR ALL TO authenticated
USING (omega_private.omega_usuario_ativo())
WITH CHECK (omega_private.omega_usuario_ativo());

-- Todos os usuários ativos podem consultar a equipe, mas somente administradores
-- podem criar/alterar/excluir perfis. O vínculo de identidade vem de omega_acessos.
DROP POLICY IF EXISTS omega_usuarios_ativos ON public.mecanicos;
DROP POLICY IF EXISTS omega_mecanicos_leitura_ativos ON public.mecanicos;
DROP POLICY IF EXISTS omega_mecanicos_administra ON public.mecanicos;

CREATE POLICY omega_mecanicos_leitura_ativos
ON public.mecanicos
FOR SELECT TO authenticated
USING (omega_private.omega_usuario_ativo());

CREATE POLICY omega_mecanicos_administra
ON public.mecanicos
FOR ALL TO authenticated
USING (omega_private.omega_pode_gerenciar_usuarios())
WITH CHECK (omega_private.omega_pode_gerenciar_usuarios());

-- Ordens de serviço: qualquer usuário ativo pode consultar e abrir OS.
-- A autoria é definida no banco e não pode ser falsificada pelo navegador.
ALTER TABLE public.ordens_servico
  ADD COLUMN IF NOT EXISTS criado_por uuid
  REFERENCES auth.users(id) ON DELETE SET NULL;

COMMENT ON COLUMN public.ordens_servico.criado_por IS
  'UUID Auth de quem abriu originalmente a OS. NULL identifica OS legadas sem autoria recuperável.';

CREATE OR REPLACE FUNCTION omega_private.omega_os_definir_criador()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.criado_por := auth.uid();
  ELSE
    NEW.criado_por := OLD.criado_por;
  END IF;
  RETURN NEW;
END;
$;

REVOKE ALL ON FUNCTION omega_private.omega_os_definir_criador() FROM PUBLIC;

DROP TRIGGER IF EXISTS omega_os_definir_criador ON public.ordens_servico;
CREATE TRIGGER omega_os_definir_criador
BEFORE INSERT OR UPDATE ON public.ordens_servico
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_os_definir_criador();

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

DROP POLICY IF EXISTS omega_usuarios_ativos ON public.revisoes;
CREATE POLICY omega_usuarios_ativos
ON public.revisoes
FOR ALL TO authenticated
USING (omega_private.omega_usuario_ativo())
WITH CHECK (omega_private.omega_usuario_ativo());

DROP POLICY IF EXISTS omega_usuarios_ativos ON public.veiculos;
CREATE POLICY omega_usuarios_ativos
ON public.veiculos
FOR ALL TO authenticated
USING (omega_private.omega_usuario_ativo())
WITH CHECK (omega_private.omega_usuario_ativo());

-- 4) omega_acessos: usuário consulta somente o próprio vínculo.
-- Não criamos políticas de INSERT/UPDATE/DELETE para clientes.
DROP POLICY IF EXISTS omega_acessos_consultar_proprio ON public.omega_acessos;

CREATE POLICY omega_acessos_consultar_proprio
ON public.omega_acessos
FOR SELECT TO authenticated
USING (user_id = auth.uid());

-- 5) omega_auditoria: somente administradores ativos podem consultar.
-- Nenhuma política de escrita é criada para clientes.
DROP POLICY IF EXISTS omega_auditoria_leitura_autenticados ON public.omega_auditoria;

CREATE POLICY omega_auditoria_leitura_administradores
ON public.omega_auditoria
FOR SELECT TO authenticated
USING (omega_private.omega_pode_gerenciar_usuarios());

-- 6) Função de auditoria automática.
-- O ator vem de auth.uid(); não é recebido do navegador.
CREATE OR REPLACE FUNCTION omega_private.omega_registrar_auditoria()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $$
DECLARE
  v_ator_usuario text;
  v_ator_nome text;
  v_registro jsonb;
  v_anterior jsonb := NULL;
  v_novo jsonb := NULL;
  v_registro_id text;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_anterior := to_jsonb(OLD);
    v_registro := v_anterior;
  ELSIF TG_OP = 'UPDATE' THEN
    v_anterior := to_jsonb(OLD);
    v_novo := to_jsonb(NEW);
    v_registro := v_novo;
  ELSE
    v_novo := to_jsonb(NEW);
    v_registro := v_novo;
  END IF;

  v_registro_id := v_registro ->> 'id';

  -- Escritas via service_role não carregam auth.uid(). A Edge Function registra
  -- essas ações explicitamente com o ator validado; não gravar ator vazio.
  IF auth.uid() IS NULL THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;

  SELECT oa.usuario, m.nome
    INTO v_ator_usuario, v_ator_nome
  FROM public.omega_acessos oa
  LEFT JOIN public.mecanicos m
    ON m.id = oa.mecanico_id
  WHERE oa.user_id = auth.uid()
    AND oa.ativo IS TRUE;

  INSERT INTO public.omega_auditoria (
    tabela,
    registro_id,
    operacao,
    ator_id,
    ator_usuario,
    ator_nome,
    dados_anteriores,
    dados_novos
  )
  VALUES (
    TG_TABLE_NAME,
    v_registro_id,
    TG_OP,
    auth.uid(),
    v_ator_usuario,
    v_ator_nome,
    v_anterior,
    v_novo
  );

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;

  RETURN NEW;
END;
$$;

-- A função é executada pelos triggers; clientes não precisam chamá-la diretamente.
REVOKE ALL ON FUNCTION omega_private.omega_registrar_auditoria() FROM PUBLIC;

-- 7) Instala um gatilho por tabela operacional.
DROP TRIGGER IF EXISTS omega_auditoria_anexos ON public.anexos;
CREATE TRIGGER omega_auditoria_anexos
AFTER INSERT OR UPDATE OR DELETE ON public.anexos
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_registrar_auditoria();

DROP TRIGGER IF EXISTS omega_auditoria_categorias ON public.categorias;
CREATE TRIGGER omega_auditoria_categorias
AFTER INSERT OR UPDATE OR DELETE ON public.categorias
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_registrar_auditoria();

DROP TRIGGER IF EXISTS omega_auditoria_mecanicos ON public.mecanicos;
CREATE TRIGGER omega_auditoria_mecanicos
AFTER INSERT OR UPDATE OR DELETE ON public.mecanicos
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_registrar_auditoria();

DROP TRIGGER IF EXISTS omega_auditoria_ordens_servico ON public.ordens_servico;
CREATE TRIGGER omega_auditoria_ordens_servico
AFTER INSERT OR UPDATE OR DELETE ON public.ordens_servico
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_registrar_auditoria();

DROP TRIGGER IF EXISTS omega_auditoria_revisoes ON public.revisoes;
CREATE TRIGGER omega_auditoria_revisoes
AFTER INSERT OR UPDATE OR DELETE ON public.revisoes
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_registrar_auditoria();

DROP TRIGGER IF EXISTS omega_auditoria_veiculos ON public.veiculos;
CREATE TRIGGER omega_auditoria_veiculos
AFTER INSERT OR UPDATE OR DELETE ON public.veiculos
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_registrar_auditoria();

COMMIT;

-- Verificação após execução (execute separadamente, se desejar):
-- SELECT schemaname, tablename, policyname, cmd
-- FROM pg_policies
-- WHERE schemaname = 'public'
--   AND tablename IN ('anexos','categorias','mecanicos','ordens_servico','revisoes','veiculos','omega_acessos','omega_auditoria')
-- ORDER BY tablename, policyname;
--
-- SELECT trigger_name, event_object_table
-- FROM information_schema.triggers
-- WHERE trigger_schema = 'public'
--   AND trigger_name LIKE 'omega_auditoria_%'
-- ORDER BY event_object_table;
