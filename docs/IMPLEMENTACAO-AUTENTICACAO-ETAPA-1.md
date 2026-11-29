# Implementação — autenticação individual (etapa 1)

Branch: `auth-individual-dev`

## O que foi alterado no frontend

- A tela inicial pede usuário e senha; o usuário é convertido para `<usuario>@usuarios.omega.invalid` no Supabase Auth.
- Após o login, o aplicativo consulta `omega_acessos`; contas ausentes ou inativas são rejeitadas.
- A identidade passa a ser o UUID real do Supabase Auth.
- O perfil de mecânico vem de `omega_acessos.mecanico_id`; o funcionário não escolhe livremente outro perfil no navegador.
- A aba Equipe agora é somente leitura. Cadastro de funcionários deve ser feito pelo painel de contas, e a gestão de perfis não pode ser usada para trocar a identidade autenticada.
- A sessão restaurada ao reabrir o app é validada novamente em `omega_acessos`.
- O cache local usa uma chave separada por UUID: `omega-v2-user-${uid}`.
- Cada operação colocada na fila recebe `actor_id`.
- A sincronização verifica se a sessão atual corresponde ao UUID que criou a operação.
- O botão de entrar sem autenticação, as credenciais compartilhadas e a senha administrativa local foram removidos.
- A fila antiga e o cache antigo `omega-v2` não são apagados nem importados automaticamente.
- A recuperação de fotos offline não apaga blobs pertencentes à fila de outro usuário.

## Painel administrativo

- A aba Usuários aparece somente para conta com `pode_gerenciar_usuarios`.
- Marcos pode listar contas, criar funcionário, redefinir senha e desativar/reativar contas.
- As ações chamam `sb.functions.invoke('gerenciar-usuarios', ...)`.
- A autorização real é conferida pela Edge Function no servidor, não apenas pela visibilidade da aba.

## Estado das integrações

- Edge Function: código preparado em `supabase/functions/gerenciar-usuarios/index.ts`, ainda não implantado.
- JWT: `supabase/config.toml` contém `verify_jwt = true`.
- Migração RLS/auditoria: preparada, ainda não executada.
- Nenhuma alteração de banco foi aplicada por esta etapa.
- Branch `main` não foi mesclada nem publicada.

## Testes obrigatórios antes de produção

1. Confirmar login de Marcos com a senha definida por ele; não enviar senha pelo chat.
2. Testar conta desativada e usuário sem linha em `omega_acessos`.
3. Testar sessão restaurada após fechar e abrir o aplicativo.
4. Testar dois usuários no mesmo aparelho, com cache e fotos independentes.
5. Criar OS e revisão offline, reconectar e conferir que a fila é enviada apenas pelo mesmo UUID.
6. Trocar de usuário com fila pendente e confirmar que a fila anterior fica preservada e bloqueada.
7. Revisar a fila antiga armazenada em `omega-v2` antes de qualquer decisão de migração.
8. Confirmar que usuário comum não consegue inserir/alterar/excluir perfis de mecânicos depois da migração RLS.

**Não executar ainda** `supabase/migrations/20261129_seguranca_auditoria.sql`. A proteção do banco só deve ser aplicada depois de revisar o schema, concluir a implantação da função e testar o fluxo.


## Atualização — correção da auditoria administrativa (29/11/2026)

- Funções privilegiadas da migração movidas para o schema não exposto `omega_private`.
- O gatilho não grava mais eventos sem ator quando a operação vem de `service_role`; evita registros de auditoria com identidade vazia.
- A Edge Function usa o usuário autenticado e validado no servidor para registrar criação de conta, ativação/desativação e redefinição de senha.
- Senhas e tokens não são gravados no histórico.
- Se a auditoria da criação ou da alteração de status falhar, a operação é revertida. Na redefinição de senha, a senha pode já ter sido alterada se a gravação posterior da auditoria falhar; a função informa essa situação explicitamente.
- Arquivos atualizados na branch `auth-individual-dev`: migração `20261129_seguranca_auditoria.sql` e função `gerenciar-usuarios/index.ts`.
- **Ainda não implantado:** a migração não foi executada no banco e a Edge Function não foi publicada. Nenhuma alteração foi feita em `main`.
