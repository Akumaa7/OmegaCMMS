-- Separa o relato original da OS das descrições atuais de cada ocorrência.
-- Preserva descrições individuais em os_problemas e remove apenas o resumo agregado duplicado.
BEGIN;

ALTER TABLE public.ordens_servico
  ADD COLUMN IF NOT EXISTS relato_original text;

COMMENT ON COLUMN public.ordens_servico.relato_original IS
  'Relato original informado na abertura da OS. Não armazena resumo agregado das ocorrências.';

UPDATE public.ordens_servico
SET relato_original = CASE
  WHEN coalesce(descricao,'') !~ '^[[:space:]]*[0-9]+[.] '
    THEN nullif(btrim(descricao),'')
  ELSE NULL
END;

UPDATE public.ordens_servico
SET descricao = coalesce(relato_original,'');

COMMIT;
