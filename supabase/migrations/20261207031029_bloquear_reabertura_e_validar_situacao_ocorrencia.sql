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

  IF OLD.status IN ('resolvido', 'nao_executado')
     AND NEW.status IS DISTINCT FROM OLD.status
  THEN
    RAISE EXCEPTION 'Ocorrências concluídas não podem ser reabertas.'
      USING ERRCODE = '42501';
  END IF;

  IF NEW.status NOT IN ('pendente', 'em_andamento', 'aguardando_peca', 'resolvido', 'nao_executado') THEN
    RAISE EXCEPTION 'Situação de ocorrência inválida.'
      USING ERRCODE = '23514';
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
