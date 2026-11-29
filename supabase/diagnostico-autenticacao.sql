-- DIAGNÓSTICO SOMENTE DE LEITURA
-- Execute no SQL Editor do Supabase do projeto Omega.
-- Não cria, altera ou apaga tabelas, políticas, usuários ou registros.

-- 1) Colunas, tipos, nulabilidade e valores padrão das tabelas envolvidas.
select
  c.table_name,
  c.ordinal_position,
  c.column_name,
  c.data_type,
  c.udt_name,
  c.is_nullable,
  c.column_default,
  c.identity_generation
from information_schema.columns c
where c.table_schema = 'public'
  and c.table_name in (
    'mecanicos', 'veiculos', 'revisoes', 'ordens_servico',
    'anexos', 'categorias', 'omega_acessos', 'omega_auditoria'
  )
order by c.table_name, c.ordinal_position;

-- 2) Chaves primárias, estrangeiras, uniques e checks.
select
  tc.table_name,
  tc.constraint_name,
  tc.constraint_type,
  kcu.column_name,
  ccu.table_name as tabela_referenciada,
  ccu.column_name as coluna_referenciada,
  rc.update_rule,
  rc.delete_rule
from information_schema.table_constraints tc
left join information_schema.key_column_usage kcu
  on kcu.constraint_schema = tc.constraint_schema
 and kcu.constraint_name = tc.constraint_name
 and kcu.table_name = tc.table_name
left join information_schema.constraint_column_usage ccu
  on ccu.constraint_schema = tc.constraint_schema
 and ccu.constraint_name = tc.constraint_name
left join information_schema.referential_constraints rc
  on rc.constraint_schema = tc.constraint_schema
 and rc.constraint_name = tc.constraint_name
where tc.table_schema = 'public'
  and tc.table_name in (
    'mecanicos', 'veiculos', 'revisoes', 'ordens_servico',
    'anexos', 'categorias', 'omega_acessos', 'omega_auditoria'
  )
order by tc.table_name, tc.constraint_type, tc.constraint_name, kcu.ordinal_position;

-- 3) RLS e políticas atuais.
select
  schemaname,
  tablename,
  policyname,
  permissive,
  roles,
  cmd,
  qual,
  with_check
from pg_policies
where schemaname = 'public'
  and tablename in (
    'mecanicos', 'veiculos', 'revisoes', 'ordens_servico',
    'anexos', 'categorias', 'omega_acessos', 'omega_auditoria'
  )
order by tablename, policyname;

-- 4) Triggers já existentes nas tabelas envolvidas.
select
  trigger_name,
  event_object_table as tabela,
  action_timing,
  event_manipulation,
  action_statement
from information_schema.triggers
where trigger_schema = 'public'
  and event_object_table in (
    'mecanicos', 'veiculos', 'revisoes', 'ordens_servico',
    'anexos', 'categorias', 'omega_acessos', 'omega_auditoria'
  )
order by event_object_table, trigger_name, event_manipulation;
