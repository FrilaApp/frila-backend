-- A guarda da apuração: o texto que sai do app, mas está ligado a um caso aberto, fica guardado à parte até o caso acabar.
--
-- Parecer do Jurídico de 24/12/2026 (LGPD, art. 7º, VI, e art. 16, I). As rotinas que apagam não mudam e não esperam nada: a
-- conta sai na hora, e o texto some das tabelas do app no prazo de sempre. No instante em que ele sairia, se a peça estiver
-- ligada a uma denúncia ou contestação aberta, ou a uma ordem de autoridade, uma cópia vai para privado.guarda_da_apuracao.
--   O que se guarda: endereço, ponto e texto da vaga; recado da chamada; motivo e relato da ocorrência; dados da casa com CPF.
--   Nome, e-mail e foto ficam fora da apuração. Só uma ordem de autoridade os alcança, e só se a peça for marcada nela.
--   A denúncia da casa, sem dizer a vaga, segura as vagas possíveis; quando a triagem diz qual é, as outras se soltam.
--   Quem lê: só a Equipe Frila, por privado.operacao_ler_guarda, que registra quem leu, quando e por quê. Nenhum papel lê a tabela.
--   Quando sai: na rotina diária seguinte ao fim de todos os casos e ordens que a prendem, e nunca antes dos 15 dias.
-- Se a cópia falhar, a exclusão segue: a falha vai para o alerta da equipe, sem dado pessoal.
-- Volta: supabase/operacao/voltar-guarda-da-apuracao.sql. Não apaga o que já estiver guardado.

select set_config('lock_timeout', '2s', true);

-- ── 1. As tabelas ─────────────────────────────────────────────────────────────

create table privado.ordem_de_autoridade (
  id            uuid primary key default gen_random_uuid(),
  alvo          text not null check (alvo in ('conta', 'estabelecimento', 'vaga', 'chamada', 'ocorrencia')),
  alvo_id       uuid not null,
  referencia    text not null check (length(btrim(referencia)) between 3 and 120),
  -- O que o ofício pede. Nome, e-mail e foto só entram quando marcados.
  pecas         text[] not null check (cardinality(pecas) > 0 and pecas <@ array['vaga', 'chamada', 'ocorrencia', 'estabelecimento', 'nome', 'email', 'foto']),
  vale_ate      date,
  criada_por    uuid not null references public.usuario (id),
  criada_em     timestamptz not null default privado.agora(),
  encerrada_por uuid references public.usuario (id),
  encerrada_em  timestamptz,
  check ((encerrada_em is null) = (encerrada_por is null))
);
comment on table privado.ordem_de_autoridade is
  'Marca manual: há ordem de autoridade sobre a conta, a casa, a vaga, a chamada ou a ocorrência. Enquanto vale, o que for apagado vai para privado.guarda_da_apuracao. A referência é o número do ofício ou do processo, sem nome de pessoa.';
create index ordem_de_autoridade_alvo on privado.ordem_de_autoridade (alvo, alvo_id) where encerrada_em is null;

create table privado.guarda_da_apuracao (
  id             uuid primary key default gen_random_uuid(),
  origem         text not null check (origem in ('vaga', 'chamada', 'ocorrencia', 'estabelecimento', 'nome', 'email', 'foto')),
  origem_id      uuid not null,
  vaga_id        uuid,  -- a vaga da peça, quando a peça é a vaga ou a chamada dela
  dados          jsonb not null,
  casos          uuid[] not null default '{}',
  ordens         uuid[] not null default '{}',
  guardado_em    timestamptz not null default privado.agora(),
  nunca_antes_de timestamptz not null,
  unique (origem, origem_id)
);
comment on table privado.guarda_da_apuracao is
  'Cópia restrita do texto que saiu do app e está ligado a um caso aberto (LGPD, art. 7º, VI). casos e ordens dizem o que prende cada linha. Ninguém lê direto: só por privado.operacao_ler_guarda. Sai por privado.limpar_guarda_da_apuracao.';

create table privado.guarda_da_apuracao_leitura (
  id          bigint generated always as identity primary key,
  operador_id uuid not null references public.usuario (id),
  caso_id     uuid not null,
  motivo      text not null,
  linhas      integer not null,
  lida_em     timestamptz not null default privado.agora()
);
comment on table privado.guarda_da_apuracao_leitura is
  'Quem da Equipe Frila leu a guarda da apuração, de qual caso, quando e por quê. Sem o conteúdo.';

create table privado.denuncia_vaga (
  denuncia_id      uuid primary key references public.ocorrencia (id) on delete cascade,
  vaga_id          uuid not null references public.vaga (id) on delete cascade,
  identificada_por uuid not null references public.usuario (id),
  identificada_em  timestamptz not null default privado.agora()
);
comment on table privado.denuncia_vaga is
  'A vaga de que trata a denúncia feita contra a casa, dita pela triagem. Com ela, a guarda da apuração segura só essa vaga.';

create table privado.guarda_da_apuracao_conferencia (
  id              bigint generated always as identity primary key,
  operador_id     uuid not null references public.usuario (id),
  conferida_em    timestamptz not null default privado.agora(),
  casos_abertos   integer not null,
  ordens_em_vigor integer not null,
  copias          integer not null,
  casos_antigos   jsonb not null default '{}'
);
comment on table privado.guarda_da_apuracao_conferencia is
  'A conferência semanal da guarda: quando, quem, quantos casos abertos e, em casos_antigos, por que cada caso com mais de 30 dias continua aberto.';

alter table privado.denuncia_vaga enable row level security;
alter table privado.guarda_da_apuracao_conferencia enable row level security;
revoke all on privado.denuncia_vaga, privado.guarda_da_apuracao_conferencia from public, anon, authenticated, service_role;
alter table privado.ordem_de_autoridade enable row level security;
alter table privado.guarda_da_apuracao enable row level security;
alter table privado.guarda_da_apuracao_leitura enable row level security;
revoke all on privado.ordem_de_autoridade, privado.guarda_da_apuracao, privado.guarda_da_apuracao_leitura from public, anon, authenticated, service_role;

-- ── 2. O que está ligado a quê ────────────────────────────────────────────────

-- As denúncias e contestações abertas e, para a contestação, também as denúncias já resolvidas contra a mesma pessoa ou contra a
-- casa em que ela publicou: é delas que a contestação trata. `prende` é o caso aberto que segura a peça.
create function privado.casos_em_apuracao()
returns table (prende uuid, caso uuid) language sql stable security definer set search_path to '' as $$
  select o.id, o.id from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null
  union
  select c.id, d.id
    from public.ocorrencia c
    join public.ocorrencia d on d.tipo = 'denuncia'
     and (d.usuario_id = c.usuario_id
          or exists (select 1 from public.vaga v where v.estabelecimento_id = d.estabelecimento_id and v.publicado_por = c.usuario_id))
   where c.tipo = 'contestacao' and c.resolvido_em is null
$$;

-- Os casos abertos que prendem uma peça. Só a peça ligada ao caso, não tudo o que é da mesma casa.
create function privado.casos_que_prendem(p_origem text, p_id uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  with vagas as (
    select v.id, v.estabelecimento_id, v.publicado_em, v.fim_em from public.vaga v where p_origem = 'vaga' and v.id = p_id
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
      or (p_origem = 'estabelecimento'
          and (o.estabelecimento_id = p_id
               or exists (select 1 from public.turno t join public.posicao p on p.id = t.posicao_id join public.vaga v on v.id = p.vaga_id
                           where t.id = o.turno_id and v.estabelecimento_id = p_id)
               or exists (select 1 from public.chamada c where c.id = o.chamada_id and c.estabelecimento_id = p_id)))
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

-- As ordens de autoridade em vigor sobre a peça, ou sobre a conta ou a casa de quem ela é, que pedem esse tipo de peça.
create function privado.ordens_que_prendem(p_origem text, p_id uuid)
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
  )
  select coalesce(array_agg(distinct m.id order by m.id), '{}')
    from privado.ordem_de_autoridade m join alvo a on a.tipo = m.alvo and a.id = m.alvo_id
   where p_origem = any (m.pecas)
     and m.encerrada_em is null and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
$$;

-- ── 3. A cópia, no instante em que o texto sai ────────────────────────────────

create function privado.guardar_se_em_apuracao()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_origem text := tg_argv[0];
  v_velho  jsonb := to_jsonb(old);
  v_novo   jsonb := case when tg_op = 'DELETE' then '{}'::jsonb else to_jsonb(new) end;
  v_dados  jsonb;
  v_casos  uuid[];
  v_ordens uuid[];
begin
  begin
    -- Só os campos citados no gatilho, e só os que mudaram e tinham algo que não fosse a marca de "removido".
    select jsonb_object_agg(c, v_velho -> c) into v_dados
      from unnest(tg_argv[1:]) c
     where v_velho -> c is distinct from v_novo -> c and v_velho ->> c is not null
       and v_velho ->> c not in ('[removido por exclusão de conta]', 'Expurgado (LGPD)');
    if v_dados is not null then
      v_casos  := privado.casos_que_prendem(v_origem, old.id);
      v_ordens := privado.ordens_que_prendem(v_origem, old.id);
      if cardinality(v_casos) + cardinality(v_ordens) > 0 then
        insert into privado.guarda_da_apuracao as g (origem, origem_id, vaga_id, dados, casos, ordens, nunca_antes_de)
        values (v_origem, old.id, case v_origem when 'vaga' then old.id when 'chamada' then (v_velho ->> 'vaga_id')::uuid end, v_dados, v_casos, v_ordens,
                -- Na exclusão da conta o texto sai na hora, e os 15 dias ainda vão correr. Nas rotinas, já correram.
                privado.agora() + case when coalesce(current_setting('frila.exclusao_de_conta', true), 'off') = 'on' then interval '15 days' else interval '0' end)
        on conflict (origem, origem_id) do update
          set dados = excluded.dados || g.dados,
              casos = coalesce((select array_agg(distinct x) from unnest(g.casos || excluded.casos) x), '{}'),
              ordens = coalesce((select array_agg(distinct x) from unnest(g.ordens || excluded.ordens) x), '{}'),
              nunca_antes_de = greatest(g.nunca_antes_de, excluded.nunca_antes_de);
      end if;
    end if;
  exception when others then
    -- A guarda nunca impede a exclusão.
    begin
      perform privado.registrar_falha_execucao('guarda_da_apuracao', 'guarda_nao_gravada',
        jsonb_build_object('origem', v_origem, 'sqlstate', sqlstate));
    exception when others then
      null;
    end;
  end;
  -- Antes de apagar, devolver nulo cancelaria o apagamento.
  return case when tg_op = 'DELETE' then old else null end;
end $$;

create trigger vaga_guarda_da_apuracao
  after update of local, responsavel_local, traje, observacoes on public.vaga
  for each row when ((new.local = '[removido por exclusão de conta]' and old.local is distinct from new.local)
                     or (new.responsavel_local = '[removido por exclusão de conta]'
                         and (old.responsavel_local, old.traje, old.observacoes) is distinct from (new.responsavel_local, new.traje, new.observacoes)))
  execute function privado.guardar_se_em_apuracao('vaga', 'local', 'ponto', 'responsavel_local', 'traje', 'observacoes');

create trigger chamada_guarda_da_apuracao
  after update of recado on public.chamada
  for each row when (old.recado is not null and new.recado is null)
  execute function privado.guardar_se_em_apuracao('chamada', 'recado');

-- A chamada não aceita é apagada aos 90 dias. Antes de apagar: depois, a denúncia já não aponta para ela.
create trigger chamada_apagada_guarda_da_apuracao
  before delete on public.chamada
  for each row when (old.recado is not null)
  execute function privado.guardar_se_em_apuracao('chamada', 'recado');

create trigger ocorrencia_guarda_da_apuracao
  after update of motivo, relato on public.ocorrencia
  for each row when (new.motivo = '[removido por exclusão de conta]' and (old.motivo, old.relato) is distinct from (new.motivo, new.relato))
  execute function privado.guardar_se_em_apuracao('ocorrencia', 'motivo', 'relato');

create trigger estabelecimento_guarda_da_apuracao
  after update of anonimizado_em on public.estabelecimento
  for each row when (old.anonimizado_em is null and new.anonimizado_em is not null)
  execute function privado.guardar_se_em_apuracao('estabelecimento', 'nome', 'documento', 'endereco', 'ponto');

-- Nome e e-mail: só com uma ordem de autoridade que peça a peça. Saem da conta na hora, como sempre.
create trigger usuario_nome_guarda_da_apuracao
  after update of nome on public.usuario
  for each row when (new.estado = 'anonimizada' and old.estado <> 'anonimizada' and new.nome is distinct from old.nome)
  execute function privado.guardar_se_em_apuracao('nome', 'nome');
create trigger usuario_email_guarda_da_apuracao
  after update of email on public.usuario
  for each row when (new.estado = 'anonimizada' and old.estado <> 'anonimizada' and new.email is distinct from old.email)
  execute function privado.guardar_se_em_apuracao('email', 'email');

-- A foto some do app no prazo de sempre. O arquivo só pode ser apagado se nenhuma ordem o pedir: enquanto ela vale, o pedido de
-- apagar é recusado e continua na fila; acabada a ordem, a próxima volta da fila apaga.
do $foto$
declare
  c_antes constant text := E'  if p_caminhos is not null and jsonb_typeof(p_caminhos) = \'array\'';
  v_def text := pg_get_functiondef('privado.validar_expurgo_midia_perfil(uuid,text,jsonb)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'validar_expurgo_midia_perfil mudou: confira onde entra a ordem de autoridade';
  end if;
  execute replace(v_def, c_antes, E'  if privado.guardar_foto_da_ordem(p_id) then\n    return false;\n  end if;\n\n' || c_antes);
end $foto$;

create function privado.guardar_foto_da_ordem(p_midia uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_ordens uuid[] := privado.ordens_que_prendem('foto', p_midia);
begin
  if cardinality(v_ordens) = 0 then
    return false;
  end if;
  insert into privado.guarda_da_apuracao as g (origem, origem_id, dados, ordens, nunca_antes_de)
  select 'foto', m.id, jsonb_build_object('arquivo', m.storage_path), v_ordens, privado.agora() from privado.midia m where m.id = p_midia
  on conflict (origem, origem_id) do update set ordens = excluded.ordens;
  return true;
end $$;

-- ── 4. A saída ────────────────────────────────────────────────────────────────

create function privado.limpar_guarda_da_apuracao()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_total integer;
begin
  -- A linha sai quando nada mais a prende: nem o que a prendia quando foi guardada, nem um caso ou uma ordem que surgiu depois.
  delete from privado.guarda_da_apuracao g
   where g.nunca_antes_de <= privado.agora()
     and not exists (select 1 from public.ocorrencia o where o.id = any (g.casos) and o.resolvido_em is null)
     and not exists (select 1 from privado.ordem_de_autoridade m
                      where m.id = any (g.ordens) and m.encerrada_em is null
                        and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date))
     and cardinality(privado.casos_que_prendem(g.origem, g.origem_id)) = 0
     and cardinality(privado.ordens_que_prendem(g.origem, g.origem_id)) = 0;
  get diagnostics v_total = row_count;
  return v_total;
end $$;

do $passo$
declare
  c_antes constant text := E'\']\n  ];\n';
  v_def text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'executar_retencao_diaria mudou: confira onde entra o passo da guarda';
  end if;
  -- O último passo: a peça que saiu nesta mesma rodada já está guardada quando ele roda.
  execute replace(v_def, c_antes, E'\'],\n    [\'guarda_da_apuracao_vencida\',      \'privado.limpar_guarda_da_apuracao()\']\n  ];\n');
end $passo$;

-- ── 5. As operações da Equipe Frila ───────────────────────────────────────────

-- p_pecas diz o que o ofício pede. Sem dizer, valem as quatro peças da apuração; nome, e-mail e foto só quando escritos.
create function privado.operacao_marcar_ordem(p_alvo text, p_alvo_id uuid, p_referencia text, p_vale_ate date, p_operador uuid,
                                              p_pecas text[] default array['vaga', 'chamada', 'ocorrencia', 'estabelecimento'])
returns uuid language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if p_referencia is null or length(btrim(p_referencia)) not between 3 and 120 then
    perform public.erro(422, 'campo_obrigatorio', 'referencia');
  end if;
  if p_alvo is null or p_alvo not in ('conta', 'estabelecimento', 'vaga', 'chamada', 'ocorrencia') then
    perform public.erro(422, 'campo_invalido', 'alvo');
  end if;
  if p_pecas is null or cardinality(p_pecas) = 0 or not p_pecas <@ array['vaga', 'chamada', 'ocorrencia', 'estabelecimento', 'nome', 'email', 'foto']
     or (p_alvo <> 'conta' and p_pecas && array['nome', 'email']) or (p_alvo not in ('conta', 'estabelecimento') and 'foto' = any (p_pecas)) then
    perform public.erro(422, 'campo_invalido', 'pecas');
  end if;
  if not (case p_alvo when 'conta' then exists (select 1 from public.usuario x where x.id = p_alvo_id)
                     when 'estabelecimento' then exists (select 1 from public.estabelecimento x where x.id = p_alvo_id)
                     when 'vaga' then exists (select 1 from public.vaga x where x.id = p_alvo_id)
                     when 'chamada' then exists (select 1 from public.chamada x where x.id = p_alvo_id)
                     else exists (select 1 from public.ocorrencia x where x.id = p_alvo_id) end) then
    perform public.erro(404, 'nao_encontrado', 'alvo_id');
  end if;
  insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, vale_ate, criada_por)
  values (p_alvo, p_alvo_id, btrim(p_referencia), p_pecas, p_vale_ate, p_operador) returning id into v_id;
  -- O que já está guardado passa a ser preso também pela ordem.
  update privado.guarda_da_apuracao g set ordens = array_append(g.ordens, v_id)
   where v_id = any (privado.ordens_que_prendem(g.origem, g.origem_id));
  return v_id;
end $$;

create function privado.operacao_encerrar_ordem(p_ordem uuid, p_operador uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  update privado.ordem_de_autoridade set encerrada_em = privado.agora(), encerrada_por = p_operador where id = p_ordem and encerrada_em is null;
  if not found and not exists (select 1 from privado.ordem_de_autoridade where id = p_ordem) then
    perform public.erro(404, 'nao_encontrado', 'ordem_id');
  end if;
  return true;
end $$;

-- O caso é a denúncia, a contestação ou a ordem. A leitura fica registrada antes de o conteúdo sair.
create function privado.operacao_ler_guarda(p_caso uuid, p_motivo text, p_operador uuid)
returns table (origem text, origem_id uuid, dados jsonb, guardado_em timestamptz)
language plpgsql security definer set search_path to '' as $$
declare
  v_linhas integer;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if p_motivo is null or length(btrim(p_motivo)) < 3 then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if p_caso is null then
    perform public.erro(422, 'campo_obrigatorio', 'caso_id');
  end if;
  select count(*) into v_linhas from privado.guarda_da_apuracao g where p_caso = any (g.casos || g.ordens);
  insert into privado.guarda_da_apuracao_leitura (operador_id, caso_id, motivo, linhas) values (p_operador, p_caso, btrim(p_motivo), v_linhas);
  return query select g.origem, g.origem_id, g.dados, g.guardado_em from privado.guarda_da_apuracao g
                where p_caso = any (g.casos || g.ordens) order by g.guardado_em, g.id;
end $$;

-- A triagem diz de que vaga trata a denúncia da casa. As outras vagas, e as chamadas delas, deixam de ser seguras por ela e saem na
-- rotina seguinte, se nada mais as prende.
create function privado.operacao_identificar_vaga(p_denuncia uuid, p_vaga uuid, p_operador uuid)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_o      public.ocorrencia%rowtype;
  v_soltos uuid[];
  v_total  integer;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  select * into v_o from public.ocorrencia o where o.id = p_denuncia and o.tipo = 'denuncia' and o.resolvido_em is null;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'denuncia_id');
  end if;
  -- A que veio de um turno ou de uma chamada já diz a vaga.
  if v_o.estabelecimento_id is null or v_o.turno_id is not null or v_o.chamada_id is not null or v_o.posicao_id is not null then
    perform public.erro(422, 'campo_invalido', 'denuncia_id');
  end if;
  if not exists (select 1 from public.vaga v where v.id = p_vaga and v.estabelecimento_id = v_o.estabelecimento_id) then
    perform public.erro(404, 'nao_encontrado', 'vaga_id');
  end if;
  insert into privado.denuncia_vaga (denuncia_id, vaga_id, identificada_por) values (p_denuncia, p_vaga, p_operador)
  on conflict (denuncia_id) do update set vaga_id = excluded.vaga_id, identificada_por = excluded.identificada_por, identificada_em = privado.agora();

  -- A denúncia e as contestações que só tratam dela.
  select array_agg(distinct a.prende) into v_soltos from privado.casos_em_apuracao() a
   where a.caso = p_denuncia
     and not exists (select 1 from privado.casos_em_apuracao() b where b.prende = a.prende and b.caso not in (a.prende, p_denuncia));
  update privado.guarda_da_apuracao g
     set casos = array(select x from unnest(g.casos) x where x <> all (v_soltos) union select unnest(privado.casos_que_prendem(g.origem, g.origem_id)))
   where g.origem in ('vaga', 'chamada') and g.vaga_id is distinct from p_vaga and g.casos && v_soltos;
  get diagnostics v_total = row_count;
  return v_total;
end $$;

-- O que a conferência semanal olha: cada caso aberto, há quantos dias, e quantas cópias ele segura.
create function privado.operacao_casos_da_guarda(p_operador uuid)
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
      from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null
     order by o.criada_em, o.id;
end $$;

-- Anota a conferência. p_motivos: {"<id do caso>": "por que continua aberto"}, para cada caso com mais de 30 dias.
create function privado.operacao_conferir_guarda(p_motivos jsonb, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_abertos integer;
  v_antigos jsonb;
  v_c       privado.guarda_da_apuracao_conferencia%rowtype;
begin
  select count(*), coalesce(jsonb_object_agg(c.caso_id::text, btrim(p_motivos ->> c.caso_id::text)) filter (where c.dias > 30), '{}')
    into v_abertos, v_antigos from privado.operacao_casos_da_guarda(p_operador) c;
  if exists (select 1 from jsonb_each_text(v_antigos) m where m.value is null or length(m.value) < 3) then
    perform public.erro(422, 'campo_obrigatorio', 'motivos');
  end if;
  insert into privado.guarda_da_apuracao_conferencia (operador_id, casos_abertos, ordens_em_vigor, copias, casos_antigos)
  values (p_operador, v_abertos,
          (select count(*) from privado.ordem_de_autoridade m where m.encerrada_em is null and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)),
          (select count(*) from privado.guarda_da_apuracao), v_antigos)
  returning * into v_c;
  return jsonb_build_object('conferida_em', v_c.conferida_em, 'casos_abertos', v_c.casos_abertos, 'ordens_em_vigor', v_c.ordens_em_vigor,
                            'copias', v_c.copias, 'casos_antigos', v_c.casos_antigos);
end $$;

revoke all on function privado.casos_em_apuracao(), privado.casos_que_prendem(text, uuid), privado.ordens_que_prendem(text, uuid), privado.guardar_se_em_apuracao(),
  privado.guardar_foto_da_ordem(uuid), privado.limpar_guarda_da_apuracao(), privado.operacao_marcar_ordem(text, uuid, text, date, uuid, text[]),
  privado.operacao_encerrar_ordem(uuid, uuid), privado.operacao_ler_guarda(uuid, text, uuid), privado.operacao_identificar_vaga(uuid, uuid, uuid),
  privado.operacao_casos_da_guarda(uuid), privado.operacao_conferir_guarda(jsonb, uuid) from public, anon, authenticated, service_role;

-- ── 6. Um acerto de texto ─────────────────────────────────────────────────────

do $trilha$
begin
  execute format('comment on function privado.limpar_trilha_e_sessoes_auth(integer, integer) is %L',
    obj_description('privado.limpar_trilha_e_sessoes_auth(integer,integer)'::regprocedure)
    || ' O IP vem vazio na maioria das entradas da trilha do Auth: quem tem o último IP da conta é a sessão.');
end $trilha$;
