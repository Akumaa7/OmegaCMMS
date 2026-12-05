BEGIN;
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);

-- Associa fotos que já pertencem às OS de produção aos problemas iniciais
-- criados na migração anterior. Não importa arquivos nem registros do ambiente de teste.
UPDATE public.anexos a
SET problema_id=p.id
FROM public.os_problemas p
WHERE a.os_id=p.os_id
  AND a.problema_id IS NULL;

COMMIT;
