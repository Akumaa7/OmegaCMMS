# OmegaCMMS — preparação para implantação em produção

**Status:** preparação/auditoria. Nenhuma alteração foi aplicada ao Supabase de produção ou ao repositório de produção.

## Ambientes auditados em 2026-11-30

| Ambiente | Projeto Supabase | Repositório |
|---|---|---|
| Teste | `ktqkmweyunyzqgxudrbg` | `Akumaa7/OmegaCMMS-Teste` |
| Produção | `uajvhqtxeuetsogwwthj` | `Akumaa7/OmegaCMMS` |

## Resultado da comparação do banco

### Produção já possui
- Tabelas operacionais e RLS habilitado.
- Coluna `ordens_servico.criado_por`.
- Schema privado `omega_private`, verificadores de usuário ativo/administrador e trilha de auditoria.
- Políticas de leitura/escrita para usuários ativos, autoria de OS e triggers de auditoria.
- Bucket `os-fotos` já privado.

### Produção ainda precisa, antes de receber o frontend atual
- `ordens_servico.aberta_em timestamptz`.
- `ordens_servico.resolvida_em_hora timestamptz`.
- `ordens_servico.retornos jsonb NOT NULL DEFAULT '[]'`.
- `revisoes.registrada_em timestamptz`.
- `omega_acessos.tipo_perfil` com validação dos perfis `mecanico`, `administrador`, `motorista`.
- Permitir `omega_acessos.mecanico_id` nulo para a conta compartilhada de motoristas.
- Tabela `omega_motoristas_config`, com RLS e privilégios restritos.
- Atualização de `omega_private.omega_usuario_ativo()` para não permitir que o perfil motorista acesse as tabelas operacionais diretamente.
- Funções de backend para secrets do Vault e validação de sessão de motorista.

A comparação confirmou que as colunas de timestamps e retornos não existem em produção. Não preencher timestamps antigos com horários inventados: registros legados devem continuar usando as datas originais como fallback.

## Edge Functions

Estado observado:
- Teste: `gerenciar-usuarios` (versão 4, JWT obrigatório), `motoristas-admin` (versão 10, JWT desativado e autenticação `user`/`publishable` com HMAC para cron via `@supabase/server`), `motoristas-dados` (versão 3, JWT obrigatório).
- Produção: somente `gerenciar-usuarios` (versão 1).

Antes de ativar o frontend novo, publicar e validar as funções compatíveis com ele. A função `gerenciar-usuarios` atualizada consulta `tipo_perfil`; portanto, não pode ser publicada antes da migração dessa coluna.

A função `motoristas-admin` mantém `verify_jwt=false` porque valida os modos dentro de `createSupabaseContext`: `user` para Marcos e `publishable` para a chamada de cron. A chamada de cron também exige HMAC-SHA256 sobre timestamp e corpo, com validade de 300 segundos. O segredo de assinatura nunca é enviado no cabeçalho. A função `motoristas-dados` deve continuar com JWT obrigatório e validação do perfil, sessão e expiração.

## Rotação semanal de senha dos motoristas

No teste, o job `omega-motoristas-password-rotation` está ativo e agenda uma verificação horária. O comando observado aponta explicitamente para o projeto de teste. **Não copiar esse job para produção.**

A produção ainda não tem `pg_cron`, `pg_net` nem o job de rotação. A preparação de produção deverá:
1. Habilitar as extensões necessárias na configuração suportada pelo projeto.
2. Implantar e testar `motoristas-admin`.
3. Criar secrets independentes de produção no Vault (nunca reutilizar senha ou segredo do teste).
4. Guardar URL do projeto, publishable key e segredo HMAC no Vault, em vez de codificá-los na migration.
5. Criar o job com URL e credenciais do projeto de produção, usando `cron.schedule` e `net.http_post`.
6. Conferir o histórico de execuções e confirmar que a chamada chega à função de produção.

A migration de teste contém URL, chave publicável e descrição específicas do ambiente de teste. Ela não deve ser executada em produção nem copiada sem adaptação.

## Divergência do histórico de migrations

Os registros de migrations aplicadas no Supabase de teste não correspondem integralmente aos arquivos versionados em `supabase/migrations`. A produção também contém objetos (por exemplo, autoria de OS e políticas/triggers) cujo estado real não pode ser inferido somente pela lista de migrations.

Por isso:
- Não executar migrations antigas em lote.
- Não aplicar o schema-base de teste sobre produção.
- Preparar uma migration incremental e idempotente, baseada no estado real acima.
- Reconciliar o histórico de migrations de forma controlada, sem marcar como aplicada uma migration que não tenha sido efetivamente verificada.
- Revisar as políticas, funções, triggers e grants já existentes antes de qualquer substituição.

## Ordem segura de implantação

1. Fazer backup/snapshot do banco de produção e confirmar como restaurá-lo. Garantir também que os objetos do Storage possam ser recuperados.
2. Registrar contagens e integridade dos dados atuais (veículos, OS, revisões, anexos, acessos e auditoria).
3. Aplicar uma migration incremental, apenas aditiva, com as colunas/tabela de motoristas e funções necessárias. Não recriar tabelas nem apagar dados.
4. Verificar colunas, constraints, RLS, policies, triggers, grants e acesso de cada perfil. Conferir que motorista não consegue ler diretamente as tabelas operacionais via Data API.
5. Implantar as três Edge Functions compatíveis e validar respostas/negações com contas de cada perfil.
6. Configurar Vault, extensões e job de rotação de produção; validar uma execução controlada e conferir que não aponta para o projeto de teste.
7. Publicar o frontend atualizado por último.
8. Executar smoke tests: login administrador/mecânico/motorista; busca e leitura de veículos; abertura de OS; revisão e resolução; reabertura da mesma OS; retorno/reincidência; timeline; anexos de abertura e resposta; edição/exclusão conforme autoria; rotação e invalidação de sessões.
9. Monitorar logs e Advisors após publicação. Manter plano de reversão do frontend e das Edge Functions.

## Critérios de bloqueio

Não liberar a publicação enquanto qualquer um destes pontos estiver pendente:
- Backup restaurável confirmado.
- Migration incremental revisada e testada em ambiente isolado.
- Políticas e grants comprovando que motoristas não acessam diretamente as tabelas operacionais.
- Edge Functions compatíveis implantadas e testadas.
- Job de senha apontando exclusivamente para produção, com secrets exclusivos.
- Fluxo completo e dados legados verificados.

## Observações de segurança

- O Advisor do teste reportou `pg_net` no schema `public`; revisar a instalação em schema apropriado antes de habilitar a rotina em produção.
- O Advisor dos dois projetos reportou proteção contra senhas vazadas desativada. Recomenda-se habilitá-la nas configurações de Auth antes de criar/renovar credenciais de produção.
- O Advisor do teste sinaliza RLS habilitado sem policy em `omega_motoristas_config`. Isso é intencional apenas se os privilégios de `anon` e `authenticated` estiverem revogados e o acesso ocorrer exclusivamente por backend confiável. Confirmar esses grants na implantação.

## Referências oficiais

- [Supabase — Scheduling Edge Functions](https://supabase.com/docs/guides/functions/schedule-functions)
- [Supabase — Cron](https://supabase.com/docs/guides/cron)
- [Supabase — Vault](https://supabase.com/docs/guides/database/vault)
- [Supabase — Security Advisor](https://supabase.com/docs/guides/database/database-linter)

**Conclusão:** o frontend novo não deve ser publicado isoladamente. A promoção segura é banco incremental → políticas e funções → Vault/cron → frontend → testes de aceitação. Nenhuma etapa deste documento autoriza copiar o banco de teste ou executar o job de teste em produção.


## Correção identificada durante a preparação

A leitura do fluxo de motorista revelou que a tela de detalhes consumia o chassi e os timestamps de OS/revisões, mas a Edge Function `motoristas-dados` não os retornava. Isso causaria chassi como “Não informado” e perda de horário na visualização do motorista.

Correção aplicada somente no teste:
- Incluído `veiculos.chassi` na resposta.
- Incluídos `ordens_servico.aberta_em` e `ordens_servico.resolvida_em_hora`.
- Incluído `revisoes.registrada_em`.
- Edge Function `motoristas-dados` implantada no projeto de teste como versão 3, mantendo `verify_jwt=true`.
- Fonte versionada em `supabase/functions/motoristas-dados/index.ts`.

A implantação da função foi confirmada pelo Supabase e o conteúdo publicado contém os quatro campos esperados. Ainda não foi executado teste autenticado com uma conta real de motorista nem teste visual em aparelho; esses permanecem como critérios de aceitação antes da produção.


## Artefato SQL preparado

Foi criado `docs/sql/PRODUCAO_RUNTIME_ALIGNMENT.sql` como rascunho de migration incremental. Ele:
- adiciona apenas os campos ausentes de timestamps/retornos;
- habilita o perfil motorista sem vínculo de mecânico;
- cria a configuração de motorista com acesso exclusivo de `service_role`;
- atualiza o verificador de usuário ativo para bloquear acesso direto do perfil motorista;
- cria RPCs do Vault e validação de sessão com permissões restritas a `service_role`;
- não cria extensões nem agenda cron e não contém URL/chave de projeto.

O script foi executado no Supabase de teste dentro de uma transação encerrada com `ROLLBACK`. A execução passou sem erro; nenhuma alteração foi persistida por esse ensaio. Isso valida a sintaxe/compatibilidade básica com o estado atual do teste, mas não substitui a revisão final nem o teste em uma cópia isolada da produção.

Para o agendamento de produção, `project_url`, `publishable_key` e `omega_motoristas_cron_secret` devem existir no Vault por procedimento administrativo seguro. Os RPCs do rascunho aceitam somente os dois nomes de segredo de senha/cron; não ampliar essa lista nem expor valores no repositório.


## Endurecimento adicional realizado

Durante a segunda revisão, foi identificado que a função `omega_private.omega_pode_gerenciar_usuarios()` só verificava se a conta estava ativa e tinha o indicador administrativo. A versão de produção atual não exclui explicitamente o perfil motorista. O rascunho SQL agora adiciona essa condição, como defesa em profundidade.

Também foi endurecida a Edge Function `gerenciar-usuarios`:
- consulta `tipo_perfil` do solicitante no banco;
- recusa explicitamente `tipo_perfil = 'motorista'`, mesmo que o indicador administrativo esteja incorretamente ativo;
- implantada no projeto de teste como versão 4, mantendo JWT obrigatório.

Commits:
- [Proteção explícita na Edge Function administrativa](https://github.com/Akumaa7/OmegaCMMS-Teste/commit/e19b5a5cf4cc44c8f754fa6ee97fd46b734c596e)
- [Bloqueio adicional na função SQL administrativa](https://github.com/Akumaa7/OmegaCMMS-Teste/commit/e98596cd378f5eba0cbc63bebb0b7f5bbbbc7fe8)

O SQL atualizado foi novamente ensaiado no Supabase de teste em transação com `ROLLBACK`, sem erro e sem persistir alterações. A produção continua intacta.

## Restrições para fechar a implantação

A produção tem constraint `UNIQUE(mecanico_id)` e FK `ON DELETE RESTRICT`; tornar `mecanico_id` nullable permite a conta motorista sem duplicar vínculos existentes. PostgreSQL permite múltiplos valores NULL em uma constraint UNIQUE padrão, portanto isso não exige remover a unicidade.

Ainda não foi possível validar com credenciais reais de motorista. Antes da publicação, é obrigatório testar que:
- a Edge Function administrativa recusa a conta motorista mesmo se `pode_gerenciar_usuarios=true`;
- a política SQL `omega_pode_gerenciar_usuarios()` também retorna falso para motorista;
- o endpoint `motoristas-dados` retorna apenas dados esperados e recusa usuários comuns;
- a renovação de senha invalida sessões anteriores sem bloquear a conta administrativa.

A execução do ensaio SQL no banco de teste não equivale a uma restauração/ensaio em cópia da produção. Não há snapshot restaurado nem backup de produção validado neste trabalho.


## Ensaio de permissões SQL (transacional)

Foi executado um ensaio adicional no Supabase de teste usando a conta motorista existente:
1. Dentro de uma transação, o indicador `pode_gerenciar_usuarios` da conta motorista foi temporariamente elevado para `true`.
2. O contexto JWT foi simulado como essa conta.
3. As versões propostas de `omega_usuario_ativo()` e `omega_pode_gerenciar_usuarios()` foram chamadas.
4. O teste exigiu que ambas retornassem `false` e confirmou que os RPCs do Vault não são executáveis por `anon`/ `authenticated`, mas são executáveis por `service_role`.
5. A transação terminou em `ROLLBACK`; o indicador real da conta motorista permaneceu `false`.

Resultado: ensaio aprovado, sem alterações persistidas no cadastro.

## Fotografia de dados comparativa (somente contagens)

No momento da auditoria:
| Tabela | Teste | Produção |
|---|---:|---:|
| Veículos | 4 | 4 |
| Ordens de serviço | 9 | 4 |
| Revisões | 12 | 4 |
| Mecânicos | 1 | 2 |
| Acessos | 2 | 2 |
| Auditoria | 45 | 44 |

Os conjuntos de dados não são iguais. A implantação deve alterar somente a estrutura necessária e preservar integralmente os registros existentes na produção; não copiar o banco de teste por cima dela.

## Estado dos deploys no teste

- `motoristas-dados`: versão 3, JWT obrigatório.
- `gerenciar-usuarios`: versão 4, JWT obrigatório, bloqueio explícito de perfil motorista.
- `motoristas-admin`: versão 10, aceita sessão `user` para ações administrativas e API `publishable` + HMAC temporário para cron via `@supabase/server`; manter `verify_jwt=false` e as verificações internas adicionais.

Os deploys foram confirmados como ativos pela API do Supabase. Não foi realizado login real automatizado nem teste visual de interface; isso ainda precisa ser feito com credenciais controladas.


## Diferença completa de colunas (tabelas operacionais)

A comparação integral das colunas de `veiculos`, `ordens_servico`, `revisoes`, `mecanicos`, `omega_acessos` e `omega_auditoria` não encontrou divergências operacionais além das já listadas:
- `ordens_servico.aberta_em`, `resolvida_em_hora` e `retornos`;
- `revisoes.registrada_em`;
- `omega_acessos.tipo_perfil` e nulabilidade de `mecanico_id`.

As colunas de veículos, revisões, OS e auditoria restantes correspondem. Isso reduz o risco de incompatibilidade de esquema, mas não substitui a comparação de policies, triggers, grants e funções, que continuam sendo validados separadamente.

## Ordem correta para provisionar a rotação

Na produção, o primeiro acionamento autenticado de `motoristas-admin` com ação `setup` cria/renova a conta compartilhada e gera o segredo de cron no Vault. Portanto, a sequência de provisionamento deve ser:
1. Aplicar a migration incremental.
2. Implantar as Edge Functions.
3. Um administrador autorizado executa `setup` uma única vez e guarda a senha exibida em canal seguro.
4. Criar no Vault os secrets `project_url` e `publishable_key` com valores exclusivos do projeto de produção; manter `omega_motoristas_cron_secret` como segredo HMAC privado.
5. Criar o job `pg_cron` para chamar `motoristas-admin`, lendo a URL, a publishable key e o segredo HMAC do Vault em tempo de execução; somente a assinatura calculada é enviada.
6. Fazer uma execução controlada, inspecionar `cron.job_run_details` e a resposta HTTP em `net._http_response`, e confirmar que a chamada chegou ao projeto de produção.
7. Só depois liberar o login do motorista e promover o frontend.

O job deve ser criado via `cron.schedule()` e removido via `cron.unschedule()`; nunca inserir/alterar diretamente `cron.job`. A documentação oficial descreve esse padrão e recomenda Vault para tokens. <https://supabase.com/docs/guides/functions/schedule-functions>


## Dry-run transacional executado no próprio Supabase de produção

O rascunho SQL completo foi executado contra o schema real de produção, mas dentro de uma transação encerrada com `ROLLBACK`. Isso permitiu testar a compatibilidade das alterações sem persistir nenhuma mudança.

O ensaio incluiu:
- adição simulada dos campos de timestamp e `retornos`;
- alteração simulada da nulabilidade de `mecanico_id` e adição de `tipo_perfil`;
- criação simulada da tabela de configuração;
- criação/substituição das funções SQL;
- simulação temporária da conta existente `wagner` como motorista, com `pode_gerenciar_usuarios=true` e `mecanico_id=NULL`;
- verificação de que `omega_usuario_ativo()` e `omega_pode_gerenciar_usuarios()` retornam `false`;
- verificação de que os RPCs de Vault não são executáveis por `anon`/ `authenticated` e são executáveis por `service_role`.

Resultado: transação concluída sem erro e revertida. A consulta posterior confirmou que a produção continua sem as colunas `tipo_perfil` e `retornos`; os dados existentes não foram alterados.

Esse é um dry-run real no schema de produção, não um backup restaurado nem um teste de interface. Ainda são obrigatórios backup restaurável, provisionamento real das Edge Functions e credenciais, testes autenticados e validação final.


## Histórico: correção de consistência da rotação semanal (versão 7, substituída)

A revisão do código de `motoristas-admin` identificou dois riscos:
- a senha do Auth podia ser alterada antes de a senha nova ser gravada no Vault/validade, deixando o administrador sem acesso confiável à senha em caso de falha intermediária;
- a rotação de rotina atualizava o perfil como ativo, podendo reativar uma conta desativada.

Correções aplicadas no teste:
- Para contas existentes, a função exige recuperar a senha anterior do Vault antes de iniciar a rotação.
- Se a gravação do Vault, atualização do perfil ou validade falhar, tenta restaurar senha anterior, secret e perfil.
- Se a conta motorista estiver desativada, a rotação interrompe-se e não a reativa.
- Para uma conta nova, se a gravação do Vault falhar, a função remove a conta criada em vez de deixar uma credencial sem referência.
- Na ação `setup`, o segredo do cron é preparado antes da alteração/criação da conta; falha ao preparar o segredo não altera a senha.
- A função continua com `verify_jwt=false` apenas para permitir a chamada agendada, mantendo autenticação própria: Bearer validado para administrador e segredo separado para cron.

Deploy confirmado no Supabase de teste: `motoristas-admin` versão 7, ativa. Fonte versionada em `supabase/functions/motoristas-admin/index.ts`.

Commit: https://github.com/Akumaa7/OmegaCMMS-Teste/commit/67c0c7d25c2c3383c11596b8eaa27104e5bfc0aa

Limite do teste: o deploy confirmou compilação/ativação, mas não foi feita uma falha artificial no Vault/Auth nem uma rotação real com credenciais de motorista. Antes de produção, esses cenários precisam ser exercitados com uma conta de teste controlada.


## Artefato de agendamento de produção

Foi criado `docs/sql/PRODUCAO_MOTORISTAS_CRON.sql`. O script:
- exige que `pg_cron`, `pg_net` e Vault já estejam disponíveis;
- exige os três secrets de produção (`project_url`, `publishable_key`, `omega_motoristas_cron_secret`) sem revelar seus valores;
- substitui somente um job anterior com o mesmo nome, usando `cron.unschedule()`;
- agenda uma verificação horária; a Edge Function só renova a senha quando o prazo de sete dias vence;
- envia publishable key, timestamp e assinatura HMAC temporária; o segredo HMAC permanece no Vault;
- não contém URL, chave, senha nem referência fixa ao projeto de teste.

Esse arquivo é um modelo revisado, não foi executado em produção. A extensão `pg_net` tem aviso de segurança no projeto de teste por estar registrada no schema `public`; revisar o schema suportado antes de habilitá-la em produção. O script valida a assinatura da função `net.http_post` antes de agendar.


## Dry-run do script de cron

O script `PRODUCAO_MOTORISTAS_CRON.sql` também foi ensaiado no Supabase de teste dentro de uma transação:
- foram criados temporariamente secrets fictícios `project_url` e `publishable_key` no Vault;
- o preflight de extensões, assinatura de `net.http_post`, Vault e secrets passou;
- o job foi substituído e agendado com sucesso;
- a transação foi revertida; a conferência posterior mostrou que os secrets fictícios não existem e que o job original de teste foi restaurado sem alteração.

Nenhum agendamento foi deixado apontando para o endereço fictício. O job original de teste permanece ativo e continua apontando exclusivamente para o projeto de teste; não copiar esse job para produção.

## Ajuste de chave para o endpoint agendado

A documentação do Supabase alerta que cabeçalhos do pg_net ficam temporariamente visíveis para papéis com conexão direta ao banco. Para evitar colocar um segredo permanente na fila, o job usa a publishable key (pública) apenas como identificador e assina timestamp + corpo com HMAC-SHA256. A função valida a assinatura em até 300 segundos; a chave HMAC permanece no Vault. A rotação é idempotente, então uma repetição após a primeira execução não troca a senha novamente. <https://supabase.com/docs/guides/functions/schedule-functions>

Para a produção, habilitar `pg_net` com schema de extensão `extensions` (ex.: `CREATE EXTENSION pg_net WITH SCHEMA extensions;`) para evitar a instalação da extensão no schema `public`. A função de chamada continua sendo `net.http_post`. O projeto de teste tem a extensão antiga instalada em `public` e não deve ser alterado apenas para limpar o Advisor.

O dry-run do cron foi repetido após a mudança para HMAC: preflight e agendamento passaram, e a transação foi revertida. A consulta pós-rollback confirmou que os secrets fictícios não permaneceram e que somente o job original do projeto de teste continua cadastrado.

## Autenticação service-to-service da rotação (versão 10)

A Edge Function `motoristas-admin` foi atualizada para usar `createSupabaseContext` de `@supabase/server@1` com os modos `auth: ["user","publishable"]` e HMAC temporário para o cron:
- chamadas do painel continuam usando JWT de usuário e verificam Marcos/permissão no banco;
- chamadas do cron apresentam publishable key no cabeçalho `apikey` e HMAC-SHA256 temporário nos cabeçalhos de assinatura;
- a função valida timestamp e HMAC usando segredo guardado no Vault, sem transmitir o segredo permanente;
- a função continua com `verify_jwt=false`, e `createSupabaseContext` valida o modo `publishable` antes da verificação HMAC.

Deploy confirmado no teste: versão 10, ativa. Commit: https://github.com/Akumaa7/OmegaCMMS-Teste/commit/c5c00f9830ba16b337b1984033855d63b170b72b

A documentação do Supabase alerta que `pg_net` mantém temporariamente os cabeçalhos em `net.http_request_queue`. O novo desenho evita colocar o segredo HMAC permanente nessa fila; somente a assinatura com validade curta é armazenada. Papéis com login direto ainda podem ler a fila, por isso o acesso direto ao banco deve continuar restrito. <https://supabase.com/docs/guides/functions/schedule-functions>

## Proteção HMAC e ensaio da assinatura (versão 10)

A chamada de cron não envia mais `omega_motoristas_cron_secret` nem uma secret key privilegiada nos cabeçalhos. O job envia:
- publishable key no `apikey`, que é pública e não concede privilégios além das políticas;
- timestamp Unix;
- assinatura HMAC-SHA256 de `timestamp + "." + corpo JSON`.

A Edge Function valida a assinatura com Web Crypto, compara em tempo constante e rejeita timestamps com mais de 300 segundos. O segredo HMAC é lido do Vault apenas no banco e dentro da função. A rotação continua idempotente pelo campo `senha_expira_em`.

Foi comparado o HMAC produzido por `extensions.hmac` no Postgres com o HMAC calculado independentemente em Python para o mesmo segredo, timestamp e corpo; os valores coincidiram exatamente. O Supabase confirmou o deploy da versão 10. A chamada real de cron foi executada no teste e respondeu HTTP 200 com `skipped=true`, pois a senha ainda estava válida até 2026-12-07 22:41 UTC. A verificação de timestamp expirado e replay ainda não foi confirmada; não liberar produção até completar esses dois testes.

## Execução real do job HMAC no teste

Depois do deploy v10, o job de teste foi atualizado para a nova assinatura:
- job `omega-motoristas-password-rotation`, ID 5, ativo, execução horária;
- URL e publishable key são lidas do Vault em tempo de execução;
- o comando usa `extensions.hmac` e envia timestamp + assinatura;
- conferência confirmou `uses_hmac=true`, `sends_signature=true`, `sends_shared_secret=false`;
- o job não contém URL fixa do projeto no comando;
- uma execução manual do comando idêntico ao job gerou resposta HTTP 200: `{"success":true,"skipped":true,...}`, porque a senha ainda não havia vencido.

Isso valida a chamada real publishable + HMAC + Vault + pg_net + Edge Function. Não foi feita alteração de senha durante o teste. Os testes de assinatura adulterada, timestamp expirado e replay ainda precisam ser concluídos.


## Validação adicional de segurança e assinatura HMAC — 30/11/2026

Foram concluídos testes adicionais no projeto de teste, sem alterar o projeto de produção.

### Assinatura e repetição do cron

Foram enviadas quatro requisições reais à Edge Function de teste, passando por `pg_net`, usando a chave publicável e assinaturas HMAC geradas no próprio Postgres sem expor o segredo:

| Cenário | HTTP | Resultado |
|---|---:|---|
| Assinatura válida | 200 | `success=true`, `skipped=true` |
| Repetição idêntica (replay) | 200 | `success=true`, `skipped=true`; nenhuma segunda rotação |
| Timestamp 10 minutos vencido, com HMAC correto | 401 | Rejeitado como assinatura inválida/expirada |
| Assinatura adulterada | 401 | Rejeitada |

A senha de teste não foi alterada. A validade registrada permaneceu em 2026-12-07 22:41 UTC. Os quatro resultados foram consultados na tabela de respostas do pg_net.

### Isolamento do perfil motorista no banco

Foi feita simulação transacional de claims JWT com o papel Postgres `authenticated`, usando o usuário motorista de teste. A transação foi revertida:

- `veiculos`: 0 linhas visíveis.
- `ordens_servico`: 0 linhas visíveis.
- `revisoes`: 0 linhas visíveis.
- `anexos`: 0 linhas visíveis.
- `omega_acessos`: somente o próprio cadastro visível.

Também foi confirmado que:
- `omega_motoristas_config` não concede SELECT a `anon` nem `authenticated`; somente `service_role` tem acesso.
- As três RPCs do backend de motorista (`omega_motoristas_get_secret`, `omega_motoristas_set_secret`, `omega_motoristas_session_valid`) não concedem EXECUTE a `anon` ou `authenticated`; o teste de chamada da RPC de segredo como `authenticated` retornou `permission denied`.
- A conta de Marcos no teste continua ativa, com permissão administrativa; as funções de autorização retornaram `usuario_ativo=true` e `pode_gerenciar=true`.

**Interpretação:** o perfil motorista não consegue consultar diretamente os dados operacionais pelo Data API, mesmo que o papel autenticado tenha privilégios de tabela. A leitura autorizada deve passar pela Edge Function `motoristas-dados`, que valida usuário, perfil, expiração e sessão antes de consultar com service role.

Essa simulação valida a lógica de RLS e grants, mas não substitui um login real com token emitido pelo Supabase nem a validação visual da tela em um aparelho.

### Verificação estática do frontend e produção

- O JavaScript embutido no `index.html` atual do repositório de teste passou na análise de sintaxe com `new Function`.
- SHA do `index.html` de teste consultado: `830ecc299c3867772b79e306bb41a3ea095421c4`.
- SHA do `index.html` de produção consultado: `70b4de6ed2d938fdf5063e0df07f205679cd071c`, sem alteração.
- Nenhum deploy de frontend, migration ou Edge Function foi feito em produção.

### Pendências que continuam bloqueando a liberação

1. **Backup e restauração:** as ferramentas disponíveis nesta sessão não oferecem operação de backup/snapshot nem restauração de projeto. É necessário criar/confirmar o backup no painel Supabase e demonstrar que ele pode ser restaurado. Backup não verificado não atende ao critério.
2. **Migration versionada e histórico:** a pasta `supabase/migrations` do repositório não corresponde ao histórico aplicado no banco de teste, e alterações manuais (incluindo `retornos`) não estão reconciliadas. O ambiente de execução conectado não disponibiliza Supabase CLI para executar `supabase migration new` e gerar a migration canônica. Não foi inventado nome/versão nem alterado o histórico para mascarar a divergência.
3. **Teste autenticado real:** falta executar o fluxo com tokens reais de Marcos e motorista: `status`, `setup`/visualização de senha, login do motorista, busca e leitura no aparelho, negativa de acesso administrativo, e invalidação de sessão após rotação. Não foi lida nem exposta senha de usuário para simular esse teste.
4. **Teste funcional de fotos e fluxo operacional:** falta smoke test autenticado de abertura/resolução de OS com anexos, reabertura da mesma OS, revisões, timeline e permissões de edição/exclusão.
5. **Produção:** continuam pendentes backup restaurável, migration revisada, secrets exclusivos, extensões/cron, publicação coordenada das funções e frontend e smoke tests. Produção permanece intocada.

A próxima etapa só pode avançar após a assistência necessária do responsável pelo painel/contas para backup restaurável e testes autenticados. Não liberar produção com base apenas em testes SQL simulados.


## Revisão adicional da migration incremental — 30/11/2026

O rascunho `docs/sql/PRODUCAO_RUNTIME_ALIGNMENT.sql` recebeu dois reforços após comparar os schemas reais de teste e produção:

- Constraint de integridade para garantir que somente o perfil `motorista` possa ter `mecanico_id IS NULL`; perfis `mecanico` e `administrador` precisam manter vínculo com mecânico.
- Índices nas FKs de retorno de OS/revisão e no vínculo de configuração de motorista, cobrindo os avisos de FK sem índice encontrados nos Advisors.

O rascunho atualizado foi executado novamente em transação com `ROLLBACK` tanto no projeto de teste quanto no projeto de produção. As duas execuções terminaram sem erro. Isso é validação de compatibilidade, não aplicação persistente. A produção continua sem as colunas/tabela de motorista e sem a constraint nova; nada foi gravado nela.

### Revisão estática da tela de motorista

A leitura do frontend e da Edge Function confirmou:
- a tela de motorista usa uma lista própria e pesquisa por placa, chassi, marca, modelo, ano, cor e setor;
- a tela abre os detalhes do veículo e mostra OS e revisões em modo de leitura;
- o fluxo de motorista não renderiza as áreas de criação/edição do mecânico;
- a Edge Function exige JWT válido, valida conta ativa e perfil exato `motorista`, valida expiração e sessão atualizada e só então lê os dados com service role;
- a tela de motorista não recebe a senha; a consulta de senha é restrita à função administrativa `motoristas-admin`.

Ainda falta o teste real no aparelho e com token de login emitido pelo Supabase. A revisão de código e a simulação de RLS não substituem esse teste.


## Conferência final do agendamento e limitações do plano — 30/11/2026

- O job de teste `omega-motoristas-password-rotation` permanece ativo como ID 5, frequência horária.
- A última execução automática consultada no histórico do pg_cron terminou com status `succeeded`.
- A execução manual de assinatura válida continuou retornando `skipped=true`; a senha não foi trocada.
- O comando do job lê o segredo do Vault e envia assinatura; a consulta confirmou que não envia o cabeçalho antigo de segredo compartilhado.
- No projeto de produção, `cron.job` e `net._http_response` não existem; as extensões `pg_cron` e `pg_net` ainda não estão instaladas. Vault e pgcrypto já estão instalados, com pgcrypto no schema `extensions`. Nenhum job de rotação foi criado em produção.

A organização Supabase está no plano **Free**. A documentação oficial informa que a proteção contra senhas vazadas (Have I Been Pwned) está disponível no plano Pro ou superior. Portanto, o aviso `Leaked Password Protection Disabled` não pode ser corrigido nas configurações atuais sem upgrade. A senha automática dos motoristas é gerada aleatoriamente e longa; para senhas manuais de funcionários, continuar usando senhas fortes e não reutilizadas. Referência: https://supabase.com/docs/guides/auth/password-security

O aviso de múltiplas policies SELECT em `mecanicos` é de desempenho, não uma permissão extra para motoristas: as duas policies combinam as condições de leitura e não foram alteradas sem necessidade. Os índices de FKs foram adicionados ao rascunho incremental; os avisos atuais permanecem até uma migration real ser aplicada, o que ainda depende do processo de implantação versionado.


## Migration incremental versionada e aplicada no teste

A migration `omega_runtime_alignment` foi aplicada com sucesso somente no projeto Supabase de teste. O Supabase registrou a versão `20261201020203`, e o arquivo correspondente foi versionado no repositório:

- `supabase/migrations/20261201020203_omega_runtime_alignment.sql`
- https://github.com/Akumaa7/OmegaCMMS-Teste/blob/main/supabase/migrations/20261201020203_omega_runtime_alignment.sql
- O conteúdo do arquivo versionado foi comparado com o rascunho executado; ambos correspondem exatamente após remover os delimitadores de transação do rascunho.

Verificação após aplicação:
- constraint `omega_acessos_perfil_vinculo_check` presente;
- índices `omega_motoristas_config_user_id_idx`, `ordens_servico_retorno_de_idx` e `revisoes_retorno_de_idx` presentes;
- `authenticated` continua sem SELECT em `omega_motoristas_config`;
- o histórico do Supabase de teste contém a versão `20261201020203`.

O Advisor do teste deixou de reportar FKs sem índice após a aplicação. Permanecem os avisos de `pg_net` no schema `public`, policies permissivas duplicadas em `mecanicos` e índices ainda não utilizados. O RLS sem policy em `omega_motoristas_config` é intencional porque a tabela não concede privilégios a `anon`/ `authenticated` e é acessada apenas pelo backend.

**Importante:** isso versiona e reconcilia esta migration nova, mas não resolve o histórico antigo incompleto/divergente do repositório. Não criar arquivos retroativos nem marcar migrations antigas como aplicadas sem recuperar e comparar o SQL efetivamente executado. A migration nova ainda não foi aplicada em produção.


### Revalidação após a migration versionada

Depois de aplicar `20261201020203_omega_runtime_alignment` no teste, a simulação de RLS foi repetida e manteve o resultado esperado: motorista enxerga zero linhas de veículos, OS, revisões e anexos diretamente; enxerga somente o próprio cadastro em `omega_acessos`. Marcos continua com `omega_usuario_ativo=true` e `omega_pode_gerenciar_usuarios=true`.

A constraint de vínculo também foi testada: tentativa de deixar o cadastro de Marcos (perfil não motorista) sem `mecanico_id` foi rejeitada pelo banco, e a consulta posterior confirmou que o vínculo permaneceu intacto. O cadastro motorista continua com `mecanico_id` nulo.

As permissões finais verificadas continuam:
- `anon`: sem SELECT na tabela de configuração;
- `authenticated`: sem SELECT na tabela de configuração e sem EXECUTE na RPC de segredo;
- `service_role`: com acesso à configuração e à RPC de segredo, conforme necessário ao backend.

Nenhum desses ensaios alterou os registros operacionais do projeto de teste além da aplicação da migration aditiva e dos índices/constraint; as tentativas de teste de integridade foram rejeitadas sem alterar os dados.


## Limitação confirmada do plano Supabase Free: backup

A organização está no plano Free. A documentação oficial confirma que o Free **não possui backups automáticos**; é necessário gerar exportação manual com Supabase CLI/pg_dump e guardar uma cópia fora do Supabase. Backups diários automáticos estão disponíveis no Pro ou superior. Além disso, o dump do banco não inclui os arquivos armazenados pelo Storage API: os objetos do bucket privado `os-fotos` precisam de backup separado.

Referências oficiais:
- https://supabase.com/kb/faqs/platform/free-plan-backups
- https://supabase.com/docs/guides/platform/backups

Por isso, não existe um snapshot restaurável pronto para esta implantação. O backup precisa incluir:
1. dump lógico do banco (incluindo Auth e metadados);
2. cópia dos objetos do bucket `os-fotos`;
3. teste de restauração do dump em PostgreSQL isolado;
4. conferência de integridade dos arquivos e referências do Storage.

A ferramenta de execução desta sessão não oferece `pg_dump`, acesso ao pooler com senha do banco, nem exportação/restore de Storage. Não vou declarar backup realizado nem liberar a migration de produção sem isso.


## Decisão de implantação: permanecer no plano Free

Decisão do responsável pelo projeto em 30/11/2026: manter a organização Supabase no plano Free. Não solicitar upgrade para Pro.

A estratégia de proteção será backup manual, mantido fora do Supabase, antes de qualquer mudança em produção. A sequência obrigatória passa a ser:

1. Gerar exportação lógica do banco com Supabase CLI `db dump` (roles, schema e dados), usando a connection string do banco de produção. Guardar os arquivos fora do repositório e sem expor credenciais.
2. Exportar separadamente todos os objetos do bucket privado `os-fotos`. O dump SQL contém apenas metadados do Storage, não os arquivos binários.
3. Conferir tamanho, integridade e contagem dos arquivos exportados.
4. Testar restauração em um PostgreSQL/projeto isolado, sem tocar no banco de produção.
5. Só depois revisar e executar a migration de produção, com plano de rollback e janela de manutenção.

A documentação oficial do Supabase confirma que projetos Free não recebem backups automáticos e recomenda exportações regulares via Supabase CLI. Também confirma que os objetos do Storage não são incluídos nos backups de banco:
- https://supabase.com/kb/faqs/platform/free-plan-backups
- https://supabase.com/docs/guides/platform/backups

### Ação externa necessária

O assistente não tem acesso ao shell do notebook do responsável, à senha de conexão do banco de produção, nem a um mecanismo de exportação binária do Storage nesta sessão. Esses dados não devem ser enviados no chat. Para continuar, o responsável precisará executar o backup no notebook Debian com as credenciais inseridas localmente, sem colocá-las no GitHub ou na conversa, e disponibilizar os arquivos resultantes em local seguro para conferência.

Até essa confirmação, produção permanece bloqueada e intocada. O plano Free é mantido.
