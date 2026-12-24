-- A marca de sessão confirmada passa a guardar o próprio prazo e deixa de depender do registro do aparelho.
--
-- Antes: privado.sessao_tem_dispositivo_verificado lia o prazo e a revogação na linha do aparelho. Sem essa linha
-- (FK `on delete set null`), a marca valia como a de quem não pediu para lembrar o aparelho. Por isso a limpeza diária
-- (20261219234000) mantinha o aparelho vencido enquanto houvesse sessão aberta ligada a ele.
--
-- Agora: privado.sessoes_verificadas.vale_ate diz até quando a marca vale. Nulo = sem prazo, só para a marca que não
-- nasceu de um aparelho (código sem lembrar o aparelho, Apple ou Google). O CHECK impede a marca ligada a um aparelho
-- sem prazo. Vencer, revogar ou apagar o aparelho não muda o que cada sessão pode fazer hoje: a marca vale até o
-- vencimento ou a revogação do aparelho, o que vier primeiro.
--
-- Volta, tudo numa transação só: apagar as marcas com vale_ate vencido e dispositivo_id nulo (a regra antiga as leria
-- como marca sem prazo), recriar as quatro funções como estavam (20261124235000 e 20261219234000), derrubar o gatilho e
-- a função privado.levar_prazo_do_aparelho_a_marca e, por último, a coluna.

select set_config('lock_timeout', '2s', true);

-- ── 1. O prazo na marca ───────────────────────────────────────────────────────

-- Num bloco só: a trava do aparelho vem antes da trava da marca, na mesma ordem das funções, e ninguém revoga nem
-- grava marca no meio da cópia do prazo.
do $$
begin
  lock table privado.dispositivos_confiaveis in share row exclusive mode;

  alter table privado.sessoes_verificadas add column vale_ate timestamptz null;

  update privado.sessoes_verificadas sv
     set vale_ate = least(d.expira_em, d.revogado_em)
    from privado.dispositivos_confiaveis d
   where d.id = sv.dispositivo_id;

  alter table privado.sessoes_verificadas
    add constraint sessoes_verificadas_aparelho_tem_prazo check (dispositivo_id is null or vale_ate is not null);
end $$;

-- A FK e o gatilho procuram a marca pelo aparelho.
create index sessoes_verificadas_dispositivo_idx
  on privado.sessoes_verificadas (dispositivo_id) where dispositivo_id is not null;

comment on column privado.sessoes_verificadas.vale_ate is
  'Até quando a marca vale: o vencimento ou a revogação do aparelho, o que vier primeiro. Nulo = sem prazo, só na marca que não nasceu de um aparelho. Continua valendo depois que o registro do aparelho é apagado.';

-- ── 2. Mudou o prazo do aparelho, muda o da marca ─────────────────────────────

create function privado.levar_prazo_do_aparelho_a_marca()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update privado.sessoes_verificadas
     set vale_ate = least(new.expira_em, new.revogado_em)
   where dispositivo_id = new.id;
  return null;
end $$;

comment on function privado.levar_prazo_do_aparelho_a_marca() is
  'Gatilho de privado.dispositivos_confiaveis: vencimento ou revogação do aparelho vai para vale_ate das marcas de sessão ligadas a ele.';
revoke all on function privado.levar_prazo_do_aparelho_a_marca() from public, anon, authenticated;

create trigger levar_prazo_do_aparelho_a_marca
  after update of expira_em, revogado_em on privado.dispositivos_confiaveis
  for each row
  when (old.expira_em is distinct from new.expira_em or old.revogado_em is distinct from new.revogado_em)
  execute function privado.levar_prazo_do_aparelho_a_marca();

-- ── 3. Quem lê a marca não lê mais o aparelho ─────────────────────────────────

create or replace function privado.sessao_tem_dispositivo_verificado(
  p_session_id uuid,
  p_usuario_id uuid
)
returns boolean
language sql
stable
security definer set search_path = ''
as $$
  select
    privado.eh_conta_demonstracao_auth(p_usuario_id)
    or privado.sessao_eh_pre_corte(p_session_id, p_usuario_id)
    or (
      p_session_id is not null
      and exists (
        select 1
          from privado.sessoes_verificadas sv
         where sv.session_id = p_session_id
           and sv.usuario_id = p_usuario_id
           and (sv.vale_ate is null or sv.vale_ate > privado.agora())
      )
    )
$$;

-- ── 4. Quem grava a marca grava o prazo ───────────────────────────────────────

create or replace function privado.validar_e_marcar_dispositivo(
  p_usuario_id uuid,
  p_session_id uuid,
  p_token_hash text
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_agora      timestamptz := privado.agora();
  v_disp       privado.dispositivos_confiaveis%rowtype;
  v_precisa    boolean;
begin
  if p_token_hash is null or btrim(p_token_hash) = '' then
    return jsonb_build_object('valido', false);
  end if;

  select *
    into v_disp
    from privado.dispositivos_confiaveis d
   where d.token_hash = p_token_hash
     and d.usuario_id = p_usuario_id
     and d.revogado_em is null
     and d.expira_em > v_agora
   for update;

  if not found then
    return jsonb_build_object('valido', false);
  end if;

  update privado.dispositivos_confiaveis
     set ultimo_uso_em = v_agora
   where id = v_disp.id;

  if p_session_id is not null then
    insert into privado.sessoes_verificadas (session_id, usuario_id, dispositivo_id, verificada_em, vale_ate)
    values (p_session_id, p_usuario_id, v_disp.id, v_agora, v_disp.expira_em)
    on conflict (session_id) do update
       set dispositivo_id = excluded.dispositivo_id,
           verificada_em  = excluded.verificada_em,
           vale_ate       = excluded.vale_ate;
  end if;

  v_precisa := privado.usuario_precisa_definir_senha(p_usuario_id, p_session_id);

  return jsonb_build_object(
    'valido',                true,
    'dispositivo_id',        v_disp.id,
    'expira_em',             v_disp.expira_em,
    'precisa_definir_senha', v_precisa
  );
end $$;

create or replace function privado.concluir_desafio_e_registrar_sessao(
  p_desafio_id            uuid,
  p_usuario_id            uuid,
  p_session_id            uuid,
  p_plataforma            text,
  p_token_hash            text default null,
  p_marcar_senha_pendente text default null
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_agora      timestamptz := privado.agora();
  v_disp_id    uuid := null;
  v_expira     timestamptz := null;
  v_consumido  uuid;
  v_precisa    boolean;
begin
  if p_desafio_id is not null then
    update privado.desafios_dispositivo
       set usado_em = v_agora
     where id = p_desafio_id
       and usuario_id = p_usuario_id
       and usado_em is null
       and expira_em > v_agora
    returning id into v_consumido;

    if v_consumido is null then
      return jsonb_build_object('ok', false, 'motivo', 'desafio_ja_usado');
    end if;
  end if;

  if p_marcar_senha_pendente in ('cadastro', 'recuperacao') then
    insert into privado.contas_senha_pendente (usuario_id, motivo, criado_em)
    values (p_usuario_id, p_marcar_senha_pendente, v_agora)
    on conflict (usuario_id) do update
       set motivo    = excluded.motivo,
           criado_em = excluded.criado_em;
  end if;

  if p_token_hash is not null and btrim(p_token_hash) <> '' then
    v_expira := v_agora + interval '30 days';
    insert into privado.dispositivos_confiaveis (
      usuario_id, token_hash, plataforma, criado_em, expira_em, ultimo_uso_em
    )
    values (
      p_usuario_id, p_token_hash, p_plataforma, v_agora, v_expira, v_agora
    )
    returning id into v_disp_id;
  end if;

  if p_session_id is not null then
    -- Sem lembrar o aparelho, v_expira é nulo: a marca vale enquanto a sessão existir.
    insert into privado.sessoes_verificadas (session_id, usuario_id, dispositivo_id, verificada_em, vale_ate)
    values (p_session_id, p_usuario_id, v_disp_id, v_agora, v_expira)
    on conflict (session_id) do update
       set dispositivo_id = excluded.dispositivo_id,
           verificada_em  = excluded.verificada_em,
           vale_ate       = excluded.vale_ate;
  end if;

  v_precisa := privado.usuario_precisa_definir_senha(p_usuario_id, p_session_id);

  return jsonb_build_object(
    'ok',                    true,
    'dispositivo_id',        v_disp_id,
    'dispositivo_expira_em', v_expira,
    'precisa_definir_senha', v_precisa
  );
end $$;

-- ── 5. A limpeza diária, sem a exceção da sessão aberta ───────────────────────

create or replace function privado.apagar_registros_de_aparelho_vencidos(p_limite integer default 500)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_corte     timestamptz := privado.agora() - interval '30 days';
  v_lim       integer := least(greatest(coalesce(p_limite, 500), 1), 5000);
  v_aparelhos integer;
  v_pedidos   integer;
begin
  -- `least` ignora o nulo: sem revogação, vale o vencimento. A marca da sessão fica, com o prazo dela (vale_ate).
  with alvo as (
    select d.id
      from privado.dispositivos_confiaveis d
     where least(d.expira_em, d.revogado_em) <= v_corte
     order by least(d.expira_em, d.revogado_em)
     limit v_lim
       for update skip locked
  )
  delete from privado.dispositivos_confiaveis d using alvo a where d.id = a.id;
  get diagnostics v_aparelhos = row_count;

  with alvo as (
    select p.id
      from privado.desafios_dispositivo p
     where least(p.expira_em, p.usado_em) <= v_corte
     order by least(p.expira_em, p.usado_em)
     limit v_lim
       for update skip locked
  )
  delete from privado.desafios_dispositivo p using alvo a where p.id = a.id;
  get diagnostics v_pedidos = row_count;

  -- Só contagens: o pg_cron guarda "1 row", então o registro da rodada é esta linha no log do Postgres.
  raise log 'apagar_registros_de_aparelho_vencidos: dispositivos_apagados=% desafios_apagados=%', v_aparelhos, v_pedidos;

  return jsonb_build_object('dispositivos_apagados', v_aparelhos, 'desafios_apagados', v_pedidos);
end $$;

comment on function privado.apagar_registros_de_aparelho_vencidos(integer) is
  'Retenção (LGPD, ok do Cauê em 19/12/2026): apaga o aparelho confiável 30 dias depois de vencer ou de ser revogado, o que vier primeiro, com ou sem sessão aberta, e o pedido de confirmação 30 dias depois de vencer ou de ser usado. A marca da sessão não muda: o prazo dela está em sessoes_verificadas.vale_ate. Lote de 500 por tabela (teto 5000), diária no pg_cron. Devolve e registra no log só contagens.';
comment on table privado.dispositivos_confiaveis is
  'Aparelhos lembrados na entrada (hash do token, plataforma e datas). Retenção: apagado 30 dias depois de vencer ou de ser revogado, o que vier primeiro (privado.apagar_registros_de_aparelho_vencidos, diária), mesmo com sessão aberta.';
