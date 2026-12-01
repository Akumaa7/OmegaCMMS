# OmegaCMMS — plano de implantação em produção

Estado deste pacote: **preparação em branch; nada aplicado ao projeto Supabase de produção**.

## Alvo
- Repositório: Akumaa7/OmegaCMMS
- Projeto Supabase: produção (referência mantida fora de arquivos de configuração e sem credenciais neste documento).
- Projeto de teste não deve ser usado como destino de chamadas ou secrets de produção.

## Conteúdo preparado nesta branch
- Migration incremental `20261201020203_omega_runtime_alignment.sql`.
- Edge Functions `gerenciar-usuarios`, `motoristas-dados` e `motoristas-admin` copiadas das versões testadas.
- `supabase/config.toml` com verificação JWT alinhada ao desenho das funções.
- Script de cron HMAC, condicionado aos pré-requisitos de produção.

## Compatibilidade verificada
- Produção possui as tabelas operacionais, as funções `omega_private.omega_usuario_ativo()` e `omega_private.omega_pode_gerenciar_usuarios()`, e Supabase Vault.
- Os dois registros atuais em `omega_acessos` estão ativos e possuem `mecanico_id`; a coluna nova `tipo_perfil` será preenchida como `mecanico` pelo default.
- A migration incremental foi ensaiada anteriormente em transação com ROLLBACK no teste e na produção. Isso não equivale a aplicação persistente nem a teste de restauração.
- Produção ainda não possui `pg_cron` nem `pg_net`; o cron não pode ser instalado antes de habilitar e validar essas extensões.
- O job do teste não deve ser copiado. URL, publishable key e segredo HMAC devem ser criados especificamente para produção.

## Bloqueios antes de qualquer deploy
1. Concluir backup manual e validar recuperação; incluir dados Auth e objetos do bucket Storage separadamente. O dump público atual, isoladamente, não é recuperação completa.
2. Executar teste autenticado real com conta administrativa e conta motorista, incluindo login, leitura, negação de acesso direto e invalidação de sessão.
3. Fazer smoke test de OS, reabertura, reincidência, revisão e anexos com contas reais de teste.
4. Confirmar no Dashboard Supabase a disponibilidade e o schema suportado de `pg_cron` e `pg_net`. Não instalar se a extensão não estiver disponível para o projeto.
5. Criar secrets exclusivos de produção no Vault; nunca copiar secrets do projeto de teste.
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
