-- 955_bloqueio_preserva_turno_confirmado.sql
--
-- Contrato 0.2.133: o bloqueio não mexe no turno já confirmado e vale dali em diante.
--   11  a casa bloqueia o profissional        12  o profissional bloqueia a casa        13  os dois se bloqueiam
--   14  bloqueado, com candidatura pendente e chamada aberta, sem turno
--   15  bloqueado, cancela o turno em vez de cumpri-lo
--   16  sem bloqueio: o controle        17 e 18  bloqueados (pela casa; por ele): a casa tira cada um do turno
--   19  sem bloqueio, também tirado pela casa: o controle do cancelamento
--   A  o turno do começo ao fim, com o bloqueio em vigor      B  o que continua barrado
--   C  ninguém vê nada a mais por causa da exceção            D  cancelar, dos dois lados
--   E  sigilo: nada do que a outra parte recebe muda por causa do bloqueio
--   F  a vaga abre enquanto a saída ainda vale, e depois não
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-955';
select plan(56);
-- O início das vagas é absoluto; a publicação segue o relógio do teste, para ele não vencer.
alter table public.vaga alter column publicado_em set default privado.agora();
update privado.recurso set ligado = true where chave in ('checkin_por_codigo', 'chamada_direta', 'busca_profissionais');
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('chamada_direta', 'ios', '1.2.0')
on conflict (recurso, plataforma) do update set versao_minima = excluded.versao_minima;

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95500000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
-- A resposta, ou o corpo da recusa. A recusa que grava (validar_codigo_checkin) já volta como corpo.
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb; msg text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text;
    r := msg::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;

-- 1: a dona da casa 21. 2: a dona de outra casa, a 22.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c955-' || n || '@frila.test', now(), now(), false, false
  from unnest(array[1, 2, 11, 12, 13, 14, 15, 16, 17, 18, 19]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c955-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 11, 12, 13, 14, 15, 16, 17, 18, 19]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(20 + n), 'Casa 955 ' || n, '9550000000012' || n, 'food_service', 'Rua Sintética 955', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from generate_series(1, 2) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.id(n), pg_temp.id(20 + n), 'administrador' from generate_series(1, 2) n;
insert into public.profissional (id, usuario_id, ponto_base, atende_todo_df)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', true from generate_series(11, 19) n;
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(100 + n), (select id from public.funcao where nome = 'garçom') from generate_series(11, 19) n;
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos)
select pg_temp.id(100 + n), (select id from public.funcao where nome = 'garçom'), 'hora', 5000 from generate_series(11, 19) n;
insert into public.profissional_preferencia_chamada (profissional_id, aceita_chamadas, aceita_chamadas_em, versao_texto_busca)
select pg_temp.id(100 + n), true, now(), 'busca-1' from generate_series(11, 19) n;
insert into public.dispositivo (usuario_id, token_fcm, plataforma, versao_app)
select pg_temp.id(n), 'token-sintetico-955-' || n || '-000000000000', 'ios', '1.2.0' from generate_series(11, 19) n;

-- 31: a vaga do turno confirmado, das 21h às 2h. 32: outra vaga da casa, de urgência. 33: outra, por seleção.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.ini, v.ini + interval '5 hours',
       'Rua Sintética 955', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 9, true, false, false, 'Pessoa Sintética', 'Entrada lateral',
       v.modo::public.modo_preenchimento, gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00:00+00', 'publicada'
  from (values (31, '2027-01-11 21:00:00+00'::timestamptz, 'urgencia'), (32, '2027-01-14 21:00:00+00', 'urgencia'), (33, '2027-01-15 21:00:00+00', 'selecao')) v (n, ini, modo);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(200 + n), pg_temp.id(31), '2027-01-11 21:00:00+00', '2027-01-12 02:00:00+00', 'confirmada', pg_temp.id(100 + n), '2027-01-10 13:00:00+00'
  from unnest(array[11, 12, 13, 15, 16, 17, 18, 19]) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(300 + n), pg_temp.id(200 + n), 15000 from unnest(array[11, 12, 13, 15, 16, 17, 18, 19]) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado) values
  (pg_temp.id(231), pg_temp.id(32), '2027-01-14 21:00:00+00', '2027-01-15 02:00:00+00', 'aberta'),
  (pg_temp.id(232), pg_temp.id(33), '2027-01-15 21:00:00+00', '2027-01-16 02:00:00+00', 'aberta');
insert into public.candidatura (id, posicao_id, profissional_id) values (pg_temp.id(401), pg_temp.id(232), pg_temp.id(114));

create function pg_temp.detalhe(n int, vaga int) returns jsonb language sql as
  $$ select pg_temp.como(n, format('select public.detalhe_vaga(%L)', pg_temp.id(vaga))) $$;
create function pg_temp.meu_turno(conta int, n int) returns jsonb language sql as
  $$ select i from jsonb_array_elements(pg_temp.como(conta, case when conta < 10 then format('select public.meus_turnos(estabelecimento_id => %L)', pg_temp.id(20 + conta))
                                                               else 'select public.meus_turnos()' end)) i where i->>'id' = pg_temp.id(300 + n)::text $$;
create function pg_temp.chamar(n int) returns jsonb language sql as $$
  select pg_temp.como(1, format($a$ select public.chamar_profissional(chave => gen_random_uuid(), profissional_id => %L,
    estabelecimento_id => %L, funcao_id => %L, inicio_em => %L, fim_em => %L, local => 'Rua Sintética 955',
    regiao_administrativa => 'Plano Piloto', ponto => '{"latitude":-15.7942,"longitude":-47.8822}',
    valor_centavos => 15000, inclui_refeicao => true, inclui_transporte => false,
    exige_material_proprio => false, responsavel_local => 'Pessoa Sintética') $a$,
    pg_temp.id(100 + n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'),
    '2027-01-17 18:00+00'::timestamptz + n * interval '1 minute', '2027-01-17 23:00+00'::timestamptz + n * interval '1 minute')) $$;

-- O que cada lado lê ANTES do bloqueio, para comparar depois.
create temp table antes as
select n, pg_temp.detalhe(n, 31) as vaga, pg_temp.meu_turno(n, n) as do_profissional, pg_temp.meu_turno(1, n) as da_casa
  from unnest(array[11, 12, 13]) n;
select is((select count(*)::int from antes where vaga ? 'ponto' and do_profissional ? 'contraparte' and da_casa ? 'contraparte'), 3, 'partida: os dois lados leem o turno antes do bloqueio');
-- A chamada aberta da 14 nasce antes, pela própria RPC.
create temp table chamada14 as select pg_temp.chamar(14) as r;
select is((select count(*)::int from public.chamada where profissional_id = pg_temp.id(114) and estado = 'aberta'), 1, 'partida: a 14 tem uma chamada aberta');

-- Os bloqueios, pela RPC.
create function pg_temp.bloquear(conta int, tipo text, alvo int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.bloquear(%L, %L)', tipo, pg_temp.id(alvo))) $$;
select ok(bool_and(pg_temp.bloquear(1, 'profissional', a) ? 'criado_em'), 'a casa bloqueia as 11, 13, 14, 15 e 17') from unnest(array[111, 113, 114, 115, 117]) a;
select ok(bool_and(pg_temp.bloquear(p, 'estabelecimento', 21) ? 'criado_em'), 'as 12, 13 e 18 bloqueiam a casa') from unnest(array[12, 13, 18]) p;

-- ── 0. Recurso desligado: o bloqueio age como antes da regra nova ──────────────
select is((select count(*)::int from unnest(array[11, 12, 13]) n where pg_temp.detalhe(n, 31)->>'code' = 'nao_encontrado'), 3,
  '01 desligado, a vaga do turno confirmado não abre para quem está bloqueado');
select is((select string_agg(pg_temp.como(1, format('select public.gerar_codigo_checkin(%L)', pg_temp.id(300 + n)))->>'code', ' ' order by n)
             from unnest(array[11, 12, 13, 16]) n), 'nao_encontrado nao_encontrado nao_encontrado checkin_pendente',
  '02 desligado, a casa não gera o código; sem bloqueio, a recusa é a de sempre');
select is((select count(*)::int from unnest(array[11, 12, 13]) n
            where pg_temp.como(n, format('select public.validar_codigo_checkin(%L, %L, 30)', pg_temp.id(300 + n), '000000'))->>'code' = 'nao_encontrado'), 3,
  '03 desligado, o profissional não valida');
select is((select count(*)::int from public.posicao where vaga_id = pg_temp.id(31) and estado = 'confirmada'
             and profissional_id in (pg_temp.id(111), pg_temp.id(112), pg_temp.id(113))), 3,
  '04 e o bloqueio não mexe na posição, como antes');
update privado.recurso set ligado = true where chave = 'aceite_do_bloqueio';

-- ── A. O turno do começo ao fim ────────────────────────────────────────────────
select is((select string_agg(n::text, ' ' order by n) from antes where pg_temp.detalhe(n, 31) = vaga), '11 12 13', 'A1 quem está confirmado abre a vaga e lê exatamente o que lia, com o ponto do local');
select pg_temp.agora('2027-01-11 20:55:00');
create function pg_temp.chegar(n int) returns jsonb language sql as
  $$ select pg_temp.como(n, format('select public.fazer_checkin(%L, 30, %L)', pg_temp.id(300 + n), privado.agora())) $$;
create function pg_temp.gerar(n int, conta int default 1) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.gerar_codigo_checkin(%L)', pg_temp.id(300 + n))) $$;
create function pg_temp.validar(n int, codigo text, conta int default null) returns jsonb language sql as
  $$ select pg_temp.como(coalesce(conta, n), format('select public.validar_codigo_checkin(%L, %L, 30)', pg_temp.id(300 + n), codigo)) $$;
-- E, parte 1: antes da chegada, a recusa inteira é a mesma com bloqueio (da casa, dele, dos dois) e sem.
select is((select count(distinct pg_temp.gerar(n))::int from unnest(array[11, 12, 13, 16]) n), 1, 'E1 gerar antes da chegada: a casa recebe a mesma recusa com e sem bloqueio');
select is(pg_temp.gerar(12)->>'code', 'checkin_pendente', 'E2 e ela diz só que a chegada está pendente');
select is((select count(distinct pg_temp.validar(n, '000000'))::int from unnest(array[11, 12, 13, 16]) n), 1, 'E3 validar antes da chegada: o profissional recebe a mesma recusa com e sem bloqueio');
select is((select string_agg(pg_temp.chegar(n)->>'codigo_disponivel', ' ' order by n) from unnest(array[11, 12, 13, 16]) n), 'true true true true', 'A2 a chegada é registrada e libera o código');
create temp table codigos as select n, pg_temp.gerar(n) as r from unnest(array[11, 12, 13, 16]) n;
select ok((select r->>'codigo' ~ '^\d{6}$' from codigos where n = 11), 'A3 a casa bloqueou: ela gera o código');
select ok((select r->>'codigo' ~ '^\d{6}$' from codigos where n = 12), 'A4 o profissional bloqueou: a casa gera o código');
select ok((select r->>'codigo' ~ '^\d{6}$' from codigos where n = 13), 'A5 os dois se bloquearam: a casa gera o código');
select is(pg_temp.gerar(11, 2)->>'code', 'sem_permissao', 'A6 outra casa não gera o código deste turno');
select is(pg_temp.validar(11, (select r->>'codigo' from codigos where n = 11), 12)->>'code', 'nao_encontrado', 'A7 nem outro profissional o valida');
select is(pg_temp.validar(11, (select r->>'codigo' from codigos where n = 11))->>'verificacao', 'verificado', 'A8 a casa bloqueou: o código verifica a presença');
select is(pg_temp.validar(12, (select r->>'codigo' from codigos where n = 12))->>'verificacao', 'verificado', 'A9 o profissional bloqueou: também');
select is(pg_temp.como(1, format('select public.confirmar_checkin_manual(%L)', pg_temp.id(313)))->>'verificacao', 'verificado', 'A10 os dois se bloquearam: a confirmação à mão também vale');
select pg_temp.agora('2027-01-12 02:00:00');
select is((select count(*)::int from unnest(array[11, 12, 13]) n
            where pg_temp.como(n, format('select public.fazer_checkout(%L, 30, %L)', pg_temp.id(300 + n), privado.agora())) ? 'registrado_em'), 3, 'A11 a saída é registrada nos três');
select is((select count(*)::int from unnest(array[11, 12, 13]) n
            where pg_temp.como(n, format('select public.avaliar(%L, true)', pg_temp.id(300 + n))) ->> 'resposta' = 'true'), 3, 'A12 o profissional avalia a casa');
select is((select count(*)::int from unnest(array[11, 12, 13]) n
            where pg_temp.como(1, format('select public.avaliar(%L, true)', pg_temp.id(300 + n))) ->> 'resposta' = 'true'), 3, 'A13 e a casa avalia o profissional');

-- ── B. O que continua barrado ──────────────────────────────────────────────────
select pg_temp.agora('2027-01-12 12:00:00');
select is((select string_agg(coalesce(pg_temp.detalhe(n, 32)->>'code', 'abriu'), ' ' order by n) from unnest(array[11, 12, 13, 14]) n), 'nao_encontrado nao_encontrado nao_encontrado nao_encontrado', 'B1 outra vaga da casa não abre');
select is((select count(*)::int from unnest(array[11, 12, 13, 14]) n, jsonb_array_elements(pg_temp.como(n, 'select public.vagas_abertas(limite => 100)')) i
            where i->>'id' in (pg_temp.id(32)::text, pg_temp.id(33)::text)), 0, 'B2 nem aparece na lista');
select is((select count(*)::int from jsonb_array_elements(pg_temp.como(16, 'select public.vagas_abertas(limite => 100)')) i where i->>'id' = pg_temp.id(32)::text), 1, 'B3 (o controle, sem bloqueio, vê a vaga)');
select is((select count(*)::int from unnest(array[11, 12, 13, 14]) n where pg_temp.como(n, format('select public.candidatar(%L)', pg_temp.id(32))) ? 'code'), 4, 'B4 candidatura nova: recusada nos quatro');
select is(pg_temp.como(1, format('select public.escolher_candidato(%L)', pg_temp.id(401)))->>'code', 'sem_permissao', 'B5 a casa não escolhe a candidatura que já existia');
select is((select estado from public.chamada where profissional_id = pg_temp.id(114)), 'encerrada', 'B6 a chamada aberta se encerra no bloqueio');
select is(pg_temp.como(14, format($$ select public.responder_chamada(%L, 'aceitar') $$, (select id from public.chamada where profissional_id = pg_temp.id(114))))->>'code', 'nao_encontrado', 'B7 e não pode mais ser aceita');
select is((select count(*)::int from unnest(array[11, 12, 13, 14]) n where pg_temp.chamar(n) ? 'code'), 4, 'B8 chamada nova: recusada nos quatro');
select is((select string_agg(right(b.profissional_id::text, 2), ' ' order by b.profissional_id)
             from privado.profissionais_na_busca(pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), 1::smallint) b
            where b.profissional_id between pg_temp.id(111) and pg_temp.id(116)), '16', 'B9 na busca da casa, só o controle');
select is((select count(*)::int from unnest(array[11, 12, 13, 14]) n
            where pg_temp.como(1, format('select public.incluir_na_equipe(%L, %L)', pg_temp.id(21), pg_temp.id(100 + n))) ? 'code'), 4, 'B10 equipe de confiança: recusada nos quatro');
select is((select count(*)::int from public.posicao p join public.vaga v on v.id = p.vaga_id
            where v.estabelecimento_id = pg_temp.id(21) and p.estado = 'confirmada' and p.profissional_id between pg_temp.id(111) and pg_temp.id(114)
              and p.vaga_id <> pg_temp.id(31)), 0, 'B11 nenhum turno novo nasceu entre as partes');

-- ── C. Nada a mais aparece ─────────────────────────────────────────────────────
select is((select string_agg(coalesce(pg_temp.como(1, format('select public.perfil_publico(%L)', pg_temp.id(100 + n)))->>'code', 'abriu'), ' ' order by n) from unnest(array[11, 12, 13]) n), 'nao_encontrado nao_encontrado nao_encontrado', 'C1 a casa não abre o perfil do profissional');
select is((select string_agg(coalesce(pg_temp.como(n, format('select public.perfil_publico(%L)', pg_temp.id(21)))->>'code', 'abriu'), ' ' order by n) from unnest(array[11, 12, 13]) n), 'nao_encontrado nao_encontrado nao_encontrado', 'C2 nem o profissional o da casa');
-- Quantos turnos leem a outra parte sem nenhum campo que não lessem antes.
create function pg_temp.sem_campo_novo(agora jsonb, antes jsonb) returns boolean language sql as $$
  select agora ? 'contraparte' and not exists (select 1 from jsonb_object_keys(agora->'contraparte') k where not antes->'contraparte' ? k) $$;
select is((select count(*)::int from antes a where pg_temp.sem_campo_novo(pg_temp.meu_turno(1, a.n), a.da_casa)), 3, 'C3 nos três turnos, a casa não recebe campo novo do profissional');
select is((select count(*)::int from antes a where pg_temp.sem_campo_novo(pg_temp.meu_turno(a.n, a.n), a.do_profissional)), 3, 'C4 nem o profissional da casa');
select is(pg_temp.detalhe(14, 31)->>'code', 'nao_encontrado', 'C5 quem está bloqueado e não tem turno não abre a vaga do turno dos outros');

-- ── D. Cancelar ────────────────────────────────────────────────────────────────
select pg_temp.agora('2027-01-11 13:00:00');
select ok(not (pg_temp.detalhe(15, 31) ? 'code'), 'D1 antes de cancelar, a vaga abre');
select ok(pg_temp.como(15, format($$ select public.cancelar_posicao(%L, 'Imprevisto sintético') $$, pg_temp.id(215))) ? 'reaberta', 'D2 quem não quer o turno cancela por cancelar_posicao');
select is(pg_temp.detalhe(15, 31)->>'code', 'nao_encontrado', 'D3 cancelado, a vaga não abre mais');
select ok(pg_temp.como(15, format('select public.candidatar(%L)', pg_temp.id(31))) ? 'code', 'D4 e ele não volta à vaga por uma candidatura nova');
select is((select count(*)::int from public.posicao where vaga_id = pg_temp.id(31) and profissional_id = pg_temp.id(115) and estado = 'confirmada'), 0, 'D5 nenhum turno dele fica de pé');

-- A casa tira do turno uma pessoa só, e os outros confirmados ficam.
create temp table tirados as
select n, pg_temp.como(1, format($$ select public.cancelar_posicao(%L, 'Motivo sintético') $$, pg_temp.id(200 + n))) as r from unnest(array[17, 18, 19]) n;
select is((select count(*)::int from tirados where r->>'falta' = 'false' and (r->>'reaberta')::boolean), 3, 'D6 a casa tira cada um por cancelar_posicao, quem bloqueou seja ela ou ele, sem falta para a pessoa');
select is((select string_agg(right(profissional_id::text, 2), ' ' order by profissional_id) from public.posicao where vaga_id = pg_temp.id(31) and estado = 'confirmada'), '11 12 13 16', 'D7 e os outros confirmados continuam no turno');

-- ── E. Sigilo, parte 2 ─────────────────────────────────────────────────────────
select is((select count(distinct (n.payload - 'posicao_id', n.tipo, n.urgente))::int from public.notificacao n
            where n.tipo = 'cancelamento' and n.usuario_id in (pg_temp.id(17), pg_temp.id(18), pg_temp.id(19))), 1, 'E4 o aviso de cancelamento é o mesmo com e sem bloqueio');
select is((select count(distinct n.usuario_id)::int from public.notificacao n
            where n.tipo = 'cancelamento' and n.usuario_id in (pg_temp.id(17), pg_temp.id(18), pg_temp.id(19))), 3, 'E5 e os três o recebem');
select is((select count(*)::int from public.notificacao n where n.usuario_id between pg_temp.id(1) and pg_temp.id(19) and (n.tipo::text ~* 'bloque' or n.payload::text ~* 'bloque')), 0, 'E6 nenhum aviso, a ninguém, fala em bloqueio');
select is((select count(*)::int from (select pg_temp.meu_turno(1, n)::text as j from unnest(array[12, 13]) n union all select pg_temp.meu_turno(n, n)::text from unnest(array[11, 12, 13]) n) x where x.j ~* 'bloque'), 0, 'E7 nem o turno, lido por qualquer dos lados');

-- ── F. O fim do turno ──────────────────────────────────────────────────────────
-- O agendador passa a posição a cumprida no fim do turno; a saída vale até 60 minutos depois.
select pg_temp.agora('2027-01-12 02:05:00');
select lives_ok('select privado.fechar_turnos_e_vagas()', 'F1 o agendador fecha o turno');
select is((select estado::text from public.posicao where id = pg_temp.id(211)), 'cumprida', 'F2 e a posição fica cumprida');
select is(pg_temp.detalhe(11, 31)->'ponto', (select vaga->'ponto' from antes where n = 11), 'F3 enquanto a saída ainda vale, a vaga abre com o ponto do local');
select pg_temp.agora('2027-01-12 03:00:00');
select ok(not (pg_temp.detalhe(11, 31) ? 'code'), 'F4 inclusive 60 minutos exatos depois do fim');
select pg_temp.agora('2027-01-12 03:00:01');
select is(pg_temp.detalhe(11, 31)->>'code', 'nao_encontrado', 'F5 um segundo depois, a vaga deixa de abrir');

select * from finish();
rollback;
