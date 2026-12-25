-- Nada se perde: a cópia que falha não deixa o original se apagar. E entram na guarda a foto e os convites da casa e o evento.
--
-- Parecer do Jurídico de 24/12/2026 (pedido 36). O texto continua saindo do app no prazo de sempre, para todos. O que muda:
--   Se a cópia falha, ou não dá para saber se há um caso, o original vai para privado.guarda_pendente, que ninguém lê. A rotina do
--   dia seguinte tenta de novo e só então decide: guarda, ou apaga. A equipe é avisada, e as outras peças seguem.
--   Na exclusão da conta, a pessoa não espera: a conta fecha na hora, e o que ficou pendente já não aparece no app.
--   Se nem a pendência se grava, nada se apaga: na rotina, o passo volta no dia seguinte; na exclusão, só quando a peça está ligada
--   a um caso ou a uma ordem (pedido 38), a exclusão inteira volta atrás. Quem avisa a equipe é a Edge Function excluir-conta, por
--   fora do banco. Depois de 24 horas, a equipe conclui: supabase/operacao/concluir-exclusao-que-nao-se-concluiu.md.
--   Entram: a foto e os convites da casa com CPF que tem um caso aberto, e o nome e o local do evento com uma vaga no caso.
-- E quem tem relação com o caso não lê a guarda dele, não diz de que vaga a denúncia trata, não marca nem encerra a ordem, e não o vê
-- na lista nem na conferência (privado.tem_relacao_com_a_denuncia).
-- A conferência semanal conta as pendências com mais de 3 dias e avisa. Nenhuma se apaga sozinha.
-- Volta: supabase/operacao/voltar-guarda-nada-se-perde.sql. Recusa enquanto houver pendência.

select set_config('lock_timeout', '2s', true);

-- ── 1. A pendência ────────────────────────────────────────────────────────────

create table privado.guarda_pendente (
  id             bigint generated always as identity primary key,
  origem         text not null,
  origem_id      uuid not null,
  vaga_id        uuid,
  dados          jsonb not null,
  nunca_antes_de timestamptz not null,
  criada_em      timestamptz not null default privado.agora(),
  tentativas     integer not null default 0,
  apagando       boolean not null default false
);
comment on table privado.guarda_pendente is
  'O texto que saiu do app sem que a cópia para a guarda da apuração desse certo. Ninguém lê. privado.concluir_guarda_pendente tenta de novo todo dia: guarda, se há caso ou ordem, ou apaga.';
comment on column privado.guarda_pendente.apagando is 'A chamada que já devia ter sido apagada e só espera esta pendência. As listas do app não a mostram.';
create index guarda_pendente_peca on privado.guarda_pendente (origem, origem_id);
alter table privado.guarda_pendente enable row level security;
revoke all on table privado.guarda_pendente from public, anon, authenticated, service_role;

alter table privado.guarda_da_apuracao drop constraint guarda_da_apuracao_origem_check;
alter table privado.guarda_da_apuracao add constraint guarda_da_apuracao_origem_check
  check (origem in ('vaga', 'evento', 'chamada', 'ocorrencia', 'estabelecimento', 'convite', 'nome', 'email', 'foto'));

-- ── 2. O que está ligado a quê, com o evento, o convite e a foto da casa ──────

create or replace function privado.casos_que_prendem(p_origem text, p_id uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  with vagas as (
    select v.id, v.estabelecimento_id, v.publicado_em, v.fim_em from public.vaga v
     where (p_origem = 'vaga' and v.id = p_id)
        -- O evento está no caso quando uma das vagas dele está.
        or (p_origem = 'evento' and v.id in (select unnest(e.vagas) from public.evento e where e.id = p_id))
  ), casa as (
    select p_id as id where p_origem = 'estabelecimento'
    -- O convite e a foto são dados da casa com CPF. A foto que o dono só trocou, com a casa em uso, não entra.
    union all
    select e.id from privado.convite_membro c join public.estabelecimento e on e.id = c.estabelecimento_id
     where p_origem = 'convite' and c.id = p_id and (e.anonimizado_em is not null or e.documento ~ '^[0-9]{11}$')
    union all
    select e.id from privado.midia m join public.estabelecimento e on e.id = m.estabelecimento_id
     where p_origem = 'foto' and m.id = p_id and e.anonimizado_em is not null
  )
  select coalesce(array_agg(distinct a.prende order by a.prende), '{}')
    from privado.casos_em_apuracao() a
    join public.ocorrencia o on o.id = a.caso
   where (p_origem = 'ocorrencia' and o.id = p_id)
      -- A chamada denunciada, ou a que levou a pessoa ao turno denunciado.
      or (p_origem = 'chamada'
          and (o.chamada_id = p_id
               or exists (select 1 from public.chamada c join public.posicao p on p.vaga_id = c.vaga_id and p.profissional_id = c.profissional_id
                                     left join public.turno t on t.posicao_id = p.id
                           where c.id = p_id and (t.id = o.turno_id or p.id = o.posicao_id))
               -- Ou, na denúncia da casa sem dizer a vaga, a que ela fez a quem denunciou.
               or (o.turno_id is null and o.chamada_id is null and o.posicao_id is null
                   and exists (select 1 from public.chamada c join public.profissional r on r.id = c.profissional_id
                                where c.id = p_id and c.estabelecimento_id = o.estabelecimento_id and r.usuario_id = o.autor_id
                                  and c.vaga_id = coalesce((select d.vaga_id from privado.denuncia_vaga d where d.denuncia_id = o.id), c.vaga_id)))))
      or exists (
        select 1 from casa k
         where o.estabelecimento_id = k.id
            or exists (select 1 from public.turno t join public.posicao p on p.id = t.posicao_id join public.vaga v on v.id = p.vaga_id
                        where t.id = o.turno_id and v.estabelecimento_id = k.id)
            or exists (select 1 from public.chamada c where c.id = o.chamada_id and c.estabelecimento_id = k.id))
      or exists (
        select 1 from vagas v
         where exists (select 1 from public.turno t join public.posicao p on p.id = t.posicao_id where t.id = o.turno_id and p.vaga_id = v.id)
            or exists (select 1 from public.posicao p where p.id = o.posicao_id and p.vaga_id = v.id)
            or exists (select 1 from public.chamada c where c.id = o.chamada_id and c.vaga_id = v.id)
            or exists (select 1 from privado.vaga_ocultada x where x.ocorrencia_id = o.id and x.vaga_id = v.id)
            or exists (select 1 from privado.texto_da_vaga_ocultado x where x.ocorrencia_id = o.id and x.vaga_id = v.id)
            -- A denúncia da casa, sem turno nem chamada, não diz a vaga. Dita pela triagem, vale só ela. Antes disso, valem as que
            -- estavam no ar na hora da denúncia e as que ligam a casa a quem denunciou: candidatura, turno ou chamada direta.
            or (o.estabelecimento_id = v.estabelecimento_id and o.turno_id is null and o.chamada_id is null and o.posicao_id is null
                and case when exists (select 1 from privado.denuncia_vaga d where d.denuncia_id = o.id)
                         then exists (select 1 from privado.denuncia_vaga d where d.denuncia_id = o.id and d.vaga_id = v.id)
                         else o.criada_em between v.publicado_em and v.fim_em
                              or exists (select 1 from public.profissional r where r.usuario_id = o.autor_id
                                            and (exists (select 1 from public.posicao p where p.vaga_id = v.id and p.profissional_id = r.id)
                                                 or exists (select 1 from public.candidatura c join public.posicao p on p.id = c.posicao_id where p.vaga_id = v.id and c.profissional_id = r.id)
                                                 or exists (select 1 from public.chamada c where c.vaga_id = v.id and c.profissional_id = r.id))) end))
$$;

-- O evento vai com a peça "vaga" do ofício, e o convite, com a peça "estabelecimento".
create or replace function privado.ordens_que_prendem(p_origem text, p_id uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  with alvo(tipo, id) as (
    select p_origem, p_id
    union all select x.tipo, x.id from public.vaga v, lateral (values ('conta', v.publicado_por), ('estabelecimento', v.estabelecimento_id)) x(tipo, id)
               where p_origem = 'vaga' and v.id = p_id
    union all select x.tipo, x.id from public.chamada c,
                     lateral (values ('conta', c.criada_por), ('conta', (select r.usuario_id from public.profissional r where r.id = c.profissional_id)),
                                     ('estabelecimento', c.estabelecimento_id), ('vaga', c.vaga_id)) x(tipo, id)
               where p_origem = 'chamada' and c.id = p_id
    union all select x.tipo, x.id from public.ocorrencia o,
                     lateral (values ('conta', o.autor_id), ('conta', o.usuario_id), ('estabelecimento', o.estabelecimento_id), ('chamada', o.chamada_id)) x(tipo, id)
               where p_origem = 'ocorrencia' and o.id = p_id
    union all select 'conta', v.publicado_por from public.vaga v where p_origem = 'estabelecimento' and v.estabelecimento_id = p_id
    union all select 'conta', p_id where p_origem in ('nome', 'email')
    union all select case when m.estabelecimento_id is null then 'conta' else 'estabelecimento' end, coalesce(m.estabelecimento_id, m.dono_usuario_id)
                from privado.midia m where p_origem = 'foto' and m.id = p_id
    union all select x.tipo, x.id from public.evento e, lateral (select 'estabelecimento', e.estabelecimento_id
                                                                   union all select y.tipo, y.id from public.vaga v, lateral (values ('vaga', v.id), ('conta', v.publicado_por)) y(tipo, id) where v.id = any (e.vagas)) x(tipo, id)
               where p_origem = 'evento' and e.id = p_id
    union all select x.tipo, x.id from privado.convite_membro c, lateral (select 'estabelecimento', c.estabelecimento_id
                                                                            union all select 'conta', v.publicado_por from public.vaga v where v.estabelecimento_id = c.estabelecimento_id) x(tipo, id)
               where p_origem = 'convite' and c.id = p_id
  )
  select coalesce(array_agg(distinct m.id order by m.id), '{}')
    from privado.ordem_de_autoridade m join alvo a on a.tipo = m.alvo and a.id = m.alvo_id
   where case p_origem when 'evento' then 'vaga' when 'convite' then 'estabelecimento' else p_origem end = any (m.pecas)
     and m.encerrada_em is null and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
$$;

-- ── 3. Guardar uma peça ───────────────────────────────────────────────────────

-- Falso: nada a prende. Um erro sobe para quem chama.
create function privado.guardar_peca(p_origem text, p_id uuid, p_vaga uuid, p_dados jsonb, p_nunca_antes_de timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_casos  uuid[] := privado.casos_que_prendem(p_origem, p_id);
  v_ordens uuid[] := privado.ordens_que_prendem(p_origem, p_id);
begin
  if cardinality(v_casos) + cardinality(v_ordens) = 0 then
    return false;
  end if;
  insert into privado.guarda_da_apuracao as g (origem, origem_id, vaga_id, dados, casos, ordens, nunca_antes_de)
  values (p_origem, p_id, p_vaga, p_dados, v_casos, v_ordens, p_nunca_antes_de)
  on conflict (origem, origem_id) do update
    set dados = excluded.dados || g.dados,
        casos = array(select distinct x from unnest(g.casos || excluded.casos) x),
        ordens = array(select distinct x from unnest(g.ordens || excluded.ordens) x),
        nunca_antes_de = greatest(g.nunca_antes_de, excluded.nunca_antes_de);
  return true;
end $$;

create function privado.avisar_guarda_nao_gravada(p_origem text, p_sqlstate text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.registrar_falha_execucao('guarda_da_apuracao', 'guarda_nao_gravada', jsonb_build_object('origem', p_origem, 'sqlstate', p_sqlstate));
exception when others then
  null;
end $$;

create or replace function privado.guardar_se_em_apuracao()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_origem   text := tg_argv[0];
  v_velho    jsonb := to_jsonb(old);
  v_novo     jsonb := case when tg_op = 'DELETE' then '{}'::jsonb else to_jsonb(new) end;
  v_exclusao boolean := coalesce(current_setting('frila.exclusao_de_conta', true), 'off') = 'on';
  v_vaga     uuid := case v_origem when 'vaga' then old.id when 'chamada' then (v_velho ->> 'vaga_id')::uuid end;
  -- Na exclusão da conta o texto sai na hora, e os 15 dias ainda vão correr. Nas rotinas, já correram.
  v_ate      timestamptz := privado.agora() + case when v_exclusao then interval '15 days' else interval '0' end;
  v_dados    jsonb;
  v_ligada   boolean;
  v_consultou boolean;
begin
  -- A chamada cujo recado ainda está pendente não se apaga: sem ela, não dá mais para saber de que caso o recado é.
  if tg_op = 'DELETE' and pg_trigger_depth() = 1 then
    update privado.guarda_pendente x set apagando = true where x.origem = v_origem and x.origem_id = old.id;
    if found then
      return null;
    end if;
  end if;

  -- Só os campos citados no gatilho, e só os que mudaram e tinham algo que não fosse a marca de "removido".
  select jsonb_object_agg(c, v_velho -> c) into v_dados
    from unnest(tg_argv[1:]) c
   where v_velho -> c is distinct from v_novo -> c and v_velho ->> c is not null
     and v_velho ->> c not in ('[removido por exclusão de conta]', 'Expurgado (LGPD)');
  if v_dados is not null and coalesce(current_setting('privado.guarda_ja_pendente', true), '') <> old.id::text then
    begin
      perform privado.guardar_peca(v_origem, old.id, v_vaga, v_dados, v_ate);
    exception when others then
      perform privado.avisar_guarda_nao_gravada(v_origem, sqlstate);
      if tg_op = 'DELETE' and (v_origem = 'convite' or pg_trigger_depth() > 1) then
        -- Apagar pode esperar: a linha fica, e a rotina volta amanhã. Num apagamento em cascata, quem para é o passo inteiro.
        if pg_trigger_depth() > 1 then
          raise;
        end if;
        return null;
      end if;
      begin
        insert into privado.guarda_pendente (origem, origem_id, vaga_id, dados, nunca_antes_de, apagando) values (v_origem, old.id, v_vaga, v_dados, v_ate, tg_op = 'DELETE');
      exception when others then
        -- Nem a pendência se grava. A rotina para aqui, sem apagar. O nome e o e-mail só saem na exclusão da conta.
        if not v_exclusao and v_origem not in ('nome', 'email') then
          raise;
        end if;
        -- Na exclusão, só a peça ligada a um caso ou a uma ordem a segura. Se a consulta responde "não está ligada", a exclusão
        -- segue. Se a consulta FALHA (não dá para saber), conta como ligada: a pessoa tenta de novo, e o texto apagado não volta.
        -- Cada tentativa consulta de novo; nada fica gravado como "ligada" na conta.
        begin
          v_ligada := cardinality(privado.casos_que_prendem(v_origem, old.id)) + cardinality(privado.ordens_que_prendem(v_origem, old.id)) > 0;
          v_consultou := true;
        exception when others then
          v_ligada := true;
          v_consultou := false;
        end;
        if v_ligada then
          -- A excluir-conta reconhece o ZG001, avisa a equipe e responde à pessoa como em qualquer outra falha. O hint diz se a
          -- ligação foi conferida ou não, só para o aviso interno; não muda a resposta ao app.
          raise exception 'guarda_nao_gravada' using errcode = 'ZG001', detail = v_origem,
            hint = case when v_consultou then 'ligacao_verificada' else 'ligacao_nao_verificada' end;
        end if;
        return case when tg_op = 'DELETE' then old else null end;
      end;
      if tg_op = 'DELETE' then
        -- O recado sai do app agora; a chamada, sem ele, espera a pendência acabar.
        perform set_config('privado.guarda_ja_pendente', old.id::text, true);
        update public.chamada set recado = null where id = old.id;
        perform set_config('privado.guarda_ja_pendente', '', true);
        return null;
      end if;
    end;
  end if;
  -- Antes de apagar, devolver nulo cancelaria o apagamento.
  return case when tg_op = 'DELETE' then old else null end;
end $$;

-- Sem a condição do recado: a chamada que espera uma pendência já está sem ele.
drop trigger chamada_apagada_guarda_da_apuracao on public.chamada;
create trigger chamada_apagada_guarda_da_apuracao
  before delete on public.chamada
  for each row execute function privado.guardar_se_em_apuracao('chamada', 'recado');

create trigger evento_guarda_da_apuracao
  after update of nome, local on public.evento
  for each row when ((new.nome in ('[removido por exclusão de conta]', 'Expurgado (LGPD)') and new.nome is distinct from old.nome)
                     or (new.local in ('[removido por exclusão de conta]', 'Expurgado (LGPD)') and new.local is distinct from old.local))
  execute function privado.guardar_se_em_apuracao('evento', 'nome', 'local');

create trigger convite_guarda_da_apuracao
  before delete on privado.convite_membro
  for each row execute function privado.guardar_se_em_apuracao('convite', 'email', 'papel', 'convidado_por', 'criado_em', 'usado_em');

-- A foto já saiu do app quando se pede para apagar o arquivo. O arquivo espera enquanto um caso ou uma ordem o prende, e também
-- quando não dá para saber: o pedido continua na fila.
create or replace function privado.guardar_foto_da_ordem(p_midia uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  return privado.guardar_peca('foto', p_midia, null, (select jsonb_build_object('arquivo', m.storage_path) from privado.midia m where m.id = p_midia), privado.agora());
exception when others then
  perform privado.avisar_guarda_nao_gravada('foto', sqlstate);
  return true;
end $$;

-- ── 4. A tentativa do dia seguinte ────────────────────────────────────────────

create function privado.concluir_guarda_pendente()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_x     privado.guarda_pendente%rowtype;
  v_total integer := 0;
begin
  for v_x in select * from privado.guarda_pendente x order by x.id for update skip locked loop
    begin
      perform privado.guardar_peca(v_x.origem, v_x.origem_id, v_x.vaga_id, v_x.dados, v_x.nunca_antes_de);
      delete from privado.guarda_pendente x where x.id = v_x.id;
      v_total := v_total + 1;
    exception when others then
      update privado.guarda_pendente x set tentativas = x.tentativas + 1 where x.id = v_x.id;
      perform privado.avisar_guarda_nao_gravada(v_x.origem, sqlstate);
    end;
  end loop;
  -- O convite que não se copiou ficou na casa já encerrada, que a rotina das casas não visita de novo.
  delete from privado.convite_membro c using public.estabelecimento e where e.id = c.estabelecimento_id and e.anonimizado_em is not null;
  return v_total;
end $$;

-- ── 5. Quem tem relação com o caso ────────────────────────────────────────────

-- O caso é a denúncia, a contestação (e as denúncias de que ela trata) ou a ordem de autoridade.
create function privado.tem_relacao_com_o_caso(p_caso uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.tem_relacao_com_a_denuncia(p_caso, p_usuario)
      or exists (select 1 from privado.casos_em_apuracao() a where a.prende = p_caso and privado.tem_relacao_com_a_denuncia(a.caso, p_usuario))
      or exists (
        select 1 from privado.ordem_de_autoridade m
         where m.id = p_caso
           and case m.alvo
                 when 'conta' then m.alvo_id = p_usuario
                                   or exists (select 1 from public.membro_estabelecimento x join public.membro_estabelecimento y on y.estabelecimento_id = x.estabelecimento_id
                                               where x.usuario_id = m.alvo_id and y.usuario_id = p_usuario)
                 when 'ocorrencia' then privado.tem_relacao_com_a_denuncia(m.alvo_id, p_usuario)
                 when 'chamada' then exists (select 1 from public.chamada c join public.profissional r on r.id = c.profissional_id where c.id = m.alvo_id and r.usuario_id = p_usuario)
                                     or exists (select 1 from public.chamada c join public.membro_estabelecimento x on x.estabelecimento_id = c.estabelecimento_id where c.id = m.alvo_id and x.usuario_id = p_usuario)
                 else exists (select 1 from public.membro_estabelecimento x
                               where x.usuario_id = p_usuario
                                 and x.estabelecimento_id = coalesce((select v.estabelecimento_id from public.vaga v where m.alvo = 'vaga' and v.id = m.alvo_id), m.alvo_id))
               end)
$$;

-- O caso com que o operador tem relação não aparece para ele. Recusar a lista inteira diria que existe um.
create or replace function privado.operacao_casos_da_guarda(p_operador uuid)
returns table (caso_id uuid, tipo text, aberto_em timestamptz, dias integer, copias integer)
language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  return query
    select o.id, o.tipo::text, o.criada_em, floor(extract(epoch from privado.agora() - o.criada_em) / 86400)::int,
           (select count(*)::int from privado.guarda_da_apuracao g where o.id = any (g.casos))
      from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null and not privado.tem_relacao_com_o_caso(o.id, p_operador)
     order by o.criada_em, o.id;
end $$;

alter table privado.guarda_da_apuracao_conferencia add column pendentes_antigas integer not null default 0;
comment on column privado.guarda_da_apuracao_conferencia.pendentes_antigas is 'Pendências com mais de 3 dias na hora da conferência: três tentativas diárias que não deram certo.';
-- Quantos casos abertos este operador NÃO pôde ver (tem relação com eles). Fica gravado para o ponto cego das listas; não volta
-- para o operador, senão diria que existe um caso seu.
alter table privado.guarda_da_apuracao_conferencia add column casos_ocultos integer not null default 0;
comment on column privado.guarda_da_apuracao_conferencia.casos_ocultos is 'Casos abertos escondidos deste operador por ele ter relação. Guardado, nunca devolvido a ele. O vigia cruza as conferências e alerta quando um caso antigo não entra em nenhuma.';

-- As contagens são as do que o operador pode ver, pelo mesmo motivo da lista.
create or replace function privado.operacao_conferir_guarda(p_motivos jsonb, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_abertos   integer;
  v_antigos   jsonb;
  v_pendentes integer;
  v_ocultos   integer;
  v_c         privado.guarda_da_apuracao_conferencia%rowtype;
begin
  select count(*), coalesce(jsonb_object_agg(c.caso_id::text, btrim(p_motivos ->> c.caso_id::text)) filter (where c.dias > 30), '{}')
    into v_abertos, v_antigos from privado.operacao_casos_da_guarda(p_operador) c;
  if exists (select 1 from jsonb_each_text(v_antigos) m where m.value is null or length(m.value) < 3) then
    perform public.erro(422, 'campo_obrigatorio', 'motivos');
  end if;
  select count(*) into v_pendentes from privado.guarda_pendente x where x.criada_em < privado.agora() - interval '3 days';
  -- Os casos abertos que a lista deste operador escondeu (ele tem relação): a diferença entre o total e o que ele viu.
  select count(*) into v_ocultos from public.ocorrencia o
   where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null and privado.tem_relacao_com_o_caso(o.id, p_operador);
  insert into privado.guarda_da_apuracao_conferencia (operador_id, casos_abertos, ordens_em_vigor, copias, casos_antigos, pendentes_antigas, casos_ocultos)
  values (p_operador, v_abertos,
          (select count(*) from privado.ordem_de_autoridade m where m.encerrada_em is null and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
                                                                and not privado.tem_relacao_com_o_caso(m.id, p_operador)),
          (select count(*) from privado.guarda_da_apuracao g where not exists (select 1 from unnest(g.casos || g.ordens) x where privado.tem_relacao_com_o_caso(x, p_operador))),
          v_antigos, v_pendentes, v_ocultos)
  returning * into v_c;
  if v_pendentes > 0 then
    perform privado.emitir_alerta('guarda_pendente_antiga', v_pendentes::numeric);
  end if;
  -- casos_ocultos fica gravado, mas não volta ao operador: o número diria que existe um caso ligado a ele.
  return jsonb_build_object('conferida_em', v_c.conferida_em, 'casos_abertos', v_c.casos_abertos, 'ordens_em_vigor', v_c.ordens_em_vigor,
                            'copias', v_c.copias, 'casos_antigos', v_c.casos_antigos, 'pendentes_antigas', v_c.pendentes_antigas);
end $$;

do $passo$
declare
  c_ler    constant text := E'  if p_motivo is null or length(btrim(p_motivo)) < 3 then\n';
  c_vaga   constant text := E'  -- A que veio de um turno ou de uma chamada já diz a vaga.\n';
  c_rotina constant text := E'  c_passos constant text[][] := array[\n';
  c_triag  constant text := E'where g.origem in (\'vaga\', \'chamada\')';
  c_marca  constant text := E' returning id into v_id;\n';
  c_encer  constant text := E'  update privado.ordem_de_autoridade set encerrada_em';
  c_prof   constant text := E'       where c.profissional_id = v_prof_id\n';
  c_casa   constant text := E'       where me.usuario_id = v_uid\n';
  c_acha   constant text := E'where id = detalhe_chamada.chamada_id;\n  if not found then';
  c_saiu   constant text := E'exists (select 1 from privado.guarda_pendente x where x.origem = \'chamada\' and x.origem_id = c.id and x.apagando)';
  c_saude  constant text := E'  return v_alertas;\n';
  v_def    text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_rotina, '')) <> length(c_rotina) then
    raise exception 'executar_retencao_diaria mudou: confira onde entra o passo da pendência';
  end if;
  -- O primeiro passo: enquanto as linhas de origem ainda existem.
  execute replace(v_def, c_rotina, c_rotina || E'    [\'guarda_da_apuracao_pendente\',     \'privado.concluir_guarda_pendente()\'],\n');

  v_def := pg_get_functiondef('privado.operacao_identificar_vaga(uuid,uuid,uuid)'::regprocedure);
  if length(v_def) - length(replace(v_def, c_triag, '')) <> length(c_triag) then
    raise exception 'operacao_identificar_vaga mudou: confira onde entra o evento';
  end if;
  if length(v_def) - length(replace(v_def, c_vaga, '')) <> length(c_vaga) then
    raise exception 'operacao_identificar_vaga mudou: confira onde entra a relação com o caso';
  end if;
  v_def := replace(v_def, c_triag, E'where g.origem in (\'vaga\', \'chamada\', \'evento\')');
  execute replace(v_def, c_vaga, E'  if privado.tem_relacao_com_a_denuncia(p_denuncia, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n' || c_vaga);

  v_def := pg_get_functiondef('privado.operacao_ler_guarda(uuid,text,uuid)'::regprocedure);
  if length(v_def) - length(replace(v_def, c_ler, '')) <> length(c_ler) then
    raise exception 'operacao_ler_guarda mudou: confira onde entra a relação com o caso';
  end if;
  execute replace(v_def, c_ler, E'  if privado.tem_relacao_com_o_caso(p_caso, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n' || c_ler);

  -- Quem é alcançado pela ordem não a marca nem a encerra. Na marcação, a recusa desfaz a linha recém-criada.
  v_def := pg_get_functiondef('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])'::regprocedure);
  if length(v_def) - length(replace(v_def, c_marca, '')) <> length(c_marca) then
    raise exception 'operacao_marcar_ordem mudou: confira onde entra a relação com a ordem';
  end if;
  execute replace(v_def, c_marca, c_marca || E'  if privado.tem_relacao_com_o_caso(v_id, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n');

  v_def := pg_get_functiondef('privado.operacao_encerrar_ordem(uuid,uuid)'::regprocedure);
  if length(v_def) - length(replace(v_def, c_encer, '')) <> length(c_encer) then
    raise exception 'operacao_encerrar_ordem mudou: confira onde entra a relação com a ordem';
  end if;
  execute replace(v_def, c_encer, E'  if privado.tem_relacao_com_o_caso(p_ordem, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n' || c_encer);

  -- A chamada que só espera a pendência já saiu do app.
  v_def := pg_get_functiondef('public.minhas_chamadas(text,text,integer)'::regprocedure);
  if length(v_def) - length(replace(v_def, c_prof, '')) <> length(c_prof) or length(v_def) - length(replace(v_def, c_casa, '')) <> length(c_casa) then
    raise exception 'minhas_chamadas mudou: confira onde entra a chamada que espera a pendência';
  end if;
  execute replace(replace(v_def, c_prof, c_prof || E'         and not ' || c_saiu || E'\n'), c_casa, c_casa || E'         and not ' || c_saiu || E'\n');

  v_def := pg_get_functiondef('public.detalhe_chamada(uuid)'::regprocedure);
  if length(v_def) - length(replace(v_def, c_acha, '')) <> length(c_acha) then
    raise exception 'detalhe_chamada mudou: confira onde entra a chamada que espera a pendência';
  end if;
  execute replace(v_def, c_acha, replace(c_acha, 'if not found', 'if not found or ' || replace(c_saiu, 'c.id', 'v_c.id')));

  v_def := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  if length(v_def) - length(replace(v_def, c_saude, '')) <> length(c_saude) then
    raise exception 'verificar_saude mudou: confira onde entra o alerta do caso sem conferência';
  end if;
  execute replace(v_def, c_saude, E'  -- Ponto cego das listas: caso aberto há mais de 30 dias que, mesmo havendo conferência depois disso, não entrou em nenhuma\n  -- (a lista esconde de cada operador os casos com que ele tem relação). Só a contagem; nunca o id.\n  declare v_guarda_cegos int;\n  begin\n    select count(*) into v_guarda_cegos from public.ocorrencia o\n     where o.tipo in (''denuncia'', ''contestacao'') and o.resolvido_em is null\n       and o.criada_em < v_agora - interval ''30 days''\n       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.conferida_em > o.criada_em + interval ''30 days'')\n       and not exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.casos_antigos ? o.id::text);\n    if v_guarda_cegos > 0 and privado.emitir_alerta(''caso_guarda_sem_conferencia'', v_guarda_cegos) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n' || c_saude);
end $passo$;

revoke all on function privado.guardar_peca(text, uuid, uuid, jsonb, timestamptz), privado.avisar_guarda_nao_gravada(text, text), privado.concluir_guarda_pendente(),
  privado.tem_relacao_com_o_caso(uuid, uuid)
  from public, anon, authenticated, service_role;
