BEGIN;
DROP POLICY IF EXISTS omega_os_problema_comentarios_excluir_autor_ou_admin ON public.os_problema_comentarios;
CREATE POLICY omega_os_problema_comentarios_excluir_autor_ou_admin
ON public.os_problema_comentarios
FOR DELETE TO authenticated
USING (
  omega_private.omega_usuario_ativo()
  AND ((criado_por = (SELECT auth.uid() AS uid))
       OR omega_private.omega_pode_gerenciar_usuarios())
);

DROP POLICY IF EXISTS omega_os_problema_comentarios_inserir_ativos ON public.os_problema_comentarios;
CREATE POLICY omega_os_problema_comentarios_inserir_ativos
ON public.os_problema_comentarios
FOR INSERT TO authenticated
WITH CHECK (
  omega_private.omega_usuario_ativo()
  AND (criado_por = (SELECT auth.uid() AS uid))
  AND EXISTS (
    SELECT 1 FROM public.os_problemas p
    WHERE p.id = os_problema_comentarios.problema_id
  )
);

DROP POLICY IF EXISTS omega_os_problemas_criar_ativos ON public.os_problemas;
CREATE POLICY omega_os_problemas_criar_ativos
ON public.os_problemas
FOR INSERT TO authenticated
WITH CHECK (
  omega_private.omega_usuario_ativo()
  AND (criado_por = (SELECT auth.uid() AS uid))
);
COMMIT;
