# OmegaCMMS — plano de implantação em produção

Estado deste pacote: **correções preparadas em branch; nada aplicado ao projeto Supabase de produção**.

Branch de correção: `correcao-seguranca-motoristas-20261201`.

## Alvo
- Repositório: Akumaa7/OmegaCMMS
- Projeto Supabase: produção (referência mantida fora de arquivos de configuração e sem credenciais neste documento).
- Projeto de teste não deve ser usado como destino de chamadas ou secrets de produção.

## Conteúdo preparado nesta branch
- Migrations incrementais `20261201020203_omega_runtime_alignment.sql` e `20261201105147_fix_motoristas_admin_profile.sql`.
- Edge Functions `gerenciar-usuarios`, `motoristas-dados` e `motoristas-admin` preparadas nesta branch; ainda precisam ser implantadas no projeto de teste para validação ponta a ponta do código exato do PR.
- `supabase/config.toml` com verificação JWT alinhada ao desenho das funções.
- Script de cron HMAC com pré-validação de extensões, secrets e migration.
- Portal de motorista somente leitura, com pesquisa de veículos e histórico de OS/revisões, integrado sem substituir o restante do frontend principal.
- Proteção da conta compartilhada contra redefinição de senha e desativação pelo gerenciador comum.
- Verificador HMAC compartilhado com testes Deno e workflow GitHub Actions.

## Compatibilidade verificada
- Produção possui as tabelas operacionais, as funções `omega_private.omega_usuario_ativo()` e `omega_private.omega_pode_gerenciar_usuarios()`, e Supabase Vault.
- Os dois registros atuais em `omega_acessos` estão ativos e possuem `mecanico_id`; a migration os classifica conforme `pode_gerenciar_usuarios` (administrador ou mecânico). Se uma conta `motoristas` preexistente estiver sem `mecanico_id`, ela é classificada como motorista antes da constraint.
- A migration de alinhamento `20261201020203` foi aplicada no projeto de teste e consta no histórico; a classificação inicial de Marcos permaneceu como `mecanico` apesar de `pode_gerenciar_usuarios=true`, sinal de que o ambiente tinha uma versão anterior do SQL sob o mesmo identificador.
- Foi criada e aplicada no TESTE a migration corretiva `20261201105147_fix_motoristas_admin_profile.sql`. Resultado validado: Marcos `administrador`, motorista `motorista`, vínculos preservados. Essa migration também será aplicada à produção após a migration de alinhamento; é idempotente.
- Em produção, `pg_cron` 1.6.4 e `pg_net` 0.20.4 estão disponíveis, mas ainda não instalados; `pgcrypto` 1.3 já está instalado.
- A auditoria somente leitura encontrou 1 objeto JPEG em `storage.objects` no bucket `os-fotos` (caminho sob `null/`) e 0 linhas em `public.anexos`. Não há linha correspondente no catálogo; pode ser um objeto órfão ou foto de revisão sem metadado. Preservar no backup e não apagar.
- O dump completo `02-data.sql` foi criptografado com GPG AES-256; a descriptografia foi comparada byte a byte (`GPG_OK`) e o manifesto SHA-256 validou todos os 10 arquivos.
- O dump foi restaurado isoladamente em PostgreSQL 17.11, mesma versão principal/minor da produção: 43 blocos COPY concluídos, 14 tabelas com contagens iguais às da produção, 40 chaves estrangeiras validadas e o objeto JPEG preservado com hash correspondente.
- Limites da recuperação: os históricos internos `auth.schema_migrations` (79 registros) e `storage.migrations` (82 registros) ainda não foram restaurados; a réplica local não inclui todos os serviços Supabase (Auth API, REST, Storage API, Realtime). Portanto, trata-se de uma restauração SQL e de dados validada, não de clone integral da plataforma.
- A função `gerenciar-usuarios` agora bloqueia `set_active` e `reset_password` para a conta compartilhada e reserva o nome `motoristas`.
- O código da branch usa `createSupabaseContext` com `auth: ["user", "secret"]`, verifica HMAC sobre `JSON.stringify(JSON.parse(body))` e o SQL assina o mesmo corpo compacto `{"action":"rotate"}`. O helper e os testes estão no PR; isso está correto para o corpo atual de uma única propriedade.
- Atenção à chave: o modo `secret` sem sufixo aceita somente a Secret API Key chamada `default` no projeto. O valor dessa chave é guardado no Vault sob o nome `secret_key`; o nome do segredo no Vault não muda o nome da chave API.
- A suíte Deno cobre assinatura válida, corpo adulterado, timestamp expirado e formato inválido; o workflow GitHub Actions executa os testes.
- Produção ainda não possui `pg_cron` nem `pg_net`; o cron não pode ser instalado antes de habilitar e validar essas extensões.
- O job atual do TESTE ainda está em `0 * * * *` e a função implantada é uma versão anterior (v10), que aceita `publishable` e valida o corpo bruto. Ela não representa o código atual do PR. Não copiar esse job nem considerar suas respostas 200 como teste do novo fluxo.
- Para a validação real no TESTE, a função atualizada deve receber a Secret API Key `default` do próprio projeto; guardar seu valor no Vault do TESTE como `secret_key`, além de `project_url`. Nunca colar a chave no GitHub, frontend ou chat. A ação setup cria `omega_motoristas_cron_secret` e `omega_motoristas_password`.

## Bloqueios antes de qualquer deploy
1. Backup SQL principal, Auth/Storage e objeto do bucket foram restaurados e validados localmente. Antes de implantação, decidir se é necessário recuperar também os 79/82 registros de histórico de migrações; não inventar nem reconstruir versões. Manter o backup criptografado e preservado.
2. Atualizar a função no projeto TESTE com o código exato da branch e validar o cron usando a Secret API Key `default` do TESTE. Depois executar teste autenticado real com conta administrativa e conta motorista, incluindo login, leitura, negação de acesso direto e invalidação de sessão.
3. Fazer smoke test de OS, reabertura, reincidência, revisão e anexos com contas reais de teste, conforme `docs/MOTORISTAS-SEGURANCA-TESTES.md`.
4. Confirmar no Dashboard Supabase a disponibilidade e o schema suportado de `pg_cron` e `pg_net`. Não instalar se a extensão não estiver disponível para o projeto.
5. Criar/confirmar a Secret API Key `default` exclusiva da produção no Dashboard e guardar project_url e secret_key no Vault de produção. A ação setup de Marcos gera os segredos HMAC e senha. Nunca copiar secrets do projeto de teste.
6. Conferir o diff final e o histórico de migrations antes de aplicar.

## Ordem de implantação quando os bloqueios forem liberados
1. Aplicar as migrations `20261201020203` e `20261201105147` em ordem; conferir colunas, constraints, índices, tabela de configuração, funções, grants e perfis existentes.
2. Publicar as três Edge Functions conforme `supabase/config.toml`.
3. Fazer testes autenticados administrativos e de motorista antes de publicar o frontend.
4. Habilitar extensões, criar secrets de produção e configurar o cron HMAC por último.
5. Publicar o frontend compatível e executar smoke tests completos.
6. Monitorar logs, cron e auditoria; interromper o rollout e reverter o frontend se qualquer verificação crítica falhar.

## Segurança e preservação de dados
- Não recriar nem substituir tabelas operacionais.
- Não copiar banco de teste para produção.
- Não inserir tokens, senhas, service-role keys ou segredos HMAC em GitHub.
- Não executar o SQL do cron antes de os pré-requisitos e secrets de produção estarem presentes.
- Não declarar a implantação concluída até confirmar os testes funcionais e de autorização.
