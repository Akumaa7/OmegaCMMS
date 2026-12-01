-- Corrige a classificação de perfis existentes quando a migration base já foi registrada
-- em um ambiente de teste com conteúdo anterior. Idempotente e sem alterar vínculos.
DO $preflight$
BEGIN
  IF to_regclass('public.omega_acessos') IS NULL
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='omega_acessos'
         AND column_name='tipo_perfil'
     )
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='omega_acessos'
         AND column_name='pode_gerenciar_usuarios'
     )
  THEN
    RAISE EXCEPTION 'Schema de perfis ausente; interrompendo.';
  END IF;
END
$preflight$;

UPDATE public.omega_acessos
SET tipo_perfil = CASE
  WHEN usuario='motoristas' AND mecanico_id IS NULL THEN 'motorista'
  WHEN pode_gerenciar_usuarios IS TRUE THEN 'administrador'
  ELSE 'mecanico'
END
WHERE tipo_perfil IS DISTINCT FROM CASE
  WHEN usuario='motoristas' AND mecanico_id IS NULL THEN 'motorista'
  WHEN pode_gerenciar_usuarios IS TRUE THEN 'administrador'
  ELSE 'mecanico'
END;
