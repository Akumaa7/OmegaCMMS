# Plano de autenticação individual e auditoria — OmegaCMMS

**Branch de trabalho:** `auth-individual-dev`  
**Branch principal preservada:** `main`  
**Status:** frontend e painel administrativo preparados; Edge Function revisada no código, ainda não implantada; migração SQL ainda não executada.

## Decisões funcionais

- Cada funcionário terá usuário e senha individuais; não será exigido e-mail pessoal.
- Todos os funcionários terão as mesmas permissões operacionais.
- Marcos terá permissão adicional para criar usuários, desativar/reativar contas e redefinir senhas, sem acesso ao painel Supabase.
- O autor autenticado de cada alteração será separado do mecânico responsável pelo serviço.
- Registros e histórico existentes devem ser preservados.
- A fila offline ficará vinculada ao UUID que criou cada operação.

## Implementação preparada

1. Login individual via Supabase Auth com e-mail sintético `<usuario>@usuarios.omega.invalid`.
2. Vínculo da conta ao perfil em `omega_acessos`.
3. Cache e fila offline separados por UUID, com validação de autoria antes da sincronização.
4. Painel de usuários para Marcos.
5. Edge Function `gerenciar-usuarios`, que confere sessão e autorização administrativa no servidor.
6. Migração SQL proposta para RLS e triggers de auditoria.

## Segurança do perfil de mecânico

A identidade do funcionário é a conta autenticada e o `mecanico_id` associado em `omega_acessos`. Funcionários comuns não devem poder criar, editar, excluir ou trocar esse vínculo pelo navegador.

A aba Equipe foi convertida para leitura. A migração RLS foi ajustada para permitir SELECT a usuários ativos e escrita em `mecanicos` somente a administradores ativos. A Edge Function usa service role para criar o perfil e o vínculo.

## Pontos ainda pendentes

- Confirmar schema atual da tabela `mecanicos`, inclusive campos obrigatórios e defaults.
- Configurar `SUPABASE_SERVICE_ROLE_KEY` como secret no projeto correto e implantar a Edge Function.
- Testar criação, login, redefinição de senha, desativação e reativação.
- Testar dois usuários no mesmo aparelho, cache/fotos, fila offline e sincronização.
- Revisar auditoria das operações administrativas; a migração atual cobre as seis tabelas operacionais, mas ainda não registra de forma completa as ações de gerenciamento de contas.
- Revisar migração SQL e conferir todas as políticas atuais antes de executar.
- Só depois de testes e backup discutir publicação e merge com `main`.

## Migração SQL

Arquivo: `supabase/migrations/20261129_seguranca_auditoria.sql`.

Ela cria verificadores de usuário ativo/administrador, substitui políticas abertas, restringe leitura da auditoria e cria triggers para INSERT/UPDATE/DELETE em:
`anexos`, `categorias`, `mecanicos`, `ordens_servico`, `revisoes`, `veiculos`.

A migração foi ajustada para permitir reexecução das políticas e restringir escrita em `mecanicos` a administradores. Mesmo assim, **não foi executada**. Antes de executar, revisar a função de auditoria e como registrar ações executadas pela Edge Function com service role, que podem não ter `auth.uid()`.

**Regra:** não executar SQL, não apagar dados, não mesclar `main` e não publicar sem backup, testes e autorização explícita.
