-- OmegaCMMS produção: agendamento semanal da senha de motoristas
-- Executar SOMENTE após:
-- 1) aplicar PRODUCAO_RUNTIME_ALIGNMENT.sql;
-- 2) implantar motoristas-admin com verify_jwt=false e autenticação interna validada;
-- 3) executar a ação setup como Marcos (isso cria omega_motoristas_cron_secret);
-- 4) criar no Vault os secrets project_url e secret_key com valores exclusivos de PRODUÇÃO;
--    secret_key deve conter a Secret API Key chamada 'default' do projeto,
--    pois motoristas-admin usa auth: ['user','secret'] (não aceita chave nomeada).
--
-- Não contém URLs, chaves ou senhas em texto. Não copiar o job do projeto de teste.

DO $preflight$
DECLARE
  v_project_url text;
  v_secret_key text;
  v_cron_secret text;
BEGIN
  IF to_regprocedure('cron.schedule(text,text,text)') IS NULL
     OR to_regprocedure('cron.unschedule(bigint)') IS NULL THEN
    RAISE EXCEPTION 'pg_cron não está habilitado. Ative a extensão antes de agendar.';
  END IF;

  IF to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') IS NULL THEN
    RAISE EXCEPTION 'pg_net não está habilitado ou a assinatura esperada não está disponível.';
  END IF;

  IF to_regclass('vault.decrypted_secrets') IS NULL THEN
    RAISE EXCEPTION 'Supabase Vault não está disponível.';
  END IF;

  IF to_regprocedure('extensions.hmac(bytea,bytea,text)') IS NULL THEN
    RAISE EXCEPTION 'pgcrypto/ HMAC não está disponível no schema extensions.';
  END IF;

  IF to_regclass('public.omega_motoristas_config') IS NULL
     OR to_regprocedure('public.omega_motoristas_get_secret(text)') IS NULL THEN
    RAISE EXCEPTION 'A migration de alinhamento ainda não foi aplicada.';
  END IF;

  SELECT decrypted_secret INTO v_project_url FROM vault.decrypted_secrets WHERE name='project_url' LIMIT 1;
  SELECT decrypted_secret INTO v_secret_key FROM vault.decrypted_secrets WHERE name='publishable_key' LIMIT 1;
  SELECT decrypted_secret INTO v_cron_secret FROM vault.decrypted_secrets WHERE name='omega_motoristas_cron_secret' LIMIT 1;

  IF coalesce(v_project_url,'') = '' OR coalesce(v_secret_key,'') = ''
     OR coalesce(v_cron_secret,'') = '' OR length(v_cron_secret) < 20 THEN
    RAISE EXCEPTION 'Secrets de produção ausentes ou inválidos no Vault. Não agendando.';
  END IF;
  IF v_project_url NOT LIKE 'https://%' THEN
    RAISE EXCEPTION 'project_url deve ser uma URL HTTPS válida.';
  END IF;
END
$preflight$;

-- Remover apenas um job anterior com o mesmo nome, se existir.
DO $replace_job$
DECLARE
  v_jobid bigint;
BEGIN
  FOR v_jobid IN
    SELECT jobid FROM cron.job WHERE jobname='omega-motoristas-password-rotation'
  LOOP
    PERFORM cron.unschedule(v_jobid);
  END LOOP;
END
$replace_job$;

-- Verifica a cada 5 minutos; motoristas-admin só renova quando completar 7 dias.
SELECT cron.schedule(
  'omega-motoristas-password-rotation',
  '*/5 * * * *',
  $job$
  WITH request AS (
    SELECT
      '{"action":"rotate"}'::jsonb AS body,
      '{"action":"rotate"}'::text AS body_text,
      floor(extract(epoch FROM clock_timestamp()))::bigint AS ts,
      (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name='omega_motoristas_cron_secret' LIMIT 1) AS signing_secret
  )
  SELECT net.http_post(
    url := rtrim((
      SELECT decrypted_secret
      FROM vault.decrypted_secrets
      WHERE name='project_url'
      LIMIT 1
    ), '/') || '/functions/v1/motoristas-admin',
    headers := jsonb_build_object(
      'Content-Type','application/json',
      'apikey',(
        SELECT decrypted_secret
        FROM vault.decrypted_secrets
        WHERE name='publishable_key'
        LIMIT 1
      ),
      'x-omega-cron-timestamp',request.ts::text,
      'x-omega-cron-signature',encode(
        extensions.hmac(
          convert_to(request.ts::text || '.' || '{"action":"rotate"}','UTF8'),
          convert_to(request.signing_secret,'UTF8'),
          'sha256'
        ),
        'hex'
      )
    ),
    body := request.body,
    timeout_milliseconds := 10000
  )
  FROM request;
  $job$
);

-- Conferência após executar:
-- SELECT jobid,jobname,schedule,active FROM cron.job
-- WHERE jobname='omega-motoristas-password-rotation';
-- SELECT jobid,status,start_time,end_time,return_message
-- FROM cron.job_run_details
-- WHERE jobid=(SELECT jobid FROM cron.job
--              WHERE jobname='omega-motoristas-password-rotation')
-- ORDER BY start_time DESC LIMIT 10;

-- Segurança: a fila do pg_net contém a secret API key de produção, timestamp e assinatura HMAC temporária.
-- O segredo HMAC nunca é enviado.
-- A função receptora aceita a assinatura por até 300 segundos e a operação
-- rotate é idempotente: após uma rotação bem-sucedida, chamadas repetidas são ignoradas.
