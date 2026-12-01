# OmegaCMMS — testes de segurança e aceite do perfil motorista

Este roteiro é obrigatório antes de publicar migration, Edge Functions, cron ou frontend em produção. Executar primeiro no projeto de teste com contas próprias de teste. Não usar dados ou credenciais reais em screenshots, logs ou commits.

A chamada automática do cron usa uma Secret API Key do Supabase (não publishable), guardada no Vault como `secret_key`, e também exige HMAC. Como a função usa `auth: ["user", "secret"]`, a chave API deve ser a Secret API Key chamada `default` do projeto. O nome `secret_key` é apenas o nome do item no Vault. Criar/confirmar a chave no Dashboard do projeto correspondente; nunca colocá-la no frontend, GitHub ou chat. Para TESTE e PRODUÇÃO, usar chaves e Vaults separados.

## Testes automatizados incluídos

Executar na raiz do repositório:

```bash
deno test supabase/functions/motoristas-admin/cron-hmac.test.ts
```

Coberturas: assinatura HMAC válida; remoção de espaços e ordenação de chaves compatível com JSONB (inclusive objetos aninhados); aceitação somente do payload exato `{\"action\":\"rotate\"}`; rejeição de corpo adulterado; rejeição de timestamp fora da janela de 300 segundos; rejeição de assinatura e timestamp malformados.

O GitHub Actions executa essa suíte em alterações nas Edge Functions. Os testes unitários não substituem uma chamada ponta a ponta ao endpoint com a Secret API Key real do projeto de teste.

## Matriz manual — conta compartilhada de motoristas

| Cenário | Resultado obrigatório |
|---|---|
| Login com usuário/senha corretos | Entra no portal somente leitura |
| Login com senha incorreta | Não autentica |
| Conta desativada | Login e endpoint de dados negados |
| Abrir lista de veículos | Exibe apenas dados retornados pela função autorizada |
| Pesquisar placa, modelo, marca ou setor | Filtra a lista sem perder o estado da tela |
| Abrir veículo | Exibe especificações, OS e revisões |
| Tentar abrir abas internas por navegação manipulada | Continua bloqueado |
| Tentar INSERT/UPDATE/DELETE direto nas tabelas | RLS nega; o portal não oferece controles de edição |
| Trocar senha no painel Marcos | Senha antiga deixa de autenticar |
| Reutilizar sessão antiga após rotação | Endpoint retorna 401 e o app encerra a sessão |
| Acessar motoristas-admin como motorista | 403 |
| Acessar motoristas-admin como usuário autenticado que não seja Marcos | 403 |
| Acessar motoristas-admin sem JWT/secret API key válida | 401 |
| Chamada cron sem HMAC ou com HMAC adulterado | 401 |
| Repetir cron após rotação bem-sucedida e antes da validade | Não gera outra senha |
| Conta motorista por gerenciar-usuarios.set_active | 409; não altera Auth nem cadastro |
| Conta motorista por gerenciar-usuarios.reset_password | 409; não altera Auth nem Vault |

## Matriz manual — administrador Marcos

- O painel de usuários apresenta estado, senha atual e validade da conta compartilhada.
- A ação de criação/primeira configuração retorna a senha e grava o segredo correspondente no Vault.
- O Vault contém a Secret API Key `default` exclusiva do projeto sob o nome `secret_key`; a função aceita a chamada do cron em modo `secret` e valida também o HMAC.
- A ação de rotação manual atualiza Auth, Vault e validade.
- Falha ao salvar o segredo no Vault deve tentar restaurar a senha anterior no Auth.
- Falha ao atualizar o perfil ou a validade deve executar rollback compensatório e emitir mensagem de recuperação se qualquer compensação falhar.
- A lista de contas comuns não inclui a conta motoristas.
- A conta motoristas não pode ser criada com o formulário comum.

## Verificações do banco após a migration

Executar como consulta somente leitura:

```sql
select usuario, tipo_perfil, ativo, (mecanico_id is null) as sem_mecanico
from public.omega_acessos
order by usuario;

select
  to_regclass('public.omega_motoristas_config') as tabela_config,
  to_regprocedure('public.omega_motoristas_get_secret(text)') as rpc_get_secret,
  to_regprocedure('public.omega_motoristas_set_secret(text,text)') as rpc_set_secret,
  to_regprocedure('public.omega_motoristas_session_valid(uuid,uuid)') as rpc_session_valid;

select policyname, cmd, qual, with_check
from pg_policies
where schemaname='public'
  and tablename in ('omega_acessos','veiculos','ordens_servico','revisoes')
order by tablename, policyname;
```

Resultado esperado:
- Marcos classificado como administrador;
- mecânicos com vínculo mecanico_id;
- conta motoristas, quando criada, classificada como motorista e sem vínculo de mecânico;
- RPCs presentes;
- motorista pode ler sua própria linha de omega_acessos, mas não consulta tabelas operacionais diretamente; os dados são entregues pela Edge Function após validar a sessão.

## Critérios para interromper

Interromper e não promover se ocorrer qualquer um destes casos:
- divergência entre senha no Auth e senha no Vault;
- endpoint de dados aceitar sessão antiga;
- motorista conseguir gravar ou alterar dados;
- chamada sem assinatura HMAC conseguir executar rotação;
- falha de rollback compensatório sem procedimento administrativo confirmado;
- cron duplicado, inativo ou com erro recorrente;
- qualquer regressão no fluxo normal de mecânicos, administradores, OS, revisões ou anexos.

Este roteiro não substitui backup recuperável e teste real de restauração.