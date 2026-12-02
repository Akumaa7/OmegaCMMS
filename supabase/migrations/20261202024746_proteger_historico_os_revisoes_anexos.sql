-- OmegaCMMS PRODUÇÃO: proteções incrementais de histórico, OS, revisões e anexos.
-- Consolida as correções validadas no TESTE; não importa nem altera dados operacionais.


-- Origem TESTE: supabase/migrations/20261201183405_revisoes_edicao_exclusao_segura.sql
-- OmegaCMMS TESTE: edição e exclusão segura de revisões.
-- Regras: mecânicos editam somente até 24h e sem reincidência;
-- administradores podem editar fora do prazo/com reincidência;
-- somente o usuário @marcos pode excluir revisões.
-- Registros antigos sem registrada_em permanecem sem horário presumido.

BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('public.revisoes') IS NULL
     OR to_regclass('public.anexos') IS NULL
     OR to_regclass('public.ordens_servico') IS NULL
     OR to_regclass('public.omega_acessos') IS NULL
     OR to_regprocedure('omega_private.omega_usuario_ativo()') IS NULL
     OR to_regprocedure('omega_private.omega_pode_gerenciar_usuarios()') IS NULL
  THEN
    RAISE EXCEPTION 'Pré-requisitos de segurança do OmegaCMMS ausentes; migration cancelada.';
  END IF;
END
$preflight$;

-- Novos registros recebem timestamp do servidor. Não preencher registros antigos nulos.
ALTER TABLE public.revisoes
  ALTER COLUMN registrada_em SET DEFAULT now();

CREATE OR REPLACE FUNCTION omega_private.omega_revisao_tem_reincidencia(p_revisao_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
  SELECT
    EXISTS (
      SELECT 1 FROM public.revisoes r
      WHERE r.id = p_revisao_id AND r.retorno_de IS NOT NULL
    )
    OR EXISTS (
      SELECT 1 FROM public.revisoes r
      WHERE r.retorno_de = p_revisao_id
    )
    OR EXISTS (
      SELECT 1 FROM public.ordens_servico o
      WHERE o.retorno_de = p_revisao_id
    )
    OR EXISTS (
      SELECT 1
      FROM public.revisoes r
      JOIN public.ordens_servico o ON o.id = r.os_id
      WHERE r.id = p_revisao_id
        AND jsonb_typeof(coalesce(o.retornos, '[]'::jsonb)) = 'array'
        AND jsonb_array_length(coalesce(o.retornos, '[]'::jsonb)) > 0
    );
$function$;

CREATE OR REPLACE FUNCTION omega_private.omega_pode_excluir_revisao()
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
      AND lower(oa.usuario) = 'marcos'
  );
$function$;

CREATE OR REPLACE FUNCTION omega_private.omega_revisao_pode_editar(p_revisao_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
  SELECT CASE
    WHEN NOT omega_private.omega_usuario_ativo() THEN false
    WHEN omega_private.omega_pode_gerenciar_usuarios() THEN true
    ELSE EXISTS (
      SELECT 1
      FROM public.revisoes r
      WHERE r.id = p_revisao_id
        AND r.registrada_em IS NOT NULL
        AND r.registrada_em <= now()
        AND r.registrada_em >= now() - interval '24 hours'
        AND NOT omega_private.omega_revisao_tem_reincidencia(r.id)
    )
  END;
$function$;

CREATE OR REPLACE FUNCTION omega_private.omega_revisao_definir_horario()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
BEGIN
  NEW.registrada_em := now();
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS omega_revisao_definir_horario ON public.revisoes;
CREATE TRIGGER omega_revisao_definir_horario
BEFORE INSERT ON public.revisoes
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_revisao_definir_horario();

CREATE OR REPLACE FUNCTION omega_private.omega_revisao_validar_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN NEW;
  END IF;

  IF NOT omega_private.omega_usuario_ativo() THEN
    RAISE EXCEPTION 'Usuário sem acesso ativo para editar revisões.'
      USING ERRCODE = '42501';
  END IF;

  -- Vínculos e autoria temporal são imutáveis para todos os perfis.
  -- A edição administrativa é ampla sobre os dados da revisão, não sobre a estrutura relacional.
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.veiculo_id IS DISTINCT FROM OLD.veiculo_id
     OR NEW.os_id IS DISTINCT FROM OLD.os_id
     OR NEW.retorno_de IS DISTINCT FROM OLD.retorno_de
     OR NEW.retorno_resp IS DISTINCT FROM OLD.retorno_resp
     OR NEW.registrada_em IS DISTINCT FROM OLD.registrada_em
  THEN
    RAISE EXCEPTION 'Não é permitido alterar os vínculos, a identidade ou o horário original da revisão.'
      USING ERRCODE = '42501';
  END IF;

  IF NOT omega_private.omega_pode_gerenciar_usuarios()
     AND NOT omega_private.omega_revisao_pode_editar(OLD.id)
  THEN
    RAISE EXCEPTION 'Edição bloqueada: prazo de 24 horas expirado, horário original indisponível ou revisão envolvida em reincidência.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS omega_revisao_validar_update ON public.revisoes;
CREATE TRIGGER omega_revisao_validar_update
BEFORE UPDATE ON public.revisoes
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_revisao_validar_update();

CREATE OR REPLACE FUNCTION omega_private.omega_revisao_validar_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  -- Exclusões em cascata de veículo continuam sujeitas à autorização já existente
  -- para excluir o veículo; exclusão direta de revisão é exclusiva de Marcos.
  IF pg_trigger_depth() > 1
     AND coalesce(auth.jwt() ->> 'role', '') = 'authenticated'
     AND omega_private.omega_pode_gerenciar_usuarios()
  THEN
    RETURN OLD;
  END IF;

  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN OLD;
  END IF;

  IF NOT omega_private.omega_pode_excluir_revisao() THEN
    RAISE EXCEPTION 'Somente o usuário Marcos pode excluir revisões.'
      USING ERRCODE = '42501';
  END IF;

  IF EXISTS (SELECT 1 FROM public.revisoes r WHERE r.retorno_de = OLD.id)
     OR EXISTS (SELECT 1 FROM public.ordens_servico o WHERE o.retorno_de = OLD.id)
  THEN
    RAISE EXCEPTION 'Exclusão bloqueada: outra revisão ou ordem de serviço depende desta revisão como origem de reincidência.'
      USING ERRCODE = '23503';
  END IF;

  RETURN OLD;
END;
$function$;

DROP TRIGGER IF EXISTS omega_revisao_validar_delete ON public.revisoes;
CREATE TRIGGER omega_revisao_validar_delete
BEFORE DELETE ON public.revisoes
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_revisao_validar_delete();

-- Revisões: políticas distintas por operação.
DROP POLICY IF EXISTS omega_usuarios_ativos ON public.revisoes;
DROP POLICY IF EXISTS omega_revisoes_leitura_ativos ON public.revisoes;
DROP POLICY IF EXISTS omega_revisoes_criar_ativos ON public.revisoes;
DROP POLICY IF EXISTS omega_revisoes_editar_regra_24h ON public.revisoes;
DROP POLICY IF EXISTS omega_revisoes_excluir_marcos ON public.revisoes;

CREATE POLICY omega_revisoes_leitura_ativos
ON public.revisoes FOR SELECT TO authenticated
USING (omega_private.omega_usuario_ativo());

CREATE POLICY omega_revisoes_criar_ativos
ON public.revisoes FOR INSERT TO authenticated
WITH CHECK (omega_private.omega_usuario_ativo());

CREATE POLICY omega_revisoes_editar_regra_24h
ON public.revisoes FOR UPDATE TO authenticated
USING (omega_private.omega_revisao_pode_editar(id))
WITH CHECK (omega_private.omega_revisao_pode_editar(id));

CREATE POLICY omega_revisoes_excluir_marcos
ON public.revisoes FOR DELETE TO authenticated
USING (omega_private.omega_pode_excluir_revisao());

-- Anexos ligados a revisões não podem ser removidos ou desvinculados por mecânicos.
DROP POLICY IF EXISTS omega_usuarios_ativos ON public.anexos;
DROP POLICY IF EXISTS omega_anexos_leitura_ativos ON public.anexos;
DROP POLICY IF EXISTS omega_anexos_criar_ativos ON public.anexos;
DROP POLICY IF EXISTS omega_anexos_editar_os_ou_marcos ON public.anexos;
DROP POLICY IF EXISTS omega_anexos_excluir_os_ou_marcos ON public.anexos;

CREATE POLICY omega_anexos_leitura_ativos
ON public.anexos FOR SELECT TO authenticated
USING (omega_private.omega_usuario_ativo());

CREATE POLICY omega_anexos_criar_ativos
ON public.anexos FOR INSERT TO authenticated
WITH CHECK (omega_private.omega_usuario_ativo());

CREATE POLICY omega_anexos_editar_os_ou_marcos
ON public.anexos FOR UPDATE TO authenticated
USING (
  omega_private.omega_usuario_ativo()
  AND (revisao_id IS NULL OR omega_private.omega_pode_excluir_revisao())
)
WITH CHECK (
  omega_private.omega_usuario_ativo()
  AND (revisao_id IS NULL OR omega_private.omega_pode_excluir_revisao())
);

CREATE POLICY omega_anexos_excluir_os_ou_marcos
ON public.anexos FOR DELETE TO authenticated
USING (
  omega_private.omega_usuario_ativo()
  AND (revisao_id IS NULL OR omega_private.omega_pode_excluir_revisao())
);

CREATE OR REPLACE FUNCTION omega_private.omega_anexo_revisao_proteger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role'
     OR omega_private.omega_pode_excluir_revisao()
  THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' AND OLD.revisao_id IS NOT NULL THEN
    RAISE EXCEPTION 'Somente Marcos pode remover anexos vinculados a revisões.'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'UPDATE'
     AND (NEW.revisao_id IS DISTINCT FROM OLD.revisao_id
       OR NEW.caminho IS DISTINCT FROM OLD.caminho)
  THEN
    RAISE EXCEPTION 'Não é permitido alterar o vínculo ou o caminho de um anexo.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS omega_anexo_revisao_proteger ON public.anexos;
CREATE TRIGGER omega_anexo_revisao_proteger
BEFORE UPDATE OR DELETE ON public.anexos
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_anexo_revisao_proteger();

-- Storage: preserva upload/leitura para usuários ativos; exclusão de foto de revisão é de Marcos.
DROP POLICY IF EXISTS os_fotos_usuarios_ativos ON storage.objects;
DROP POLICY IF EXISTS os_fotos_leitura_ativos ON storage.objects;
DROP POLICY IF EXISTS os_fotos_upload_ativos ON storage.objects;
DROP POLICY IF EXISTS os_fotos_atualizar_ativos ON storage.objects;
DROP POLICY IF EXISTS os_fotos_excluir_com_protecao_revisao ON storage.objects;

CREATE POLICY os_fotos_leitura_ativos
ON storage.objects FOR SELECT TO authenticated
USING (bucket_id = 'os-fotos' AND omega_private.omega_usuario_ativo());

CREATE POLICY os_fotos_upload_ativos
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (bucket_id = 'os-fotos' AND omega_private.omega_usuario_ativo());

CREATE POLICY os_fotos_atualizar_ativos
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'os-fotos' AND omega_private.omega_usuario_ativo())
WITH CHECK (bucket_id = 'os-fotos' AND omega_private.omega_usuario_ativo());

CREATE POLICY os_fotos_excluir_com_protecao_revisao
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'os-fotos'
  AND omega_private.omega_usuario_ativo()
  AND (
    omega_private.omega_pode_excluir_revisao()
    OR NOT EXISTS (
      SELECT 1 FROM public.anexos a
      WHERE a.caminho = storage.objects.name
        AND a.revisao_id IS NOT NULL
    )
  )
);

REVOKE ALL ON FUNCTION omega_private.omega_revisao_tem_reincidencia(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION omega_private.omega_pode_excluir_revisao() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION omega_private.omega_revisao_pode_editar(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION omega_private.omega_revisao_definir_horario() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION omega_private.omega_revisao_validar_update() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION omega_private.omega_revisao_validar_delete() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION omega_private.omega_anexo_revisao_proteger() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION omega_private.omega_revisao_tem_reincidencia(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION omega_private.omega_pode_excluir_revisao() TO authenticated;
GRANT EXECUTE ON FUNCTION omega_private.omega_revisao_pode_editar(uuid) TO authenticated;

-- Origem TESTE: supabase/migrations/20261201183628_proteger_exclusao_cadeia_reincidencia.sql
-- OmegaCMMS TESTE: preserva toda a cadeia de reincidência também na exclusão.
CREATE OR REPLACE FUNCTION omega_private.omega_revisao_validar_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF pg_trigger_depth() > 1
     AND coalesce(auth.jwt() ->> 'role', '') = 'authenticated'
     AND omega_private.omega_pode_gerenciar_usuarios()
  THEN
    RETURN OLD;
  END IF;

  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN OLD;
  END IF;

  IF NOT omega_private.omega_pode_excluir_revisao() THEN
    RAISE EXCEPTION 'Somente o usuário Marcos pode excluir revisões.'
      USING ERRCODE = '42501';
  END IF;

  IF OLD.retorno_de IS NOT NULL
     OR EXISTS (SELECT 1 FROM public.revisoes r WHERE r.retorno_de = OLD.id)
     OR EXISTS (SELECT 1 FROM public.ordens_servico o WHERE o.retorno_de = OLD.id)
     OR EXISTS (
       SELECT 1
       FROM public.ordens_servico o
       WHERE o.id = OLD.os_id
         AND jsonb_typeof(coalesce(o.retornos, '[]'::jsonb)) = 'array'
         AND jsonb_array_length(coalesce(o.retornos, '[]'::jsonb)) > 0
     )
  THEN
    RAISE EXCEPTION 'Exclusão bloqueada: esta revisão faz parte de uma cadeia de reincidência ou possui eventos de retorno. Preserve o histórico.'
      USING ERRCODE = '23503';
  END IF;

  RETURN OLD;
END;
$function$;


-- Origem TESTE: supabase/migrations/20261201183734_refinar_reincidencia_por_data.sql
-- Refinamento: numa OS reaberta, somente revisões anteriores ao evento de retorno
-- são consideradas envolvidas na reincidência. A revisão criada depois do retorno
-- para corrigir o problema volta a seguir a regra normal das 24 horas.
CREATE OR REPLACE FUNCTION omega_private.omega_revisao_tem_reincidencia(p_revisao_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
  SELECT
    EXISTS (
      SELECT 1 FROM public.revisoes r
      WHERE r.id = p_revisao_id AND r.retorno_de IS NOT NULL
    )
    OR EXISTS (
      SELECT 1 FROM public.revisoes r
      WHERE r.retorno_de = p_revisao_id
    )
    OR EXISTS (
      SELECT 1 FROM public.ordens_servico o
      WHERE o.retorno_de = p_revisao_id
    )
    OR EXISTS (
      SELECT 1
      FROM public.revisoes r
      JOIN public.ordens_servico o ON o.id = r.os_id
      CROSS JOIN LATERAL jsonb_array_elements(
        CASE WHEN jsonb_typeof(coalesce(o.retornos, '[]'::jsonb)) = 'array'
             THEN coalesce(o.retornos, '[]'::jsonb) ELSE '[]'::jsonb END
      ) ev
      WHERE r.id = p_revisao_id
        AND ev ->> 'tipo' = 'reabertura'
        AND (
          r.registrada_em IS NULL
          OR coalesce(ev ->> 'registrada_em', '') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$'
          OR (ev ->> 'registrada_em')::timestamptz > r.registrada_em
        )
    );
$function$;

CREATE OR REPLACE FUNCTION omega_private.omega_revisao_validar_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF pg_trigger_depth() > 1
     AND coalesce(auth.jwt() ->> 'role', '') = 'authenticated'
     AND omega_private.omega_pode_gerenciar_usuarios()
  THEN
    RETURN OLD;
  END IF;

  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN OLD;
  END IF;

  IF NOT omega_private.omega_pode_excluir_revisao() THEN
    RAISE EXCEPTION 'Somente o usuário Marcos pode excluir revisões.'
      USING ERRCODE = '42501';
  END IF;

  IF OLD.retorno_de IS NOT NULL
     OR EXISTS (SELECT 1 FROM public.revisoes r WHERE r.retorno_de = OLD.id)
     OR EXISTS (SELECT 1 FROM public.ordens_servico o WHERE o.retorno_de = OLD.id)
     OR EXISTS (
       SELECT 1
       FROM public.ordens_servico o
       CROSS JOIN LATERAL jsonb_array_elements(
         CASE WHEN jsonb_typeof(coalesce(o.retornos, '[]'::jsonb)) = 'array'
              THEN coalesce(o.retornos, '[]'::jsonb) ELSE '[]'::jsonb END
       ) ev
       WHERE o.id = OLD.os_id
         AND ev ->> 'tipo' = 'reabertura'
         AND (
           OLD.registrada_em IS NULL
           OR coalesce(ev ->> 'registrada_em', '') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$'
           OR (ev ->> 'registrada_em')::timestamptz > OLD.registrada_em
         )
     )
  THEN
    RAISE EXCEPTION 'Exclusão bloqueada: esta revisão faz parte de uma cadeia de reincidência. Preserve o histórico.'
      USING ERRCODE = '23503';
  END IF;

  RETURN OLD;
END;
$function$;


-- Origem TESTE: supabase/migrations/20261201183841_atomic_revision_edits.sql
-- Mantém os contadores previstos no veículo coerentes com a revisão editada.
-- Só atualiza cada campo se o valor do veículo ainda for exatamente o valor
-- anteriormente registrado nesta revisão; previsões alteradas depois são preservadas.
CREATE OR REPLACE FUNCTION omega_private.omega_revisao_sincronizar_previsao_veiculo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF NEW.prox_km IS DISTINCT FROM OLD.prox_km
     OR NEW.prox_hs IS DISTINCT FROM OLD.prox_hs
     OR NEW.prox_data IS DISTINCT FROM OLD.prox_data
  THEN
    UPDATE public.veiculos v
    SET prox_km = CASE
          WHEN v.prox_km IS NOT DISTINCT FROM OLD.prox_km THEN NEW.prox_km
          ELSE v.prox_km END,
        prox_hs = CASE
          WHEN v.prox_hs IS NOT DISTINCT FROM OLD.prox_hs THEN NEW.prox_hs
          ELSE v.prox_hs END,
        prox_data = CASE
          WHEN v.prox_data IS NOT DISTINCT FROM OLD.prox_data THEN NEW.prox_data
          ELSE v.prox_data END
    WHERE v.id = OLD.veiculo_id
      AND (
        (v.prox_km IS NOT DISTINCT FROM OLD.prox_km AND NEW.prox_km IS DISTINCT FROM OLD.prox_km)
        OR (v.prox_hs IS NOT DISTINCT FROM OLD.prox_hs AND NEW.prox_hs IS DISTINCT FROM OLD.prox_hs)
        OR (v.prox_data IS NOT DISTINCT FROM OLD.prox_data AND NEW.prox_data IS DISTINCT FROM OLD.prox_data)
      );
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS omega_revisao_sincronizar_previsao_veiculo ON public.revisoes;
CREATE TRIGGER omega_revisao_sincronizar_previsao_veiculo
AFTER UPDATE ON public.revisoes
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_revisao_sincronizar_previsao_veiculo();

REVOKE ALL ON FUNCTION omega_private.omega_revisao_sincronizar_previsao_veiculo() FROM PUBLIC, anon, authenticated;


-- Origem TESTE: supabase/migrations/20261201183922_preservar_os_reaberta_na_exclusao.sql
-- Exclusão: uma OS que já foi reaberta mantém toda a sua cadeia como histórico.
-- Mesmo a revisão mais recente dessa OS não pode ser apagada isoladamente por Marcos.
CREATE OR REPLACE FUNCTION omega_private.omega_revisao_validar_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF pg_trigger_depth() > 1
     AND coalesce(auth.jwt() ->> 'role', '') = 'authenticated'
     AND omega_private.omega_pode_gerenciar_usuarios()
  THEN
    RETURN OLD;
  END IF;

  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN OLD;
  END IF;

  IF NOT omega_private.omega_pode_excluir_revisao() THEN
    RAISE EXCEPTION 'Somente o usuário Marcos pode excluir revisões.'
      USING ERRCODE = '42501';
  END IF;

  IF OLD.retorno_de IS NOT NULL
     OR EXISTS (SELECT 1 FROM public.revisoes r WHERE r.retorno_de = OLD.id)
     OR EXISTS (SELECT 1 FROM public.ordens_servico o WHERE o.retorno_de = OLD.id)
     OR EXISTS (
       SELECT 1 FROM public.ordens_servico o
       WHERE o.id = OLD.os_id
         AND jsonb_typeof(coalesce(o.retornos, '[]'::jsonb)) = 'array'
         AND jsonb_array_length(coalesce(o.retornos, '[]'::jsonb)) > 0
     )
  THEN
    RAISE EXCEPTION 'Exclusão bloqueada: esta revisão pertence a uma cadeia de reincidência ou a uma OS reaberta. Preserve o histórico completo.'
      USING ERRCODE = '23503';
  END IF;

  RETURN OLD;
END;
$function$;


-- Origem TESTE: supabase/migrations/20261201184046_proteger_cascatas_historico.sql
-- Protege exclusividade de exclusão de revisões contra cascata por veículo
-- e preserva OS com revisão vinculada ou eventos de reabertura.
DROP POLICY IF EXISTS omega_usuarios_ativos ON public.veiculos;
DROP POLICY IF EXISTS omega_veiculos_leitura_ativos ON public.veiculos;
DROP POLICY IF EXISTS omega_veiculos_criar_ativos ON public.veiculos;
DROP POLICY IF EXISTS omega_veiculos_editar_ativos ON public.veiculos;
DROP POLICY IF EXISTS omega_veiculos_excluir_sem_historico_ou_marcos ON public.veiculos;

CREATE POLICY omega_veiculos_leitura_ativos
ON public.veiculos FOR SELECT TO authenticated
USING (omega_private.omega_usuario_ativo());

CREATE POLICY omega_veiculos_criar_ativos
ON public.veiculos FOR INSERT TO authenticated
WITH CHECK (omega_private.omega_usuario_ativo());

CREATE POLICY omega_veiculos_editar_ativos
ON public.veiculos FOR UPDATE TO authenticated
USING (omega_private.omega_usuario_ativo())
WITH CHECK (omega_private.omega_usuario_ativo());

CREATE POLICY omega_veiculos_excluir_sem_historico_ou_marcos
ON public.veiculos FOR DELETE TO authenticated
USING (
  omega_private.omega_usuario_ativo()
  AND (
    omega_private.omega_pode_excluir_revisao()
    OR (
      NOT EXISTS (
        SELECT 1 FROM public.revisoes r
        WHERE r.veiculo_id = veiculos.id
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.ordens_servico o
        WHERE o.veiculo_id = veiculos.id
          AND jsonb_typeof(coalesce(o.retornos, '[]'::jsonb)) = 'array'
          AND jsonb_array_length(coalesce(o.retornos, '[]'::jsonb)) > 0
      )
    )
  )
);

CREATE OR REPLACE FUNCTION omega_private.omega_os_validar_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  -- Exclusão em cascata de veículo: somente administrador (Marcos para veículo
  -- com revisões/retornos) pode remover o conjunto histórico.
  IF pg_trigger_depth() > 1
     AND coalesce(auth.jwt() ->> 'role', '') = 'authenticated'
     AND omega_private.omega_pode_gerenciar_usuarios()
  THEN
    RETURN OLD;
  END IF;

  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN OLD;
  END IF;

  IF EXISTS (SELECT 1 FROM public.revisoes r WHERE r.os_id = OLD.id) THEN
    RAISE EXCEPTION 'Esta OS está vinculada a uma revisão. Exclua a OS não é permitido; preserve o histórico da revisão.'
      USING ERRCODE = '23503';
  END IF;

  IF jsonb_typeof(coalesce(OLD.retornos, '[]'::jsonb)) = 'array'
     AND jsonb_array_length(coalesce(OLD.retornos, '[]'::jsonb)) > 0
  THEN
    RAISE EXCEPTION 'Esta OS possui eventos de reabertura. Preserve o histórico de reincidência.'
      USING ERRCODE = '23503';
  END IF;

  RETURN OLD;
END;
$function$;

DROP TRIGGER IF EXISTS omega_os_validar_delete ON public.ordens_servico;
CREATE TRIGGER omega_os_validar_delete
BEFORE DELETE ON public.ordens_servico
FOR EACH ROW EXECUTE FUNCTION omega_private.omega_os_validar_delete();

REVOKE ALL ON FUNCTION omega_private.omega_os_validar_delete() FROM PUBLIC, anon, authenticated;


-- Origem TESTE: supabase/migrations/20261201184153_proteger_os_e_retorno.sql
-- Reforça o bloqueio de exclusão de OS que seja, ela própria, um retorno de reincidência
-- ou que tenha anexos vinculados a revisões.
CREATE OR REPLACE FUNCTION omega_private.omega_os_validar_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF pg_trigger_depth() > 1
     AND coalesce(auth.jwt() ->> 'role', '') = 'authenticated'
     AND omega_private.omega_pode_gerenciar_usuarios()
  THEN
    RETURN OLD;
  END IF;

  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN OLD;
  END IF;

  IF OLD.retorno_de IS NOT NULL
     OR EXISTS (SELECT 1 FROM public.revisoes r WHERE r.os_id = OLD.id)
     OR EXISTS (
       SELECT 1 FROM public.anexos a
       WHERE a.os_id = OLD.id AND a.revisao_id IS NOT NULL
     )
  THEN
    RAISE EXCEPTION 'Esta OS possui vínculo com revisão ou anexo de revisão. Preserve o histórico.'
      USING ERRCODE = '23503';
  END IF;

  IF jsonb_typeof(coalesce(OLD.retornos, '[]'::jsonb)) = 'array'
     AND jsonb_array_length(coalesce(OLD.retornos, '[]'::jsonb)) > 0
  THEN
    RAISE EXCEPTION 'Esta OS possui eventos de reabertura. Preserve o histórico de reincidência.'
      USING ERRCODE = '23503';
  END IF;

  RETURN OLD;
END;
$function$;

DROP POLICY IF EXISTS omega_veiculos_excluir_sem_historico_ou_marcos ON public.veiculos;
CREATE POLICY omega_veiculos_excluir_sem_historico_ou_marcos
ON public.veiculos FOR DELETE TO authenticated
USING (
  omega_private.omega_usuario_ativo()
  AND (
    omega_private.omega_pode_excluir_revisao()
    OR (
      NOT EXISTS (
        SELECT 1 FROM public.revisoes r
        WHERE r.veiculo_id = veiculos.id
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.ordens_servico o
        WHERE o.veiculo_id = veiculos.id
          AND (
            o.retorno_de IS NOT NULL
            OR (jsonb_typeof(coalesce(o.retornos, '[]'::jsonb)) = 'array'
                AND jsonb_array_length(coalesce(o.retornos, '[]'::jsonb)) > 0)
          )
      )
    )
  )
);


-- Origem TESTE: supabase/migrations/20261201184230_os_delete_retorno_de.sql
CREATE OR REPLACE FUNCTION omega_private.omega_os_validar_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF pg_trigger_depth() > 1
     AND coalesce(auth.jwt() ->> 'role', '') = 'authenticated'
     AND omega_private.omega_pode_gerenciar_usuarios()
  THEN
    RETURN OLD;
  END IF;

  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN OLD;
  END IF;

  IF OLD.retorno_de IS NOT NULL
     OR EXISTS (SELECT 1 FROM public.revisoes r WHERE r.os_id = OLD.id)
     OR EXISTS (
       SELECT 1 FROM public.anexos a
       WHERE a.os_id = OLD.id AND a.revisao_id IS NOT NULL
     )
  THEN
    RAISE EXCEPTION 'Esta OS possui vínculo com revisão ou anexo de revisão. Preserve o histórico.'
      USING ERRCODE = '23503';
  END IF;

  IF jsonb_typeof(coalesce(OLD.retornos, '[]'::jsonb)) = 'array'
     AND jsonb_array_length(coalesce(OLD.retornos, '[]'::jsonb)) > 0
  THEN
    RAISE EXCEPTION 'Esta OS possui eventos de reabertura. Preserve o histórico de reincidência.'
      USING ERRCODE = '23503';
  END IF;

  RETURN OLD;
END;
$function$;


-- Origem TESTE: supabase/migrations/20261201184408_corrigir_trigger_exclusao_anexos_os.sql
-- Corrige retorno do trigger de anexos: DELETE permitido em foto de OS
-- deve retornar OLD; RETURN NEW (NULL) cancelaria silenciosamente a exclusão.
CREATE OR REPLACE FUNCTION omega_private.omega_anexo_revisao_proteger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $function$
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role'
     OR omega_private.omega_pode_excluir_revisao()
  THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.revisao_id IS NOT NULL THEN
      RAISE EXCEPTION 'Somente Marcos pode remover anexos vinculados a revisões.'
        USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;

  IF NEW.revisao_id IS DISTINCT FROM OLD.revisao_id
     OR NEW.caminho IS DISTINCT FROM OLD.caminho
  THEN
    RAISE EXCEPTION 'Não é permitido alterar o vínculo ou o caminho de um anexo.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$function$;


-- Origem TESTE: supabase/migrations/20261202021103_allow_reopening_attachment_stages.sql
-- Permite anexos das etapas de abertura, resposta e eventos de reabertura da OS.
-- O identificador do evento é UUID, preservando o vínculo individual de cada foto.
ALTER TABLE public.anexos
  DROP CONSTRAINT IF EXISTS anexos_etapa_check;

ALTER TABLE public.anexos
  ADD CONSTRAINT anexos_etapa_check
  CHECK (
    etapa IN ('abertura', 'resposta')
    OR etapa ~ '^reabertura:[0-9a-fA-F-]{36}$'
  );


-- Origem TESTE: supabase/migrations/20261202021226_remove_duplicate_mechanics_select_policy.sql
-- Evita duas políticas permissivas concorrentes para SELECT em public.mecanicos.
-- A leitura continua disponível a todo usuário ativo; escrita segue exclusiva do administrador.
DROP POLICY IF EXISTS omega_mecanicos_administra ON public.mecanicos;

CREATE POLICY omega_mecanicos_administra_insert
ON public.mecanicos FOR INSERT TO authenticated
WITH CHECK (omega_private.omega_pode_gerenciar_usuarios());

CREATE POLICY omega_mecanicos_administra_update
ON public.mecanicos FOR UPDATE TO authenticated
USING (omega_private.omega_pode_gerenciar_usuarios())
WITH CHECK (omega_private.omega_pode_gerenciar_usuarios());

CREATE POLICY omega_mecanicos_administra_delete
ON public.mecanicos FOR DELETE TO authenticated
USING (omega_private.omega_pode_gerenciar_usuarios());

