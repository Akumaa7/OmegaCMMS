DROP POLICY IF EXISTS omega_revisoes_criar_ativos ON public.revisoes;
CREATE POLICY omega_revisoes_criar_ativos
ON public.revisoes
FOR INSERT
TO authenticated
WITH CHECK (
  omega_private.omega_usuario_ativo()
  AND os_id IS NOT NULL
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
