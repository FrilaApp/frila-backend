-- Recebimento idempotente de avisos (webhooks) de pagamento do Asaas (PR-09a).
--
-- Tabela própria de entrada (`privado.pagamento_aviso_recebido`), distinta de
-- `privado.pagamento_evento` (PR-03, mudanças de estado). Esta camada APENAS recebe e registra
-- avisos sem duplicar: não altera cobrança, posição nem turno e não confia na ordem de chegada.
--
-- Regra operacional do Asaas (https://docs.asaas.com/docs/sobre-os-webhooks):
-- o Asaas aceita apenas HTTP 200 como sucesso e pausa a fila após 15 falhas consecutivas.
-- Por isso, avisos autênticos que não podem ser usados diretamente são registrados com
-- `motivo_revisao` (lista fechada) e recebem HTTP 200.
--
-- Privacidade (LGPD / RN15): guarda somente identificadores opacos, tipo de evento, status,
-- valor em centavos inteiros e motivo de revisão. Nunca armazena corpo bruto, CPF, nome,
-- e-mail, telefone ou descrição livre.
-- Prazo de retenção explícito: 180 dias em `retencao_ate`, com limpeza diária via `pg_cron`.
--
-- Formato de referência: documentação oficial do Asaas
-- (https://docs.asaas.com/docs/sobre-os-webhooks e
--  https://docs.asaas.com/docs/receba-eventos-do-asaas-no-seu-endpoint-de-webhook).
-- Webhook de autorização de estorno (PIX_REFUND) fica fora deste escopo.

create table privado.pagamento_aviso_recebido (
  id                 bigserial   primary key,
  provedor           text        not null
    constraint pagamento_aviso_provedor_valido check (provedor in ('asaas')),
  provedor_evento_id text        not null
    constraint pagamento_aviso_evento_id_nao_vazio check (pg_catalog.btrim(provedor_evento_id) <> ''),
  tipo_evento        text        not null
    constraint pagamento_aviso_tipo_nao_vazio check (pg_catalog.btrim(tipo_evento) <> ''),
  recurso_id         text
    constraint pagamento_aviso_recurso_id_nao_vazio check (recurso_id is null or pg_catalog.btrim(recurso_id) <> ''),
  referencia_externa text
    constraint pagamento_aviso_referencia_nao_vazia check (referencia_externa is null or pg_catalog.btrim(referencia_externa) <> ''),
  status_recurso     text
    constraint pagamento_aviso_status_nao_vazio check (status_recurso is null or pg_catalog.btrim(status_recurso) <> ''),
  valor_centavos     bigint
    constraint pagamento_aviso_valor_nao_negativo check (valor_centavos is null or valor_centavos >= 0),
  motivo_revisao     text
    constraint pagamento_aviso_motivo_revisao_valido check (
      motivo_revisao is null or motivo_revisao in (
        'valor_invalido',
        'cobranca_sem_id',
        'evento_fora_de_escopo',
        'evento_desconhecido',
        'campo_obrigatorio_ausente',
        'corpo_ilegivel',
        'corpo_grande_demais'
      )
    ),
  evento_criado_em   timestamptz,
  recebido_em        timestamptz not null default privado.agora(),
  retencao_ate       timestamptz not null default (privado.agora() + interval '180 days'),
  constraint pagamento_aviso_retencao_coerente check (retencao_ate > recebido_em),
  constraint pagamento_aviso_provedor_evento_unico unique (provedor, provedor_evento_id)
);

create index idx_pagamento_aviso_recebido_recurso
  on privado.pagamento_aviso_recebido (provedor, recurso_id)
  where recurso_id is not null;

create index idx_pagamento_aviso_recebido_retencao
  on privado.pagamento_aviso_recebido (retencao_ate);

comment on table privado.pagamento_aviso_recebido is
  'Caixa de entrada idempotente de avisos (webhooks) do provedor de pagamento (PR-09a). Apenas registra o recebimento sem duplicar por (provedor, provedor_evento_id), sem corpo bruto e sem dados pessoais (sem CPF, nome ou descrição), e sem alterar cobrança, posição ou turno. Avisos autênticos inutilizáveis recebem motivo_revisao. Retenção padrão de 180 dias.';

revoke all on table privado.pagamento_aviso_recebido from public, anon, authenticated;
grant select, insert, delete on table privado.pagamento_aviso_recebido to service_role;
grant usage, select on sequence privado.pagamento_aviso_recebido_id_seq to service_role;
alter table privado.pagamento_aviso_recebido enable row level security;

create or replace function privado.registrar_aviso_pagamento(
  p_provedor           text,
  p_provedor_evento_id text,
  p_tipo_evento        text,
  p_recurso_id         text        default null,
  p_referencia_externa text        default null,
  p_status_recurso     text        default null,
  p_valor_centavos     bigint      default null,
  p_evento_criado_em   timestamptz default null,
  p_motivo_revisao     text        default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inserido boolean;
begin
  insert into privado.pagamento_aviso_recebido (
    provedor,
    provedor_evento_id,
    tipo_evento,
    recurso_id,
    referencia_externa,
    status_recurso,
    valor_centavos,
    evento_criado_em,
    motivo_revisao
  )
  values (
    p_provedor,
    p_provedor_evento_id,
    p_tipo_evento,
    p_recurso_id,
    p_referencia_externa,
    p_status_recurso,
    p_valor_centavos,
    p_evento_criado_em,
    p_motivo_revisao
  )
  on conflict (provedor, provedor_evento_id) do nothing;

  get diagnostics v_inserido = row_count;
  return v_inserido;
end $$;

comment on function privado.registrar_aviso_pagamento(text, text, text, text, text, text, bigint, timestamptz, text) is
  'Registra de forma idempotente um aviso de pagamento em privado.pagamento_aviso_recebido. Retorna true se gravou novo aviso ou false se (provedor, provedor_evento_id) já havia sido recebido. Não altera cobrança, posição ou turno. Execução restrita a service_role.';

revoke all on function privado.registrar_aviso_pagamento(text, text, text, text, text, text, bigint, timestamptz, text)
  from public, anon, authenticated;
grant execute on function privado.registrar_aviso_pagamento(text, text, text, text, text, text, bigint, timestamptz, text)
  to service_role;

create or replace function privado.limpar_avisos_pagamento_vencidos()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_removidos integer;
begin
  delete from privado.pagamento_aviso_recebido
   where retencao_ate <= privado.agora();
  get diagnostics v_removidos = row_count;
  return v_removidos;
end $$;

comment on function privado.limpar_avisos_pagamento_vencidos() is
  'Remove avisos de privado.pagamento_aviso_recebido cujo prazo de retenção (180 dias) já expirou. Execução restrita a service_role.';

revoke all on function privado.limpar_avisos_pagamento_vencidos() from public, anon, authenticated;
grant execute on function privado.limpar_avisos_pagamento_vencidos() to service_role;

-- Agendamento diário de retenção (180 dias), no padrão de pg_cron do repositório.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('limpar_avisos_pagamento_vencidos')
      where exists (select 1 from cron.job where jobname = 'limpar_avisos_pagamento_vencidos');
    perform cron.schedule(
      'limpar_avisos_pagamento_vencidos',
      '35 4 * * *',
      'select privado.limpar_avisos_pagamento_vencidos()'
    );
  end if;
end $$;
