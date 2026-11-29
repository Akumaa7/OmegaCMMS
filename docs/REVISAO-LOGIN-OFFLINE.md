# Revisão do login e da sincronização offline

Branch: `auth-individual-dev`  
Data da revisão: 2026-11-29

## Estado atual do frontend

O diagnóstico antigo deste arquivo descrevia o login compartilhado, a escolha livre de perfil e a fila offline sem autor. Essas informações são históricas e **não representam mais o estado atual da branch**.

Na branch atual:
- login é individual, com usuário e senha via Supabase Auth;
- a conta precisa ter vínculo ativo em `omega_acessos`;
- o perfil de mecânico é carregado do vínculo da conta, não escolhido pelo funcionário;
- a aba Equipe é somente leitura;
- cache local é separado por UUID;
- cada operação nova da fila recebe `actor_id`;
- sincronização bloqueia operações cujo `actor_id` não corresponde à sessão atual;
- filas antigas sem autor não são apagadas nem atribuídas automaticamente a outro usuário;
- fotos pendentes de outras contas no mesmo aparelho são preservadas.

## Verificações estáticas realizadas

- O script principal de `index.html` passou por verificação de sintaxe JavaScript após as alterações mais recentes.
- Foi conferido que os pontos conhecidos de inclusão na fila usam `actor_id`.
- Foi conferido que a interface não contém mais botões/formulários para trocar, criar, editar ou excluir perfis de mecânico por funcionários comuns.

Essas verificações não substituem testes reais no navegador e no Supabase.

## Riscos e testes ainda pendentes

1. Testar login de Marcos e de um funcionário de teste.
2. Testar sessão restaurada após fechar e abrir o aplicativo.
3. Testar dois usuários no mesmo aparelho, com cache e fotos independentes.
4. Criar OS e revisão offline, reconectar e conferir que a fila é enviada apenas pelo UUID que a criou.
5. Trocar de usuário com fila pendente e confirmar que a fila anterior fica preservada e bloqueada.
6. Revisar a fila antiga armazenada em `omega-v2` antes de qualquer decisão de migração.
7. Depois da migração RLS, confirmar que usuário comum não consegue alterar `mecanicos`, `omega_acessos` ou `omega_auditoria`.
8. Confirmar que conta desativada perde acesso inclusive após restauração de sessão.

## Não fazer ainda

- Não executar a migração `20261129_seguranca_auditoria.sql` antes de revisar o schema e fazer backup.
- Não apagar cache local, filas pendentes ou registros de demonstração.
- Não publicar a branch em produção nem mesclar com `main` sem testes e autorização explícita.
