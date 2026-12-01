# OmegaCMMS — plano de implantação em produção

Estado deste pacote: **correções preparadas em branch; nada aplicado ao projeto Supabase de produção**.

Branch de correção: `correcao-seguranca-motoristas-20261201`.

## Alvo
- Repositório: Akumaa7/OmegaCMMS
- Projeto Supabase: produção (referência mantida fora de arquivos de configuração e sem credenciais neste documento).
- Projeto de teste não deve ser usado como destino de chamadas ou secrets de produção.

## Conteúdo preparado nesta branch
- Migration incremental `20261201020203_omega_runtime_alignment.sql`.
- Edge Functions `gerenciar-usuarios`, `motoristas-dados` e `motoristas-admin` copiadas das versões testadas.
- `supabase/config.toml` com verificação JWT alinhada ao desenho das funções.
- Script de cron HMAC com pré-validação de extensões, secrets e migration.
- Portal de motorista somente leitura, com pesquisa de veículos e histórico de OS/revisões, integrado sem substituir o restante do frontend principal.
- Proteção da conta compartilhada contra redefinição de senha e desativação pelo gerenciador comum.
- Verificador HMAC compartilhado com testes Deno e workflow GitHub Actions.

## Compatibilidade verificada
- Produção possui as tabelas operacionais, as funções `omega_private.omega_usuario_ativo()` e `omega_private.omega_pode_gerenciar_usuarios()`, e Supabase Vault.
- Os dois registros atuais em `omega_acessos` estão ativos e possuem `mecanico_id`; a migration os classifica conforme `pode_gerenciar_usuarios` (administrador ou mecânico). Se uma conta `motoristas` preexistente estiver sem `mecanico_id`, ela é classificada como motorista antes da constraint.
- A migration corrigida foi executada no projeto de teste dentro de transação com `ROLLBACK`; não persistiu alterações. O teste valida a sintaxe/compatibilidade, não a implantação funcional nem a recuperação de backup.
- Em produção, `pg_cron` 1.6.4 e `pg_net` 0.20.4 estão disponíveis, mas ainda não instalados; `pgcrypto` 1.3 já está instalado.
- A auditoria somente leitura encontrou 1 objeto JPEG em `storage.objects` no bucket `os-fotos` (caminho sob `null/`) e 0 linhas em `public.anexos`. Não há linha correspondente no catálogo; pode ser um objeto órfão ou foto de revisão sem metadado. Preservar no backup e não apagar.
- A criptografia GPG do dump completo `02-data.sql` ainda não está comprovada e não há teste de restauração. O dump inclui dados sensíveis de Auth/Storage e deve permanecer protegido localmente.
- A função `gerenciar-usuarios` agora bloqueia `set_active` e `reset_password` para a conta compartilhada e reserva o nome `motoristas`.
- O HMAC agora assina JSON canônico; o script SQL e a função usam a mesma representação compacta, eliminando divergência de espaços do JSONB.
- A suíte Deno cobre assinatura válida, corpo adulterado, timestamp expirado e formato inválido; o workflow GitHub Actions executa os testes.
- Produção ainda não possui `pg_cron` nem `pg_net`; o cron não pode ser instalado antes de habilitar e validar essas extensões.
- O job do teste não deve ser copiado. Criar no Vault de produção os secrets project_url e secret_key com valores exclusivos de produção; a ação setup cria omega_motoristas_cron_secret e omega_motoristas_password. A secret API key deve ser criada no Dashboard do projeto de produção e nunca colocada no frontend ou no GitHub.

## Bloqueios antes de qualquer deploy
1. Concluir backup manual e validar recuperação; incluir dados Auth e objetos do bucket Storage separadamente. O dump público atual, isoladamente, não é recuperação completa.
2. Executar teste autenticado real com conta administrativa e conta motorista, incluindo login, leitura, negação de acesso direto e invalidação de sessão.
3. Fazer smoke test de OS, reabertura, reincidência, revisão e anexos com contas reais de teste, conforme `docs/MOTORISTAS-SEGURANCA-TESTES.md`.
4. Confirmar no Dashboard Supabase a disponibilidade e o schema suportado de `pg_cron` e `pg_net`. Não instalar se a extensão não estiver disponível para o projeto.
5. Criar uma secret API key exclusiva no Dashboard de produção e guardar project_url e secret_key no Vault. A ação setup de Marcos gera os segredos HMAC e senha. Nunca copiar secrets do projeto de teste.
6. Conferir o diff final e o histórico de migrations antes de aplicar.

## Ordem de implantação quando os bloqueios forem liberados
1. Aplicar a migration incremental e conferir colunas, constraint, índices, tabela de configuração, funções e grants.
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
