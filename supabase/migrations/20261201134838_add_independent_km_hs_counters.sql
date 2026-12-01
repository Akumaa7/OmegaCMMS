-- KM e horímetro independentes. NULL preserva leituras não informadas.
alter table public.veiculos
  add column if not exists hs numeric(12,1),
  add column if not exists prox_hs numeric(12,1);

alter table public.revisoes
  add column if not exists hs numeric(12,1),
  add column if not exists prox_hs numeric(12,1),
  alter column km drop not null;

alter table public.ordens_servico
  add column if not exists km integer,
  add column if not exists hs numeric(12,1);

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'veiculos_hs_nonnegative') then
    alter table public.veiculos add constraint veiculos_hs_nonnegative check (hs is null or hs >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'veiculos_prox_hs_nonnegative') then
    alter table public.veiculos add constraint veiculos_prox_hs_nonnegative check (prox_hs is null or prox_hs >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'revisoes_hs_nonnegative') then
    alter table public.revisoes add constraint revisoes_hs_nonnegative check (hs is null or hs >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'revisoes_prox_hs_nonnegative') then
    alter table public.revisoes add constraint revisoes_prox_hs_nonnegative check (prox_hs is null or prox_hs >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'ordens_servico_km_nonnegative') then
    alter table public.ordens_servico add constraint ordens_servico_km_nonnegative check (km is null or km >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'ordens_servico_hs_nonnegative') then
    alter table public.ordens_servico add constraint ordens_servico_hs_nonnegative check (hs is null or hs >= 0);
  end if;
end $$;

comment on column public.veiculos.hs is 'Leitura atual do horímetro, em horas; NULL significa não informado.';
comment on column public.veiculos.prox_hs is 'Próxima revisão por horímetro, em horas; NULL significa não definida.';
comment on column public.revisoes.hs is 'Leitura do horímetro na revisão, em horas; NULL significa não informado.';
comment on column public.revisoes.prox_hs is 'Próxima revisão por horímetro, em horas; NULL significa não definida.';
comment on column public.ordens_servico.km is 'Leitura do odômetro no momento da abertura da OS; NULL significa não informado.';
comment on column public.ordens_servico.hs is 'Leitura do horímetro no momento da abertura da OS; NULL significa não informado.';
