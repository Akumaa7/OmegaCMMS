-- OmegaCMMS: somente Marcos e o administrador; mecânicos operam ocorrências atribuídas.
-- Motoristas continuam exclusivamente leitura pelo fluxo autenticado da Edge Function.

ALTER TABLE public.omega_acessos
  ADD CONSTRAINT omega_acessos_admin_exclusivo_marcos
  CHECK (
    (tipo_perfil = 'administrador'
      AND usuario = 'marcos'
      AND pode_gerenciar_usuarios IS TRUE)
    OR
    (tipo_perfil = 'mecanico'
      AND usuario NOT IN ('marcos', 'motoristas')
      AND pode_gerenciar_usuarios IS FALSE)
    OR
    (tipo_perfil = 'motorista'
      AND usuario = 'motoristas'
      AND pode_gerenciar_usuarios IS FALSE)
  );

CREATE OR REPLACE FUNCTION omega_private.omega_usuario_ativo()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET row_security TO 'off'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.omega_acessos oa
    WHERE oa.user_id = auth.uid()
      AND oa.ativo IS TRUE
      AND oa.tipo_perfil IN ('administrador', 'mecanico')
  );
$function$;

CREATE OR REPLACE FUNCTION omega_private.omega_pode_gerenciar_usuarios()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET row_security TO 'off'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.omega_acessos oa
    WHERE oa.user_id = auth.uid()
      AND oa.ativo IS TRUE
      AND oa.usuario = 'marcos'
      AND oa.tipo_perfil = 'administrador'
      AND oa.pode_gerenciar_usuarios IS TRUE
  );
$function$;

CREATE OR REPLACE FUNCTION omega_private.omega_pode_excluir_revisao()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET row_security TO 'off'
AS $function$
  SELECT omega_private.omega_pode_gerenciar_usuarios();
$function$;

CREATE OR REPLACE FUNCTION omega_private.omega_usuario_mecanico_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET row_security TO 'off'
AS $function$
  SELECT oa.mecanico_id
  FROM public.omega_acessos oa
  WHERE oa.user_id = auth.uid()
    AND oa.ativo IS TRUE
    AND oa.tipo_perfil = 'mecanico'
  LIMIT 1;
$function$;

REVOKE ALL ON FUNCTION omega_private.omega_usuario_mecanico_id() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION omega_private.omega_usuario_mecanico_id() TO authenticated;

CREATE OR REPLACE FUNCTION omega_private.omega_os_problemas_validar_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'omega_private', 'pg_temp'
SET row_security TO 'off'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_mecanico_id uuid;
  v_autor_no_prazo boolean;
  v_responsavel boolean;
BEGIN
  IF coalesce(auth.jwt() ->> 'role', '') = 'service_role' THEN
    RETURN NEW;
  END IF;

  IF NOT omega_private.omega_usuario_ativo() THEN
    RAISE EXCEPTION 'Acesso restrito a administradores e mecânicos ativos.'
      USING ERRCODE = '42501';
  END IF;

  IF omega_private.omega_pode_gerenciar_usuarios() THEN
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.os_id IS DISTINCT FROM OLD.os_id
     OR NEW.criado_por IS DISTINCT FROM OLD.criado_por
     OR NEW.criado_em IS DISTINCT FROM OLD.criado_em
     OR NEW.ordem IS DISTINCT FROM OLD.ordem
     OR NEW.retorno_de IS DISTINCT FROM OLD.retorno_de
     OR NEW.retorno_resp IS DISTINCT FROM OLD.retorno_resp
  THEN
    RAISE EXCEPTION 'Os vínculos e a autoria da ocorrência não podem ser alterados.'
      USING ERRCODE = '42501';
  END IF;

  SELECT oa.mecanico_id
    INTO v_mecanico_id
  FROM public.omega_acessos oa
  WHERE oa.user_id = v_uid
    AND oa.ativo IS TRUE
    AND oa.tipo_perfil = 'mecanico'
  LIMIT 1;

  v_autor_no_prazo :=
    OLD.criado_por = v_uid
    AND OLD.criado_em <= now()
    AND OLD.criado_em >= now() - interval '24 hours';

  v_responsavel :=
    v_mecanico_id IS NOT NULL
    AND OLD.atribuido_mecanico_id = v_mecanico_id;

  IF v_autor_no_prazo THEN
    IF NOT v_responsavel AND (
      NEW.status IS DISTINCT FROM OLD.status
      OR NEW.resolvido_em IS DISTINCT FROM OLD.resolvido_em
      OR NEW.resolvido_por IS DISTINCT FROM OLD.resolvido_por
      OR NEW.justificativa_encerramento IS DISTINCT FROM OLD.justificativa_encerramento
      OR NEW.peca_aguardada IS DISTINCT FROM OLD.peca_aguardada
      OR NEW.observacao_peca IS DISTINCT FROM OLD.observacao_peca
      OR NEW.pecas_solicitadas IS DISTINCT FROM OLD.pecas_solicitadas
      OR NEW.observacao_solicitacao IS DISTINCT FROM OLD.observacao_solicitacao
    ) THEN
      RAISE EXCEPTION 'O autor pode editar os dados da ocorrência por 24 horas; o atendimento cabe ao mecânico responsável.'
        USING ERRCODE = '42501';
    END IF;

    RETURN NEW;
  END IF;

  IF v_mecanico_id IS NULL THEN
    RAISE EXCEPTION 'Somente o administrador ou o mecânico responsável pode atualizar esta ocorrência.'
      USING ERRCODE = '42501';
  END IF;

  IF NOT v_responsavel THEN
    IF OLD.atribuido_mecanico_id IS NOT NULL
       OR NEW.atribuido_mecanico_id IS DISTINCT FROM v_mecanico_id
       OR NEW.status IS DISTINCT FROM 'em_andamento'
    THEN
      RAISE EXCEPTION 'Só é permitido assumir uma ocorrência sem responsável, atribuindo-a ao próprio mecânico.'
        USING ERRCODE = '42501';
    END IF;
  ELSE
    IF NEW.atribuido_mecanico_id IS DISTINCT FROM v_mecanico_id
       AND NEW.atribuido_mecanico_id IS NOT NULL
    THEN
      RAISE EXCEPTION 'O mecânico responsável não pode transferir a ocorrência para outra pessoa.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.atribuido_mecanico_id IS NULL
       AND NEW.status IS DISTINCT FROM 'pendente'
    THEN
      RAISE EXCEPTION 'Ao devolver a ocorrência à fila, a situação deve voltar para pendente.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.atribuido_mecanico_id = v_mecanico_id
       AND NEW.status NOT IN ('em_andamento', 'aguardando_peca', 'resolvido', 'nao_executado')
    THEN
      RAISE EXCEPTION 'Transição de situação não permitida para o mecânico responsável.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF NEW.categoria IS DISTINCT FROM OLD.categoria
     OR NEW.tipo IS DISTINCT FROM OLD.tipo
     OR NEW.descricao IS DISTINCT FROM OLD.descricao
  THEN
    RAISE EXCEPTION 'Somente o autor dentro do prazo ou o administrador pode editar o relato da ocorrência.'
      USING ERRCODE = '42501';
  END IF;

  IF OLD.status IN ('resolvido', 'nao_executado') AND (
    NEW.atribuido_mecanico_id IS DISTINCT FROM OLD.atribuido_mecanico_id
    OR NEW.resolvido_em IS DISTINCT FROM OLD.resolvido_em
    OR NEW.resolvido_por IS DISTINCT FROM OLD.resolvido_por
    OR NEW.justificativa_encerramento IS DISTINCT FROM OLD.justificativa_encerramento
    OR NEW.peca_aguardada IS DISTINCT FROM OLD.peca_aguardada
    OR NEW.observacao_peca IS DISTINCT FROM OLD.observacao_peca
    OR NEW.pecas_solicitadas IS DISTINCT FROM OLD.pecas_solicitadas
    OR NEW.observacao_solicitacao IS DISTINCT FROM OLD.observacao_solicitacao
  ) THEN
    RAISE EXCEPTION 'Ocorrências concluídas não podem ser alteradas.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS omega_os_problemas_validar_update ON public.os_problemas;
CREATE TRIGGER omega_os_problemas_validar_update
BEFORE UPDATE ON public.os_problemas
FOR EACH ROW
EXECUTE FUNCTION omega_private.omega_os_problemas_validar_update();

DROP POLICY IF EXISTS omega_os_problemas_atualizar_ativos ON public.os_problemas;
CREATE POLICY omega_os_problemas_atualizar_ativos
ON public.os_problemas
FOR UPDATE
TO authenticated
USING (
  omega_private.omega_usuario_ativo()
  AND (
    omega_private.omega_pode_gerenciar_usuarios()
    OR (
      criado_por = (SELECT auth.uid())
      AND criado_em <= now()
      AND criado_em >= now() - interval '24 hours'
    )
    OR atribuido_mecanico_id = (SELECT omega_private.omega_usuario_mecanico_id())
    OR atribuido_mecanico_id IS NULL
  )
)
WITH CHECK (
  omega_private.omega_usuario_ativo()
  AND (
    omega_private.omega_pode_gerenciar_usuarios()
    OR (
      criado_por = (SELECT auth.uid())
      AND criado_em <= now()
      AND criado_em >= now() - interval '24 hours'
    )
    OR atribuido_mecanico_id = (SELECT omega_private.omega_usuario_mecanico_id())
    OR atribuido_mecanico_id IS NULL
  )
);

DROP POLICY IF EXISTS omega_os_problemas_excluir_admin ON public.os_problemas;
DROP POLICY IF EXISTS omega_os_problemas_excluir_autor_ou_admin ON public.os_problemas;
CREATE POLICY omega_os_problemas_excluir_autor_ou_admin
ON public.os_problemas
FOR DELETE
TO authenticated
USING (
  omega_private.omega_usuario_ativo()
  AND (
    omega_private.omega_pode_gerenciar_usuarios()
    OR (
      criado_por = (SELECT auth.uid())
      AND criado_em <= now()
      AND criado_em >= now() - interval '24 hours'
    )
  )
  AND NOT EXISTS (
    SELECT 1 FROM public.revisoes r WHERE r.problema_id = os_problemas.id
  )
);

DROP POLICY IF EXISTS omega_revisoes_criar_ativos ON public.revisoes;
CREATE POLICY omega_revisoes_criar_ativos
ON public.revisoes
FOR INSERT
TO authenticated
WITH CHECK (
  omega_private.omega_usuario_ativo()
  AND (
    problema_id IS NULL
    OR omega_private.omega_pode_gerenciar_usuarios()
    OR EXISTS (
      SELECT 1
      FROM public.os_problemas p
      WHERE p.id = revisoes.problema_id
        AND p.os_id = revisoes.os_id
        AND p.atribuido_mecanico_id = (SELECT omega_private.omega_usuario_mecanico_id())
    )
  )
);
