BEGIN;
ALTER TABLE public.ordens_servico ALTER COLUMN aberta_em SET DEFAULT now();
CREATE INDEX IF NOT EXISTS os_problemas_criado_por_idx ON public.os_problemas(criado_por);
CREATE INDEX IF NOT EXISTS os_problemas_os_ordem_idx ON public.os_problemas(os_id,ordem);
CREATE INDEX IF NOT EXISTS os_problemas_status_idx ON public.os_problemas(status);
CREATE INDEX IF NOT EXISTS os_problema_comentarios_problema_data_idx ON public.os_problema_comentarios(problema_id,criado_em);
COMMIT;