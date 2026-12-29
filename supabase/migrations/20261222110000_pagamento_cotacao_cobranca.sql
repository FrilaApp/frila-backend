-- Fundação privada. Nenhuma RPC, permissão de cliente ou integração externa.
-- A ausência de configuração também desliga novas operações.
create table privado.pagamento_configuracao (
  id boolean primary key default true constraint pagamento_config_unica check (id),
  ativo boolean not null default false,
  taxa_bps integer not null,
  pagador_taxa text not null,
  constraint pagamento_taxa_valida check (taxa_bps between 0 and 10000 and pagador_taxa in ('casa','profissional'))
);

create table privado.pagamento_cotacao (
  id uuid primary key default gen_random_uuid(),
  posicao_id uuid not null references public.posicao(id),
  contratante_id uuid not null references public.usuario(id),
  favorecido_profissional_id uuid not null references public.profissional(id),
  diaria_centavos bigint not null,
  taxa_bps integer not null,
  pagador_taxa text not null,
  taxa_centavos bigint not null,
  valor_total_centavos bigint not null,
  repasse_centavos bigint not null,
  congelada_em timestamptz not null default privado.agora()
);

create table privado.pagamento_cobranca (
  id uuid primary key default gen_random_uuid(),
  cotacao_id uuid not null references privado.pagamento_cotacao(id),
  posicao_id uuid not null references public.posicao(id),
  favorecido_profissional_id uuid not null references public.profissional(id),
  turno_inicio_em timestamptz not null,
  turno_fim_em timestamptz not null,
  pix_expira_em timestamptz not null,
  provedor text not null,
  conta_emissora_id text,
  conta_recebedora_id text not null,
  provedor_cobranca_id text,
  numero_fatura_provedor text,
  cobranca_estado text not null default 'aguardando_pix',
  criada_em timestamptz not null default privado.agora(),
  constraint pagamento_identidade_valida check (
    btrim(provedor) <> '' and btrim(conta_recebedora_id) <> ''
    and (conta_emissora_id is null or btrim(conta_emissora_id) <> '')
    and (provedor_cobranca_id is null or (conta_emissora_id is not null and btrim(provedor_cobranca_id) <> ''))),
  constraint pagamento_identidade_externa unique (provedor, conta_emissora_id, provedor_cobranca_id)
);

-- Falha inconclusiva continua ocupando a posição até a conciliação.
create unique index pagamento_posicao_ativa on privado.pagamento_cobranca(posicao_id)
  where cobranca_estado <> 'expirada';

-- A intenção precede qualquer envio. Não há fila nem decisão de quando estornar.
create table privado.pagamento_intencao_estorno (
  id uuid primary key default gen_random_uuid(),
  cobranca_id uuid not null references privado.pagamento_cobranca(id),
  valor_centavos bigint not null,
  estado text not null default 'registrada',
  criada_em timestamptz not null default privado.agora()
);
create unique index pagamento_estorno_aberto on privado.pagamento_intencao_estorno(cobranca_id)
  where estado not in ('concluida','recusada');

-- Apenas transições internas. O recebimento bruto de avisos tem outro ciclo de vida.
create table privado.pagamento_evento (
  id uuid primary key default gen_random_uuid(),
  cobranca_id uuid not null references privado.pagamento_cobranca(id),
  intencao_id uuid references privado.pagamento_intencao_estorno(id),
  estado_anterior text,
  estado_novo text not null,
  ocorrido_em timestamptz not null default privado.agora()
);

alter table privado.pagamento_configuracao enable row level security;
alter table privado.pagamento_cotacao enable row level security;
alter table privado.pagamento_cobranca enable row level security;
alter table privado.pagamento_intencao_estorno enable row level security;
alter table privado.pagamento_evento enable row level security;
revoke all on privado.pagamento_configuracao, privado.pagamento_cotacao, privado.pagamento_cobranca,
  privado.pagamento_intencao_estorno, privado.pagamento_evento from public, anon, authenticated, service_role;

-- auth.uid() pode ser nulo no servidor. Congelar os dois usuários em ordem
-- estável antes de consultar a marca de demonstração e o estado de cada conta.
create function privado.validar_partes_pagamento(p_casa uuid, p_profissional uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_usuario uuid;
begin
  perform 1 from privado.pagamento_configuracao where id and ativo for share;
  if not found then perform public.erro(403, 'sem_permissao'); end if;
  select usuario_id into strict v_usuario from public.profissional where id = p_profissional for key share;
  perform 1 from public.usuario where id in (p_casa, v_usuario) order by id for share;
  perform privado.exigir_conta_ativa();
  perform privado.exigir_conta_real(p_casa);
  perform privado.exigir_conta_real(v_usuario);
  if (select count(*) from public.usuario where id in (p_casa, v_usuario) and estado = 'ativa') <> 2 then
    perform public.erro(403, 'sem_permissao');
  end if;
end $$;

-- Para uma posição ainda aberta, o profissional é o candidato à reserva.
-- Não escolhe papel financeiro entre os membros da Casa.
create function privado.preparar_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  q privado.pagamento_cotacao;
  v public.vaga;
  p public.posicao;
  cfg privado.pagamento_configuracao;
begin
  if tg_table_name = 'pagamento_cotacao' then
    q := new;
  else
    select * into strict q from privado.pagamento_cotacao where id = new.cotacao_id;
  end if;
  select g.* into strict v from public.vaga g join public.posicao x on x.vaga_id = g.id
    where x.id = q.posicao_id for no key update of g;
  select * into strict p from public.posicao where id = q.posicao_id and vaga_id = v.id for update;
  if p.estado <> 'aberta' or v.estado <> 'publicada' then perform public.erro(403, 'sem_permissao'); end if;
  perform 1 from public.membro_estabelecimento
    where estabelecimento_id = v.estabelecimento_id and usuario_id = q.contratante_id for share;
  if not found then perform public.erro(403, 'sem_permissao'); end if;
  perform privado.validar_partes_pagamento(q.contratante_id, q.favorecido_profissional_id);

  if tg_table_name = 'pagamento_cotacao' then
    select * into strict cfg from privado.pagamento_configuracao where id and ativo;
    new.diaria_centavos := v.valor_centavos;
    new.taxa_bps := cfg.taxa_bps;
    new.pagador_taxa := cfg.pagador_taxa;
    new.taxa_centavos := (v.valor_centavos * cfg.taxa_bps + 5000) / 10000;
    new.valor_total_centavos := v.valor_centavos + case when cfg.pagador_taxa = 'casa' then new.taxa_centavos else 0 end;
    new.repasse_centavos := new.valor_total_centavos - new.taxa_centavos;
    new.congelada_em := privado.agora();
  else
    if new.cobranca_estado <> 'aguardando_pix' or new.pix_expira_em <= privado.agora()
       or not isfinite(new.pix_expira_em) or q.diaria_centavos <> v.valor_centavos then
      perform public.erro(403, 'sem_permissao');
    end if;
    new.posicao_id := p.id;
    new.favorecido_profissional_id := q.favorecido_profissional_id;
    new.turno_inicio_em := p.inicio_em;
    new.turno_fim_em := p.fim_em;
    new.criada_em := privado.agora();
  end if;
  return new;
end $$;

create function privado.proteger_historico_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'histórico de pagamento imutável' using errcode = '23514';
end $$;

create function privado.validar_mudanca_cobranca()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'cobrança permanente' using errcode = '23514'; end if;
  -- Só completar referências externas e avançar o estado.
  if (to_jsonb(new) - array['cobranca_estado','conta_emissora_id','provedor_cobranca_id','numero_fatura_provedor'])
     is distinct from (to_jsonb(old) - array['cobranca_estado','conta_emissora_id','provedor_cobranca_id','numero_fatura_provedor'])
     or (old.conta_emissora_id is not null and old.conta_emissora_id is distinct from new.conta_emissora_id)
     or (old.provedor_cobranca_id is not null and old.provedor_cobranca_id is distinct from new.provedor_cobranca_id)
     or (old.numero_fatura_provedor is not null and old.numero_fatura_provedor is distinct from new.numero_fatura_provedor)
     or not (new.cobranca_estado = old.cobranca_estado
       or (old.cobranca_estado = 'aguardando_pix' and new.cobranca_estado in
           ('recebida','expirada','falha_fechada_conciliacao','revisao_manual'))
       or (old.cobranca_estado in ('expirada','falha_fechada_conciliacao') and new.cobranca_estado = 'revisao_manual')
       or (old.cobranca_estado = 'falha_fechada_conciliacao' and new.cobranca_estado = 'recebida')) then
    raise exception 'mudança de cobrança inválida' using errcode = '23514';
  end if;
  return new;
end $$;

create function privado.validar_intencao_estorno()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  q privado.pagamento_cotacao;
begin
  if tg_op = 'INSERT' then
    select t.* into strict q from privado.pagamento_cobranca c
      join privado.pagamento_cotacao t on t.id = c.cotacao_id
      where c.id = new.cobranca_id and c.cobranca_estado = 'recebida';
    perform privado.validar_partes_pagamento(q.contratante_id, q.favorecido_profissional_id);
    -- Serializar a soma dos estornos concluídos, inclusive quando o anterior acabou
    -- entre a leitura da cotação e esta tentativa.
    perform 1 from privado.pagamento_cobranca where id = new.cobranca_id for no key update;
    if new.estado = 'registrada' and new.valor_centavos between 1 and q.valor_total_centavos -
        (select coalesce(sum(i.valor_centavos), 0) from privado.pagamento_intencao_estorno i
          where i.cobranca_id = new.cobranca_id and i.estado = 'concluida') then
      new.criada_em := privado.agora();
      return new;
    end if;
  elsif tg_op = 'UPDATE' and old.estado in ('registrada','desconhecida','pendente_autorizacao')
    and new.estado in ('desconhecida','pendente_autorizacao','recusada','concluida')
    and (to_jsonb(old) - 'estado') = (to_jsonb(new) - 'estado') then
    return new;
  end if;
  raise exception 'intenção inválida' using errcode = '23514';
end $$;

create function privado.registrar_mudanca_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_anterior text;
  v_novo text;
  v_cobranca uuid;
  v_intencao uuid;
begin
  if tg_table_name = 'pagamento_cobranca' then
    v_cobranca := new.id;
    v_anterior := old.cobranca_estado;
    v_novo := new.cobranca_estado;
  else
    v_cobranca := new.cobranca_id;
    v_intencao := new.id;
    v_anterior := old.estado;
    v_novo := new.estado;
  end if;
  if v_anterior is distinct from v_novo then
    insert into privado.pagamento_evento(cobranca_id, intencao_id, estado_anterior, estado_novo)
    values (v_cobranca, v_intencao, v_anterior, v_novo);
  end if;
  return null;
end $$;

create trigger pagamento_cotar before insert on privado.pagamento_cotacao
  for each row execute function privado.preparar_pagamento();
create trigger pagamento_cotar_proteger before update or delete on privado.pagamento_cotacao
  for each row execute function privado.proteger_historico_pagamento();
create trigger pagamento_cobrar before insert on privado.pagamento_cobranca
  for each row execute function privado.preparar_pagamento();
create trigger pagamento_cobrar_validar before update or delete on privado.pagamento_cobranca
  for each row execute function privado.validar_mudanca_cobranca();
create trigger pagamento_estorno_validar before insert or update or delete on privado.pagamento_intencao_estorno
  for each row execute function privado.validar_intencao_estorno();
create trigger pagamento_cobranca_evento after insert or update on privado.pagamento_cobranca
  for each row execute function privado.registrar_mudanca_pagamento();
create trigger pagamento_estorno_evento after insert or update on privado.pagamento_intencao_estorno
  for each row execute function privado.registrar_mudanca_pagamento();
create trigger pagamento_evento_proteger before update or delete on privado.pagamento_evento
  for each row execute function privado.proteger_historico_pagamento();

revoke all on function privado.validar_partes_pagamento(uuid,uuid), privado.preparar_pagamento(),
  privado.proteger_historico_pagamento(), privado.validar_mudanca_cobranca(),
  privado.validar_intencao_estorno(), privado.registrar_mudanca_pagamento()
from public, anon, authenticated, service_role;
