# Implementação — autenticação individual (etapa 1)

Branch: `auth-individual-dev`

## O que foi alterado

- A tela inicial agora pede usuário e senha.
- O usuário é convertido para o endereço interno `<usuario>@usuarios.omega.invalid` no Supabase Auth.
- Após o login, o aplicativo consulta `omega_acessos`; contas ausentes ou inativas são rejeitadas.
- O identificador da sessão no aplicativo passa a ser o UUID real do Supabase Auth.
- O vínculo com o mecânico é carregado de `omega_acessos.mecanico_id`; foi removida a opção de trocar livremente o perfil do mecânico.
- A sessão restaurada ao reabrir o app é validada novamente em `omega_acessos`.
- O cache local passa a usar uma chave separada por UUID de usuário.
- Cada nova operação enfileirada recebe `actor_id`; antes de sincronizar, o app verifica se a sessão atual corresponde ao usuário que criou a operação.
- O botão de entrar sem autenticação e as credenciais/senha compartilhadas foram removidos.
- A fila antiga e o cache antigo `omega-v2` não são apagados nem importados para a conta nova.
- A recuperação de fotos offline não apaga arquivos pertencentes à fila de outro usuário no mesmo aparelho.

## O que NÃO foi feito

- A Edge Function de administração ainda não foi implantada.
- A tela para Marcos criar, listar, desativar e redefinir contas ainda não foi adicionada.
- A migração RLS/auditoria ainda não foi executada.
- Nenhuma alteração foi aplicada diretamente no Supabase.
- A branch ainda não foi mesclada com `main` nem publicada como versão de produção.

## Riscos e testes pendentes

1. Confirmar login real do Marcos com a senha que ele definiu; não registrar nem enviar a senha pelo chat.
2. Testar conta desativada e usuário sem linha em `omega_acessos`.
3. Testar sessão restaurada após fechar e abrir o aplicativo.
4. Testar dois usuários no mesmo aparelho, verificando cache e fotos independentes.
5. Criar OS e revisão offline, reconectar e conferir se a fila é enviada apenas pelo mesmo UUID.
6. Trocar de usuário com fila pendente e confirmar que a fila anterior fica preservada e bloqueada, sem ser atribuída ao novo usuário.
7. Revisar a fila antiga armazenada em `omega-v2` antes de qualquer decisão de migração.

**Não executar ainda** `supabase/migrations/20261129_seguranca_auditoria.sql`. A proteção do banco só deve ser aplicada depois da revisão completa do fluxo e dos testes.
