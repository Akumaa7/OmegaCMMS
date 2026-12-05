BEGIN;
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);

CREATE SEQUENCE IF NOT EXISTS public.ordens_servico_numero_seq;
ALTER TABLE public.ordens_servico ADD COLUMN IF NOT EXISTS numero bigint;
UPDATE public.ordens_servico SET numero=nextval('public.ordens_servico_numero_seq') WHERE numero IS NULL;
SELECT setval('public.ordens_servico_numero_seq',GREATEST(COALESCE((SELECT max(numero) FROM public.ordens_servico),1),1),EXISTS(SELECT 1 FROM public.ordens_servico));
ALTER TABLE public.ordens_servico ALTER COLUMN numero SET DEFAULT nextval('public.ordens_servico_numero_seq'), ALTER COLUMN numero SET NOT NULL;
ALTER SEQUENCE public.ordens_servico_numero_seq OWNED BY public.ordens_servico.numero;
CREATE UNIQUE INDEX IF NOT EXISTS ordens_servico_numero_key ON public.ordens_servico(numero);
GRANT USAGE,SELECT ON SEQUENCE public.ordens_servico_numero_seq TO authenticated,service_role;

CREATE TABLE IF NOT EXISTS public.os_problemas (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 os_id uuid NOT NULL REFERENCES public.ordens_servico(id) ON DELETE CASCADE,
 categoria uuid REFERENCES public.categorias(id) ON DELETE SET NULL,
 tipo text NOT NULL DEFAULT 'corretiva' CHECK(tipo IN ('preventiva','corretiva','corretiva_preventiva')),
 descricao text NOT NULL CHECK(length(btrim(descricao))>0),
 status text NOT NULL DEFAULT 'pendente' CHECK(status IN ('pendente','em_andamento','aguardando_peca','resolvido','nao_executado')),
 atribuido_mecanico_id uuid REFERENCES public.mecanicos(id) ON DELETE SET NULL,
 criado_por uuid REFERENCES auth.users(id) ON DELETE SET NULL,
 criado_em timestamptz NOT NULL DEFAULT now(),
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 resolvido_em timestamptz,
 resolvido_por text,
 justificativa_encerramento text,
 retorno_de uuid REFERENCES public.revisoes(id) ON DELETE SET NULL,
 retorno_resp text CHECK(retorno_resp IN ('sim','nao','nsei')),
 ordem integer NOT NULL DEFAULT 1,
 peca_aguardada text,
 observacao_peca text,
 pecas_solicitadas jsonb NOT NULL DEFAULT '[]'::jsonb,
 observacao_solicitacao text,
 CONSTRAINT os_problemas_nao_executado_justificativa CHECK(status<>'nao_executado' OR length(btrim(coalesce(justificativa_encerramento,'')))>0)
);
CREATE TABLE IF NOT EXISTS public.os_problema_comentarios (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 problema_id uuid NOT NULL REFERENCES public.os_problemas(id) ON DELETE CASCADE,
 conteudo text NOT NULL CHECK(length(btrim(conteudo)) BETWEEN 1 AND 3000),
 criado_por uuid REFERENCES auth.users(id) ON DELETE SET NULL,
 autor_nome text NOT NULL DEFAULT 'Equipe de manutenção',
 criado_em timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.revisoes ADD COLUMN IF NOT EXISTS problema_id uuid;
ALTER TABLE public.anexos ADD COLUMN IF NOT EXISTS problema_id uuid;

DO $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='revisoes_problema_id_fkey') THEN
  ALTER TABLE public.revisoes ADD CONSTRAINT revisoes_problema_id_fkey FOREIGN KEY(problema_id) REFERENCES public.os_problemas(id) ON DELETE SET NULL;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='anexos_problema_id_fkey') THEN
  ALTER TABLE public.anexos ADD CONSTRAINT anexos_problema_id_fkey FOREIGN KEY(problema_id) REFERENCES public.os_problemas(id) ON DELETE CASCADE;
 END IF;
END $$;

CREATE INDEX IF NOT EXISTS os_problemas_os_id_idx ON public.os_problemas(os_id);
CREATE INDEX IF NOT EXISTS os_problemas_categoria_idx ON public.os_problemas(categoria);
CREATE INDEX IF NOT EXISTS os_problemas_atribuido_mecanico_id_idx ON public.os_problemas(atribuido_mecanico_id);
CREATE INDEX IF NOT EXISTS os_problemas_retorno_de_idx ON public.os_problemas(retorno_de);
CREATE INDEX IF NOT EXISTS os_problema_comentarios_problema_id_idx ON public.os_problema_comentarios(problema_id);
CREATE INDEX IF NOT EXISTS revisoes_problema_id_idx ON public.revisoes(problema_id);
CREATE INDEX IF NOT EXISTS anexos_problema_id_idx ON public.anexos(problema_id);

-- Backfill exclusivo dos dados que já existem no banco de PRODUÇÃO.
INSERT INTO public.os_problemas(os_id,categoria,tipo,descricao,status,criado_por,criado_em,resolvido_em,resolvido_por,retorno_de,retorno_resp,ordem)
SELECT o.id,o.categoria,o.tipo,o.descricao,
 CASE WHEN o.status='resolvida' THEN 'resolvido' WHEN o.status='em_andamento' THEN 'em_andamento' ELSE 'pendente' END,
 o.criado_por,coalesce(o.aberta_em,o.data::timestamptz,now()),
 CASE WHEN o.status='resolvida' THEN coalesce(o.resolvida_em_hora,o.resolvida_em::timestamptz,now()) ELSE NULL END,
 CASE WHEN o.status='resolvida' THEN o.resolvida_por ELSE NULL END,
 o.retorno_de,o.retorno_resp,1
FROM public.ordens_servico o
WHERE NOT EXISTS(SELECT 1 FROM public.os_problemas p WHERE p.os_id=o.id);

UPDATE public.revisoes r SET problema_id=p.id
FROM public.os_problemas p WHERE r.os_id=p.os_id AND r.problema_id IS NULL;

ALTER TABLE public.os_problemas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.os_problema_comentarios ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.os_problemas TO authenticated,service_role;
GRANT SELECT,INSERT,DELETE ON public.os_problema_comentarios TO authenticated,service_role;

DROP POLICY IF EXISTS omega_os_problemas_leitura_ativos ON public.os_problemas;
CREATE POLICY omega_os_problemas_leitura_ativos ON public.os_problemas FOR SELECT TO authenticated USING(omega_private.omega_usuario_ativo());
DROP POLICY IF EXISTS omega_os_problemas_criar_ativos ON public.os_problemas;
CREATE POLICY omega_os_problemas_criar_ativos ON public.os_problemas FOR INSERT TO authenticated WITH CHECK(omega_private.omega_usuario_ativo() AND criado_por=auth.uid());
DROP POLICY IF EXISTS omega_os_problemas_atualizar_ativos ON public.os_problemas;
CREATE POLICY omega_os_problemas_atualizar_ativos ON public.os_problemas FOR UPDATE TO authenticated
 USING(omega_private.omega_usuario_ativo() AND (omega_private.omega_pode_gerenciar_usuarios() OR (criado_por=auth.uid() AND criado_em>=now()-interval '24 hours')))
 WITH CHECK(omega_private.omega_usuario_ativo() AND (omega_private.omega_pode_gerenciar_usuarios() OR (criado_por=auth.uid() AND criado_em>=now()-interval '24 hours')));
DROP POLICY IF EXISTS omega_os_problemas_excluir_admin ON public.os_problemas;
DROP POLICY IF EXISTS omega_os_problemas_excluir_autor_ou_admin ON public.os_problemas;
CREATE POLICY omega_os_problemas_excluir_autor_ou_admin ON public.os_problemas FOR DELETE TO authenticated
 USING(omega_private.omega_usuario_ativo()
 AND (omega_private.omega_pode_gerenciar_usuarios() OR (criado_por=auth.uid() AND criado_em>=now()-interval '24 hours'))
 AND NOT EXISTS(SELECT 1 FROM public.revisoes r WHERE r.problema_id=os_problemas.id));

DROP POLICY IF EXISTS omega_os_problema_comentarios_leitura_ativos ON public.os_problema_comentarios;
CREATE POLICY omega_os_problema_comentarios_leitura_ativos ON public.os_problema_comentarios FOR SELECT TO authenticated USING(omega_private.omega_usuario_ativo());
DROP POLICY IF EXISTS omega_os_problema_comentarios_inserir_ativos ON public.os_problema_comentarios;
CREATE POLICY omega_os_problema_comentarios_inserir_ativos ON public.os_problema_comentarios FOR INSERT TO authenticated
 WITH CHECK(omega_private.omega_usuario_ativo() AND criado_por=auth.uid() AND EXISTS(SELECT 1 FROM public.os_problemas p WHERE p.id=os_problema_comentarios.problema_id));
DROP POLICY IF EXISTS omega_os_problema_comentarios_excluir_autor_ou_admin ON public.os_problema_comentarios;
CREATE POLICY omega_os_problema_comentarios_excluir_autor_ou_admin ON public.os_problema_comentarios FOR DELETE TO authenticated
 USING(omega_private.omega_usuario_ativo() AND (criado_por=auth.uid() OR omega_private.omega_pode_gerenciar_usuarios()));

CREATE OR REPLACE FUNCTION omega_private.omega_os_problemas_touch()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public','pg_temp'
AS $fn$ BEGIN NEW.atualizado_em:=now(); RETURN NEW; END; $fn$;

CREATE OR REPLACE FUNCTION omega_private.omega_os_problemas_recalcular()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','omega_private','pg_temp' SET row_security TO 'off'
AS $fn$
DECLARE v_os_id uuid; v_total integer; v_finalizados integer; v_em_progresso integer; v_status text; v_data timestamptz; v_responsavel text;
BEGIN
 IF TG_OP='DELETE' THEN v_os_id:=OLD.os_id; ELSE v_os_id:=NEW.os_id; END IF;
 SELECT count(*),count(*) FILTER(WHERE status IN('resolvido','nao_executado')),
 count(*) FILTER(WHERE status IN('em_andamento','aguardando_peca')),max(resolvido_em),
 (array_agg(resolvido_por ORDER BY resolvido_em DESC) FILTER(WHERE resolvido_por IS NOT NULL))[1]
 INTO v_total,v_finalizados,v_em_progresso,v_data,v_responsavel
 FROM public.os_problemas WHERE os_id=v_os_id;
 IF v_total=0 THEN v_status:='aberta';
 ELSIF v_finalizados=v_total THEN v_status:='resolvida';
 ELSIF v_finalizados>0 THEN v_status:='parcialmente_concluida';
 ELSIF v_em_progresso>0 THEN v_status:='em_andamento';
 ELSE v_status:='aberta'; END IF;
 UPDATE public.ordens_servico SET status=v_status,
 resolvida_em=CASE WHEN v_status='resolvida' THEN coalesce(v_data,now())::date ELSE NULL END,
 resolvida_em_hora=CASE WHEN v_status='resolvida' THEN coalesce(v_data,now()) ELSE NULL END,
 resolvida_por=CASE WHEN v_status='resolvida' THEN coalesce(v_responsavel,'Equipe de manutenção') ELSE NULL END
 WHERE id=v_os_id;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END; $fn$;

DROP TRIGGER IF EXISTS omega_os_problemas_touch ON public.os_problemas;
CREATE TRIGGER omega_os_problemas_touch BEFORE UPDATE ON public.os_problemas FOR EACH ROW EXECUTE FUNCTION omega_private.omega_os_problemas_touch();
DROP TRIGGER IF EXISTS omega_os_problemas_recalcular ON public.os_problemas;
CREATE TRIGGER omega_os_problemas_recalcular AFTER INSERT OR DELETE OR UPDATE OF status,resolvido_em,resolvido_por ON public.os_problemas FOR EACH ROW EXECUTE FUNCTION omega_private.omega_os_problemas_recalcular();
DROP TRIGGER IF EXISTS omega_auditoria_os_problemas ON public.os_problemas;
CREATE TRIGGER omega_auditoria_os_problemas AFTER INSERT OR UPDATE OR DELETE ON public.os_problemas FOR EACH ROW EXECUTE FUNCTION omega_private.omega_registrar_auditoria();

COMMIT;
