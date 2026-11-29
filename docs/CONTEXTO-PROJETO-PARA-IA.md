# Memória de continuidade — OmegaCMMS

> **Instrução para qualquer assistente que retomar este projeto:** leia este arquivo antes de propor alterações. Em seguida, confira os arquivos atuais na branch indicada; este documento é um resumo de continuidade, não substitui a leitura do código nem garante que o estado do repositório continue igual.
>
> Última revisão: 2026-11-29 (revisão adicional do painel, Edge Function e RLS).

## 1. Objetivo do projeto

OmegaCMMS é um sistema web de controle de manutenção de veículos desenvolvido para a Omega. A empresa está iniciando uma área de manutenção e pode assumir manutenção da frota da Vale. O sistema deve permitir acompanhar veículos, ordens de serviço, revisões, categorias, anexos/fotos e os responsáveis pelos serviços.

O desenvolvedor é iniciante em programação e usa assistência de IA. Explique mudanças em português simples, com etapas pequenas, sem presumir conhecimento técnico. Não chamar o usuário de burro nem sobrecarregar com jargões.

## 2. Regras que não podem ser esquecidas

1. **Preservar dados existentes.** Não apagar, limpar, recriar ou resetar tabelas, registros, usuários, fotos ou histórico.
2. **Não alterar `main` diretamente.** Trabalhar primeiro na branch `auth-individual-dev`. Não mesclar nem publicar em produção sem autorização explícita e testes.
3. **Não executar migrações no Supabase por conta própria.** Preparar e revisar SQL; antes de executar, explicar o efeito, confirmar backup e pedir autorização.
4. **Nunca colocar a chave `service_role` em `index.html`, JavaScript do navegador, GitHub Pages ou qualquer arquivo público.** Ela só pode existir como secret no servidor.
5. **Não considerar autenticação pronta apenas porque o login funciona.** RLS, auditoria, permissões, gestão de contas e fila offline precisam ser testadas.
6. **Não atribuir operações offline de uma pessoa a outra.** Cada item da fila precisa permanecer vinculado ao UUID que o criou. Se a sessão não corresponder, bloquear a sincronização e preservar a fila.
7. **Diferenciar autor da alteração e mecânico responsável pelo serviço.** O primeiro vem da conta autenticada; o segundo é o perfil operacional escolhido/associado.
8. Não solicitar senhas ou chaves pelo chat. Testes de senha devem ser feitos pelo próprio usuário no Supabase/app.

## 3. Pessoas e permissões combinadas

- Todos os funcionários terão usuário e senha individuais, sem exigir e-mail pessoal.
- Todos terão as mesmas permissões operacionais.
- Marcos será administrador do aplicativo: poderá listar funcionários, criar contas, desativar/reativar contas e redefinir senhas, sem entrar no painel Supabase.
- Novos usuários não podem se promover a administrador.
- A conta de Marcos já foi criada no Supabase Auth e vinculada a `omega_acessos`. O login deve usar o nome de usuário `marcos` e a senha definida pelo próprio Marcos.
- O e-mail sintético usado no Supabase Auth segue o padrão `<usuario>@usuarios.omega.invalid`. O domínio `.invalid` é reservado e não deve ser usado para envio de e-mail.

## 4. Arquitetura atual conhecida

- Aplicação de página única em `index.html`.
- Supabase JS no navegador.
- Banco Supabase com tabelas operacionais e cache/fila offline local.
- GitHub Pages/protótipo é a hospedagem do frontend; não hospeda secrets nem substitui as proteções do banco.
- Supabase Auth valida as credenciais.
- `omega_acessos` associa UUID Auth a perfil de mecânico.
- Uma Supabase Edge Function chamada `gerenciar-usuarios` executa ações administrativas usando a chave privilegiada apenas no servidor.
- O banco deve validar conta ativa via RLS e registrar alterações por triggers.

## 5. Estado do GitHub (última conferência)

Repositório: https://github.com/Akumaa7/OmegaCMMS

Branch de trabalho: `auth-individual-dev`

Branch principal: `main` — deve permanecer preservada até revisão e aprovação.

Arquivos importantes na branch de trabalho:

- `index.html`: frontend, login individual, fila offline isolada por usuário e painel administrativo; aba Equipe somente leitura, sem troca/edição/exclusão de perfil pelo funcionário.
- `supabase/config.toml`: contém `[functions.gerenciar-usuarios] verify_jwt = true`.
- `supabase/functions/gerenciar-usuarios/index.ts`: Edge Function para listar/criar/desativar/reativar/redefinir senha.
- `supabase/migrations/20261129_seguranca_auditoria.sql`: migração proposta de RLS e auditoria; **não foi executada no banco**.
- `supabase/diagnostico-autenticacao.sql`: consultas para diagnóstico.
- `docs/PLANO-IMPLEMENTACAO-AUTENTICACAO.md`: plano geral.
- `docs/IMPLEMENTACAO-AUTENTICACAO-ETAPA-1.md`: alterações no login e modo offline.
- `docs/FUNCAO-GERENCIAR-USUARIOS.md`: documentação da Edge Function.
- `docs/CONTEXTO-PROJETO-PARA-IA.md`: este arquivo.

Links úteis:
- Branch: https://github.com/Akumaa7/OmegaCMMS/tree/auth-individual-dev
- Frontend: https://github.com/Akumaa7/OmegaCMMS/blob/auth-individual-dev/index.html
- Edge Function: https://github.com/Akumaa7/OmegaCMMS/blob/auth-individual-dev/supabase/functions/gerenciar-usuarios/index.ts
- Migração: https://github.com/Akumaa7/OmegaCMMS/blob/auth-individual-dev/supabase/migrations/20261129_seguranca_auditoria.sql

## 6. Banco de dados: fatos conferidos anteriormente

### `omega_acessos`

Colunas conhecidas:
- `user_id uuid NOT NULL` — chave primária e vínculo com `auth.users`.
- `mecanico_id uuid NOT NULL` — FK para `mecanicos.id`, `ON DELETE RESTRICT`; único.
- `usuario text NOT NULL` — único; minúsculo/sem espaços laterais, 3–30 caracteres, padrão `^[a-z0-9][a-z0-9._-]{2,29}$`.
- `pode_gerenciar_usuarios boolean NOT NULL DEFAULT false`.
- `ativo boolean NOT NULL DEFAULT true`.
- `criado_em timestamptz NOT NULL DEFAULT now()`.

Política RLS previamente observada: usuário autenticado pode consultar somente a própria linha. Não deve receber permissões de escrita pelo navegador.

### `omega_auditoria`

Colunas conhecidas:
- `id bigint GENERATED ALWAYS AS IDENTITY` (PK).
- `tabela text NOT NULL`, `registro_id text`, `operacao text NOT NULL`.
- `ator_id uuid`, `ator_usuario text`, `ator_nome text`.
- `dados_anteriores jsonb`, `dados_novos jsonb`.
- `criado_em timestamptz DEFAULT now()`.

Leitura deve ser exclusiva de administradores ativos. Escrita deve ocorrer por trigger/servidor, não pelo navegador.

### Conta Marcos

- Perfil em `mecanicos`: nome Marcos.
- A conta Auth está vinculada ao perfil Marcos; consulte os UUIDs diretamente no Supabase quando necessários, sem registrá-los no repositório.
- Usuário: `marcos`.
- `pode_gerenciar_usuarios = true`, `ativo = true`.
- E-mail sintético segue o padrão `marcos@usuarios.omega.invalid`; não é endereço de contato.
- Não guardar senha neste arquivo.

## 7. O que já foi implementado no frontend (branch de desenvolvimento)

- Login com usuário e senha; o frontend converte usuário para e-mail sintético interno.
- Após login, busca o vínculo em `omega_acessos` e rejeita conta ausente/inativa.
- Usa UUID Auth como identidade do usuário e `mecanico_id` como perfil associado.
- Removeu credenciais compartilhadas, senha local e opção de entrar sem autenticação.
- Removeu troca livre de perfil de mecânico.
- Cache local separado por UUID: `omega-v2-user-${uid}`.
- Novas operações offline recebem `actor_id`.
- Sincronização verifica se o UUID da sessão é o mesmo do autor da operação.
- Operações antigas sem autor não devem ser atribuídas a um usuário novo; preservar para análise/migração segura.
- Recuperação de fotos offline foi ajustada para não apagar blobs da fila de outro usuário.
- Painel administrativo aparece somente para `P.admin` e oferece listagem, criação, desativação/reativação e redefinição de senha.
- A interface chama `sb.functions.invoke('gerenciar-usuarios', ...)`.

Uma verificação de sintaxe JavaScript do script principal foi executada anteriormente com sucesso. Isso não substitui testes no navegador e no Supabase real.

## 8. Edge Function: comportamento e pontos de revisão

Arquivo: `supabase/functions/gerenciar-usuarios/index.ts`.

Ações previstas:
- `list`: lista contas e nomes dos perfis.
- `create`: cria usuário Auth com e-mail sintético, cria perfil em `mecanicos` e vínculo em `omega_acessos`.
- `set_active`: bloqueia/desbloqueia login Auth e altera `omega_acessos.ativo`.
- `reset_password`: redefine senha via API administrativa.

A função já:
- exige método POST (e trata OPTIONS);
- valida token com `auth.getUser(token)`;
- consulta a linha de quem chamou em `omega_acessos` usando cliente administrativo;
- exige conta ativa e `pode_gerenciar_usuarios = true`;
- não confia em metadata do navegador para conceder permissão;
- cria novos usuários com `pode_gerenciar_usuarios = false`;
- impede o administrador de desativar a própria conta;
- faz compensação de criação parcial tentando remover Auth/perfil quando uma etapa falha.

Configuração encontrada em `supabase/config.toml`:
```toml
[functions.gerenciar-usuarios]
verify_jwt = true
```

**Não está implantada no Supabase** na última conferência. A presença no GitHub não significa que está publicada.

Pontos que ainda precisam de revisão/teste:
- tratar explicitamente erros da consulta de duplicidade e colisões de nome de usuário;
- conferir no projeto real se o schema permite inserir `mecanicos(id,nome)` com os demais campos/defaults atuais;
- testar criação com e-mail `.invalid` no Auth do projeto;
- testar desativação e reativação e confirmar que o bloqueio de RLS impede também o uso de tokens antigos;
- verificar consistência se a atualização do Auth funcionar e a do banco falhar (a função tenta reverter);
- registrar auditoria das operações administrativas de conta; os triggers atuais propostos cobrem apenas seis tabelas operacionais e não `omega_acessos`;
- garantir que ações de serviço com service role não sejam registradas como se tivessem um `auth.uid()` de usuário final quando ele for nulo.

Secret necessário no ambiente da Edge Function: `SUPABASE_SERVICE_ROLE_KEY`. Nunca pedir ao usuário que envie esse valor no chat.

## 9. Migração RLS/auditoria: situação e alertas

Arquivo: `supabase/migrations/20261129_seguranca_auditoria.sql`.

Foi preparada, mas não executada. Ela:
- cria funções `omega_usuario_ativo()` e `omega_pode_gerenciar_usuarios()`;
- troca políticas abertas `logados` nas tabelas `anexos`, `categorias`, `mecanicos`, `ordens_servico`, `revisoes`, `veiculos`;
- restringe leitura de `omega_acessos` ao próprio usuário;
- restringe leitura de `omega_auditoria` a administradores;
- instala triggers de auditoria INSERT/UPDATE/DELETE nas seis tabelas operacionais.

Alertas identificados:
- a migração precisa ser revisada para reexecução segura: antes de cada `CREATE POLICY omega_usuarios_ativos`, remover política homônima caso exista;
- revogar EXECUTE de PUBLIC na função de trigger por higiene;
- confirmar permissões/owner e comportamento SECURITY DEFINER no projeto;
- operações feitas pela Edge Function com service role podem chegar ao trigger com `auth.uid() IS NULL`;
- a auditoria de `omega_acessos` e de ações administrativas ainda não está implementada;
- a política `FOR ALL` mantém permissões operacionais iguais nas demais tabelas; `mecanicos` foi separado: leitura para usuários ativos e escrita somente para administradores.

Não executar até revisar o fluxo inteiro e testar. Não apagar dados.

## 10. Próximos passos recomendados

1. Revisar e corrigir a Edge Function e a documentação correspondente.
2. Revisar `index.html` em busca de operações de fila sem `actor_id`, cache legado, login antigo e erros de troca de usuário.
3. Tornar a migração idempotente e revisar a auditoria administrativa.
4. Validar schema de `mecanicos` e tabelas relacionadas antes de testar criação de funcionários.
5. Configurar secret da Edge Function no Supabase sem expô-lo no chat.
6. Implantar a função somente no projeto Supabase correto, com JWT verification habilitada.
7. Testar com Marcos: listar, criar usuário de teste, login do funcionário, reset de senha, desativar, confirmar bloqueio, reativar.
8. Testar dois usuários no mesmo aparelho, cache/fotos isolados, fila offline e reconexão.
9. Testar RLS e auditoria em todas as tabelas.
10. Somente depois discutir migração SQL, publicação e merge de branch, com backup e autorização.

## 11. Como retomar em uma nova conversa

Mensagem sugerida para o usuário copiar:

> Vamos continuar o OmegaCMMS. Leia primeiro `docs/CONTEXTO-PROJETO-PARA-IA.md` na branch `auth-individual-dev`, depois confira os arquivos atuais antes de alterar qualquer coisa. Preserve `main` e todos os dados. Explique em português simples e siga o próximo passo pendente documentado.


## Atualização — correção da auditoria administrativa (29/11/2026)

- Funções privilegiadas da migração movidas para o schema não exposto `omega_private`.
- O gatilho não grava mais eventos sem ator quando a operação vem de `service_role`; evita registros de auditoria com identidade vazia.
- A Edge Function usa o usuário autenticado e validado no servidor para registrar criação de conta, ativação/desativação e redefinição de senha.
- Senhas e tokens não são gravados no histórico.
- Se a auditoria da criação ou da alteração de status falhar, a operação é revertida. Na redefinição de senha, a senha pode já ter sido alterada se a gravação posterior da auditoria falhar; a função informa essa situação explicitamente.
- Arquivos atualizados na branch `auth-individual-dev`: migração `20261129_seguranca_auditoria.sql` e função `gerenciar-usuarios/index.ts`.
- **Ainda não implantado:** a migração não foi executada no banco e a Edge Function não foi publicada. Nenhuma alteração foi feita em `main`.
