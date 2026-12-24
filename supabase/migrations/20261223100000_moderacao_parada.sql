-- Parada de verdade da moderação de fotos (decisão do JP, 21/12/2026).
--
-- Até aqui o pg_cron chamava a Edge Function moderar-midia a cada minuto, com ou sem foto na fila e com ou sem
-- provedor. Esta migração:
-- 1. cria a chave privado.moderacao_controle, que NASCE PARADA e só religa por decisão humana, depois de um teste;
-- 2. faz privado.disparar_moderar_midia (cron e gatilho) ler a chave e a fila antes de chamar a função;
-- 3. para sozinha: configuração inválida na hora, ou 3 falhas seguidas do provedor. Um aviso por parada;
-- 4. confere a chave na mesma transação que reserva a chamada: parada confirmada, nenhuma foto gasta mais reserva;
-- 5. conta o teste de provedor externo no teto mensal, porque ele consome a mesma cota.
--
-- Foto parada continua em_analise e na fila; nada é publicado sem aprovação. Sem agendamento novo.
--
-- Volta: reaplicar privado.disparar_moderar_midia de 20261107320000. A Edge Function nova depende das funções daqui:
-- volte a versão dela antes de remover qualquer uma.

select set_config('lock_timeout', '2s', true);

-- ── 1. A chave ────────────────────────────────────────────────────────────────

create table privado.moderacao_controle (
  unica           boolean primary key default true
                    constraint moderacao_controle_unica check (unica),
  parada          boolean not null default true,
  parada_motivo   text not null default 'estado_inicial'
                    constraint moderacao_controle_motivo check (parada_motivo in
                      ('estado_inicial', 'manual', 'configuracao_invalida', 'falhas_do_provedor')),
  parada_em       timestamptz not null default privado.agora(),
  falhas_seguidas integer not null default 0,
  teste_ok_em     timestamptz,
  teste_provedor  text
                    constraint moderacao_controle_teste_provedor check (teste_provedor in ('azure', 'openai', 'local')),
  religada_em     timestamptz,
  religada_motivo text
);

comment on table privado.moderacao_controle is
  'Chave da moderação de fotos, em linha única. Parada: o banco não chama moderar-midia e nenhuma foto gasta reserva. Só privado.religar_moderacao religa.';
comment on column privado.moderacao_controle.parada_motivo is 'Motivo da parada mais recente; continua gravado depois de religar.';
comment on column privado.moderacao_controle.falhas_seguidas is 'Falhas do provedor desde o último veredito. Na terceira, para.';
comment on column privado.moderacao_controle.teste_ok_em is
  'Último teste com sucesso do provedor configurado. Apagado por teste que falha, por nova parada e ao religar: cada teste vale para uma retomada.';
comment on column privado.moderacao_controle.teste_provedor is
  'Provedor do último teste com sucesso; continua gravado depois de religar. local só chega aqui onde a Edge Function o permite, nunca no Prod.';
comment on column privado.moderacao_controle.religada_motivo is 'Motivo escrito por quem religou. Sem dado pessoal (RN15).';

insert into privado.moderacao_controle default values;

alter table privado.moderacao_controle enable row level security;
revoke all on table privado.moderacao_controle from public, anon, authenticated, service_role;
grant select on table privado.moderacao_controle to service_role;

-- ── 2. Disparo: chave, depois fila, depois a chamada ──────────────────────────

create function privado.chamar_moderar_midia(p_corpo jsonb, p_limite_ms integer)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'moderar_midia_function_url' limit 1),
    nullif(current_setting('frila.moderar_midia_function_url', true), ''),
    (select replace(decrypted_secret, '/despachar', '/moderar-midia')
       from vault.decrypted_secrets where name = 'edge_function_url' limit 1),
    'http://127.0.0.1:54321/functions/v1/moderar-midia'
  );
  v_secret text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'agendador_secret' limit 1),
    nullif(current_setting('frila.agendador_secret', true), '')
  );
  v_req_id bigint;
begin
  if v_secret is null or v_secret = '' then
    raise warning 'frila.agendador_secret ausente: a moderação de mídia não foi disparada';
    return null;
  end if;

  begin
    v_req_id := net.http_post(
      url     => v_url,
      headers => jsonb_build_object(
        'Content-Type',       'application/json',
        'Authorization',      'Bearer ' || v_secret,
        'x-agendador-secret', v_secret
      ),
      body    => p_corpo,
      timeout_milliseconds => p_limite_ms
    );
  exception when others then
    v_req_id := null;
  end;

  return v_req_id;
end $$;

comment on function privado.chamar_moderar_midia(jsonb, integer) is
  'Chamada HTTP à Edge Function moderar-midia com o segredo do agendador. Não confere a chave: use disparar_moderar_midia ou testar_moderacao.';
revoke execute on function privado.chamar_moderar_midia(jsonb, integer) from public, anon, authenticated;

create or replace function privado.disparar_moderar_midia()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_parada boolean;
begin
  -- Falha fechada: sem conseguir ler a chave ou a fila, não chama. O erro também não pode abortar quem enfileirou.
  begin
    select c.parada into v_parada from privado.moderacao_controle c where c.unica;
    if v_parada is distinct from false then
      return null;
    end if;

    -- clock_timestamp(), e não now(): o pgmq grava vt com o relógio corrente, e now() é o começo da transação. Com
    -- now(), a foto recém-enfileirada pareceria invisível para o próprio gatilho.
    if not exists (select 1 from pgmq.q_moderacao_midia q where q.vt <= clock_timestamp()) then
      return null;
    end if;
  exception when others then
    raise warning 'moderacao: chave ou fila ilegível (%), a função não foi chamada', sqlstate;
    return null;
  end;

  return privado.chamar_moderar_midia(jsonb_build_object('origem', 'enfileirado'), 5000);
end $$;

comment on function privado.disparar_moderar_midia() is
  'Dispara a Edge Function moderar-midia via pg_net, só com a moderação ligada e com mensagem visível na fila. Nunca aborta a transação chamadora.';
revoke execute on function privado.disparar_moderar_midia() from public, anon, authenticated;
grant  execute on function privado.disparar_moderar_midia() to service_role;

-- ── 3. Parada, falha e sucesso ────────────────────────────────────────────────

-- Devolve true só para quem fez a passagem de ligada para parada: a trava da linha garante um aviso por parada.
create function privado.parar_moderacao(p_motivo text default 'manual')
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_motivo is null or p_motivo not in ('manual', 'configuracao_invalida', 'falhas_do_provedor') then
    raise exception 'motivo_invalido' using errcode = '22023';
  end if;

  update privado.moderacao_controle
     set parada = true, parada_motivo = p_motivo, parada_em = privado.agora(), teste_ok_em = null
   where unica and not parada;
  if not found then
    return false;
  end if;

  -- O e-mail sai na mesma transação da parada. Se ele falhar, a parada vale assim mesmo.
  if p_motivo <> 'manual' then
    begin
      perform privado.emitir_alerta('moderacao_parada_' || p_motivo, 1::numeric);
    exception when others then
      raise warning 'moderacao: parada gravada, mas o aviso não foi enfileirado (%)', sqlstate;
    end;
  end if;
  return true;
end $$;

comment on function privado.parar_moderacao(text) is
  'Para a moderação de fotos. Devolve true só na passagem de ligada para parada; parada automática enfileira um e-mail à equipe. Só o service_role executa.';

create function privado.registrar_falha_moderacao()
returns table (parada boolean, avisar boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_falhas integer;
begin
  update privado.moderacao_controle c
     set falhas_seguidas = c.falhas_seguidas + 1
   where c.unica and not c.parada
  returning c.falhas_seguidas into v_falhas;

  if v_falhas is null then          -- já estava parada
    return query select true, false;
  elsif v_falhas >= 3 then
    return query select true, privado.parar_moderacao('falhas_do_provedor');
  else
    return query select false, false;
  end if;
end $$;

comment on function privado.registrar_falha_moderacao() is
  'Conta uma falha do provedor de moderação e para na terceira seguida. Devolve se está parada e se esta chamada deve avisar. Só o service_role executa.';

create function privado.registrar_sucesso_moderacao()
returns void
language sql
security definer
set search_path = ''
as $$
  update privado.moderacao_controle set falhas_seguidas = 0
   where unica and not parada and falhas_seguidas <> 0
$$;

comment on function privado.registrar_sucesso_moderacao() is
  'Veredito do provedor, aprovando ou recusando, zera as falhas seguidas. Não religa. Só o service_role executa.';

-- ── 4. Reserva só com a moderação ligada ──────────────────────────────────────

-- O FOR SHARE segura a chave até o fim da reserva: uma parada simultânea espera, ou já é vista aqui.
create function privado.reservar_chamada_se_ligada(
  p_midia_id          uuid,
  p_provedor          text,
  p_mes               text,
  p_teto_mensal       integer,
  p_maximo_por_foto   integer,
  p_limiar_percentual integer
)
returns table (resultado text, consumo_mes integer, avisar_cota boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_parada boolean;
begin
  select c.parada into v_parada from privado.moderacao_controle c where c.unica for share;
  if v_parada is distinct from false then
    return query select 'parada'::text, 0, false;
    return;
  end if;
  return query
    select r.resultado, r.consumo_mes, r.avisar_cota
      from privado.reservar_chamada_moderacao(
             p_midia_id, p_provedor, p_mes, p_teto_mensal, p_maximo_por_foto, p_limiar_percentual) r;
end $$;

comment on function privado.reservar_chamada_se_ligada(uuid, text, text, integer, integer, integer) is
  'privado.reservar_chamada_moderacao, mas devolve "parada" sem reservar quando a moderação está parada. Só o service_role executa.';

-- ── 5. Teste do provedor e retomada ───────────────────────────────────────────

alter table privado.moderacao_chamada alter column midia_id drop not null;
comment on column privado.moderacao_chamada.midia_id is
  'Foto analisada. Nulo: teste do provedor com imagem sintética, que gasta a cota do mês mas não a de nenhuma foto.';

create function privado.testar_moderacao()
returns bigint
language sql
security definer
set search_path = ''
as $$
  select privado.chamar_moderar_midia(jsonb_build_object('acao', 'testar'), 30000)
$$;

comment on function privado.testar_moderacao() is
  'Pede à Edge Function um teste do provedor configurado com imagem sintética, mesmo com a moderação parada. O resultado aparece em privado.moderacao_controle.teste_ok_em. Só o service_role executa.';

create function privado.reservar_teste_moderacao(p_provedor text, p_mes text, p_teto_mensal integer)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_provedor is null or p_mes is null or p_teto_mensal is null then
    raise exception 'parametro_nulo' using errcode = '22004';
  end if;

  -- A mesma trava das reservas de foto: o teste não fura o teto do mês.
  perform pg_advisory_xact_lock(hashtext('moderacao_chamada'));
  if (select count(*) from privado.moderacao_chamada
       where mes = p_mes and provedor = p_provedor) >= p_teto_mensal then
    return false;
  end if;
  insert into privado.moderacao_chamada (midia_id, provedor, mes) values (null, p_provedor, p_mes);
  return true;
end $$;

comment on function privado.reservar_teste_moderacao(text, text, integer) is
  'Reserva no teto mensal a chamada de um teste do provedor. Devolve false com o teto esgotado. Só o service_role executa.';

create function privado.registrar_teste_moderacao(p_provedor text, p_sucesso boolean)
returns void
language sql
security definer
set search_path = ''
as $$
  update privado.moderacao_controle
     set teste_ok_em    = case when p_sucesso then privado.agora() end,
         teste_provedor = case when p_sucesso then p_provedor else teste_provedor end
   where unica
$$;

comment on function privado.registrar_teste_moderacao(text, boolean) is
  'Grava o resultado do teste do provedor e qual foi. Sucesso libera a retomada; falha apaga o teste anterior. Quem barra o provedor local fora de onde ele é permitido é a Edge Function (exigirProvedorReal). Só o service_role executa.';

create function privado.religar_moderacao(p_motivo text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_controle privado.moderacao_controle%rowtype;
begin
  if p_motivo is null or length(btrim(p_motivo)) not between 5 and 200 then
    raise exception 'motivo_obrigatorio' using errcode = '22023', hint = 'De 5 a 200 caracteres, sem dado pessoal.';
  end if;

  select * into v_controle from privado.moderacao_controle where unica for update;
  if not found then
    raise exception 'moderacao_sem_controle' using errcode = '55000';
  end if;
  if not v_controle.parada then
    raise exception 'moderacao_ja_ligada' using errcode = '55000';
  end if;
  if v_controle.teste_ok_em is null
     or v_controle.teste_ok_em < privado.agora() - interval '15 minutes' then
    raise exception 'teste_ausente_ou_vencido' using errcode = '55000',
      hint = 'Rode select privado.testar_moderacao() e confira teste_ok_em em privado.moderacao_controle.';
  end if;

  update privado.moderacao_controle
     set parada = false, falhas_seguidas = 0, teste_ok_em = null,
         religada_em = privado.agora(), religada_motivo = btrim(p_motivo)
   where unica;

  -- O teto de 1 e-mail por hora não pode calar a próxima parada, que é outra.
  delete from privado.alerta_emitido
   where codigo in ('moderacao_parada_configuracao_invalida', 'moderacao_parada_falhas_do_provedor');
end $$;

comment on function privado.religar_moderacao(text) is
  'Religa a moderação de fotos por decisão humana, com motivo e data gravados. Recusa sem teste do provedor configurado com sucesso nos últimos 15 minutos. Nada no sistema a chama sozinho. Só o service_role executa.';

revoke execute on function
  privado.parar_moderacao(text),
  privado.registrar_falha_moderacao(),
  privado.registrar_sucesso_moderacao(),
  privado.reservar_chamada_se_ligada(uuid, text, text, integer, integer, integer),
  privado.testar_moderacao(),
  privado.reservar_teste_moderacao(text, text, integer),
  privado.registrar_teste_moderacao(text, boolean),
  privado.religar_moderacao(text)
from public, anon, authenticated;
grant execute on function
  privado.parar_moderacao(text),
  privado.registrar_falha_moderacao(),
  privado.registrar_sucesso_moderacao(),
  privado.reservar_chamada_se_ligada(uuid, text, text, integer, integer, integer),
  privado.testar_moderacao(),
  privado.reservar_teste_moderacao(text, text, integer),
  privado.registrar_teste_moderacao(text, boolean),
  privado.religar_moderacao(text)
to service_role;
