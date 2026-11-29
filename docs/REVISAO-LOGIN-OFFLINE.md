# Revisão do login e da sincronização offline

Branch: auth-individual-dev
Data: 2026-11-29
Status: diagnóstico; nenhuma alteração funcional aplicada neste documento.

## O que o código atual faz

- A tela de login usa um e-mail compartilhado fixo e uma senha.
- O código contém uma senha local de "acesso de mecânico", validada no navegador.
- Depois do login, a aplicação salva um identificador simples em localStorage.
- O perfil do mecânico é escolhido separadamente, em uma lista local, e não representa a identidade autenticada.
- Existe opção "Continuar sem conexão" que permite entrar sem uma sessão Supabase.
- A fila offline é persistida junto com o cache local e não registra o UUID do usuário que criou cada operação.
- Na inicialização, o aplicativo pode carregar o identificador antigo de localStorage e tentar sincronizar.
- A função sync processa a fila pendente usando a sessão atualmente aberta, sem confirmar quem criou cada item.
- A função seed cria registros fictícios e os coloca na fila de sincronização quando o cache local ainda não existe.

## Riscos antes da migração RLS

1. Se as novas políticas de usuário ativo forem aplicadas antes de atualizar o login, o login compartilhado atual não terá necessariamente uma linha correspondente em omega_acessos e poderá perder acesso.
2. Operações antigas da fila não possuem ator confiável. Não podem ser enviadas automaticamente sob a sessão de outro funcionário.
3. O cache local é compartilhado no mesmo navegador/aparelho. Com múltiplas contas, precisamos separar dados por usuário ou impedir a troca de usuário enquanto houver operações pendentes.
4. O modo "Continuar sem conexão" não pode continuar autorizando escrita/sincronização como se houvesse identidade autenticada.
5. Os registros de seed/demonstração não podem ser enviados automaticamente ao banco real.

## Sequência segura de implementação

1. Confirmar o e-mail sintético exato atualmente associado ao usuário Auth do Marcos e testar que ele consegue autenticar. Nunca solicitar ou armazenar a senha do usuário em código.
2. Criar a Edge Function administrativa para criar, desativar e redefinir contas. Validar o JWT do chamador e consultar omega_acessos no servidor; manter a service role somente nos secrets da função.
3. Atualizar o login para aceitar usuário + senha, converter o usuário para o e-mail sintético acordado, autenticar no Supabase e carregar a própria linha de omega_acessos. Rejeitar contas ausentes/inativas.
4. Separar identidade autenticada (auth.uid / usuario) do mecânico responsável pelo serviço.
5. Implementar isolamento do cache local e adicionar actor_id a cada nova operação enfileirada.
6. Tratar filas legadas sem actor_id como pendências antigas bloqueadas para revisão/decisão explícita; nunca atribuí-las automaticamente ao primeiro usuário que entrar.
7. Só então aplicar e testar a migração RLS/auditoria em ambiente de teste, incluindo fluxo offline, troca de usuário e contas desativadas.

## Não fazer ainda

- Não executar a migração `20261129_seguranca_auditoria.sql` no Supabase.
- Não apagar o cache local, filas pendentes ou registros de demonstração.
- Não publicar a branch em produção nem mesclar com main.

## Próxima informação necessária

Confirmar qual e-mail aparece no Supabase Auth para o UID do Marcos:
`f8d06b56-027b-412d-a814-29d6878653a0`.

Consulta somente de leitura:
```sql
SELECT id, email, email_confirmed_at
FROM auth.users
WHERE id = 'f8d06b56-027b-412d-a814-29d6878653a0';
```
Não compartilhar senhas ou tokens.
