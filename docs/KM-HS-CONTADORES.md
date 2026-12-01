# Contadores independentes: KM e horímetro (HS)

## Regra funcional

- Um equipamento pode usar KM, HS, ambos ou nenhum.
- KM e HS são campos separados e opcionais. Não existe seletor de modo nem terceiro campo.
- A leitura de HS é armazenada em horas com uma casa decimal.
- A OS guarda uma fotografia das leituras no momento da abertura: `km` e `hs`. Cada uma pode ser nula.
- A revisão guarda as leituras efetivas: `km` e `hs`, também independentes e opcionais.
- Os próximos intervalos são independentes: `prox_km` e `prox_hs`. A data continua sendo um limite separado.
- Alertas comparam KM somente com KM e HS somente com HS. Nunca há comparação cruzada.
- Se apenas um contador for informado, o outro permanece sem leitura; não é preenchido com zero.

## Compatibilidade

A migração `20261201134838_add_independent_km_hs_counters.sql` adiciona as colunas de HS aos equipamentos e revisões, adiciona KM/HS às OS e permite KM nulo nas revisões. Não altera nem preenche os registros existentes. Assim, histórico legado sem HS permanece com `hs = NULL`.

## Verificações de implantação no TESTE

1. Confirmar as colunas em `veiculos`, `revisoes` e `ordens_servico`.
2. Cadastrar um equipamento apenas com HS e outro com KM + HS.
3. Abrir OS com ambos, só KM, só HS e nenhum; conferir que a OS preserva exatamente o que foi informado.
4. Registrar revisões com apenas um contador e com ambos.
5. Definir próximos intervalos independentes e confirmar que o alerta de KM não reage ao HS e vice-versa.
6. Conferir o histórico antigo sem HS e o acesso de motorista.
7. Não aplicar esta migração em produção até a aprovação explícita do responsável.
