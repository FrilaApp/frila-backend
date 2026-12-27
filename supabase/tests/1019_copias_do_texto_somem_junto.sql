-- 1019_copias_do_texto_somem_junto.sql
--
-- As cópias do texto denunciado somem junto (20261225373000): o endereço escrito, as vagas do mesmo evento e as ligadas por
-- origem, o nome do evento e o motivo repetido nos turnos; devolver repõe tudo; retirar deixa fora. Ids `e1019000`.
begin;
-- A resposta sobre o endereço, que a retirada de texto de vaga exige (20261225376000).
set local frila.problema_no_endereco = 'nao';
set local frila.agendador_secret = 'segredo-de-teste-1019';
update privado.denuncia_urgente_chave set ligada = true where unica;
select plan(34);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('e1019000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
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
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r::text;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;

-- 1 é da casa, 3 é da equipe, 11 denuncia, 12 e 13 têm turno.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1019.invalid', now(), now(), false, false
  from unnest(array[1, 3, 11, 12, 13]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1019.invalid', '+55619990019' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12, 13]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1019', '99999999999900', 'food_service', 'Rua Sintética 1019', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
-- 31 a 34: um evento (a 34 com outra observação). 35 nasceu da 31 (chamada direta) e 36 da 35 (republicação). 37 é solta, com o
-- mesmo texto. 38 e 39: outro evento, para o motivo de cancelamento. 41 e 42: um terceiro, para o texto já ocultado à mão.
insert into public.evento (id, estabelecimento_id, nome, data, local, chave, vagas)
select pg_temp.id(e), pg_temp.id(21), 'Evento Sintético ' || e, (now() + interval '3 days')::date, 'Rua Sintética 1019, sala ' || e, gen_random_uuid(),
       (select array_agg(pg_temp.id(v)) from unnest(vagas) v)
  from (values (90, array[31, 32, 33, 34]), (91, array[38, 39]), (92, array[41, 42])) x (e, vagas);
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
  posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente,
  publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), pg_temp.id(e), (select id from public.funcao where nome = 'garçom'), now() + interval '3 days',
       now() + interval '3 days 5 hours', local, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       'Recebe Sintético', 'Traje sintético', obs, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), now()
  from (values (31, 90, 'Rua Sintética 1019, sala 90', 'Observação sintética que expõe'),
               (32, 90, 'Rua Sintética 1019, sala 90', 'Observação sintética que expõe'),
               (33, 90, 'Rua Sintética 1019, sala 90', 'Observação sintética que expõe'),
               (34, 90, 'Rua Sintética 1019, sala 90', 'Outra observação sintética'),
               (35, null, 'Rua Sintética 1019, sala 90', 'Observação sintética que expõe'),
               (36, null, 'Rua Sintética 1019, sala 90', 'Observação sintética que expõe'),
               (37, null, 'Rua Sintética 1019, sala 90', 'Observação sintética que expõe'),
               (38, 91, 'Rua Sintética 1019, sala 91', 'Observação do turno'), (39, 91, 'Rua Sintética 1019, sala 91', 'Observação do turno'),
               (41, 92, 'Rua Sintética 1019, sala 92', 'Observação ocultada à mão'),
               (42, 92, 'Rua Sintética 1019, sala 92', 'Observação ocultada à mão')) x (v, e, local, obs);
update public.vaga set vaga_origem_id = pg_temp.id(31) where id = pg_temp.id(35);
update public.vaga set republicada_de = pg_temp.id(35) where id = pg_temp.id(36);

create function pg_temp.vagas_fora() returns text language sql as $$
  select coalesce(string_agg(right(v.id::text, 2), ' ' order by v.id), '') from public.vaga v
   where v.estabelecimento_id = pg_temp.id(21) and v.local = 'Texto não disponível'
$$;
create function pg_temp.retrato() returns text language sql as $$
  select (select string_agg(concat_ws('|', v.id, v.responsavel_local, v.traje, v.observacoes, v.local), E'\n' order by v.id)
            from public.vaga v where v.estabelecimento_id = pg_temp.id(21))
      || (select string_agg(concat_ws('|', e.id, e.nome, e.local), E'\n' order by e.id) from public.evento e where e.estabelecimento_id = pg_temp.id(21))
$$;
create function pg_temp.denuncia_texto(vaga int, motivo text default 'violencia_mulher') returns text language sql as $$
  select pg_temp.como(11, format('select public.denunciar(alvo_tipo => %L, alvo_id => %L, motivo => %L, relato => %L, chave => gen_random_uuid(),
      conteudo => %L, vaga_id => %L, parece_menor => %L)', 'estabelecimento', pg_temp.id(21), motivo,
    'Relato sintético sobre o texto publicado', 'texto_vaga', pg_temp.id(vaga), 'nao')) ->> 'conteudo_oculto'
$$;
create function pg_temp.oc(vaga int) returns uuid language sql as
  $$ select d.ocorrencia_id from privado.denuncia_detalhe d where d.vaga_id = pg_temp.id(vaga) limit 1 $$;
create function pg_temp.esc(vaga int) returns uuid language sql as
  $$ select e.id from privado.conteudo_escondido e where e.conteudo = 'texto_vaga' and e.referencia = pg_temp.id(vaga) and e.devolvido_em is null $$;
create temp table antes as select pg_temp.retrato() as r;

-- ── G. Caso separado, com a marca da equipe, numa vaga que tem cópias (20261225370000) ──
create function pg_temp.denuncia_crianca(vaga int, conta int) returns jsonb language sql as $$
  select pg_temp.como(conta, format('select public.denunciar(alvo_tipo => %L, alvo_id => %L, motivo => %L, relato => %L, chave => gen_random_uuid(),
      conteudo => %L, vaga_id => %L, parece_menor => %L)', 'estabelecimento', pg_temp.id(21), 'violencia_mulher',
    'Relato sintético sobre o texto publicado', 'texto_vaga', pg_temp.id(vaga), 'sim'))
$$;
-- A palavra que deu certo, ou o código da recusa (pg_temp.tenta só sabe guardar o que é JSON).
create function pg_temp.diz(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return r;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
-- A marca gravada e, se o caso não se soltou, o que ainda falta.
create function pg_temp.marca(vaga int, marca text) returns text language sql as $$
  select pg_temp.diz(format('select concat_ws(%L, r ->> %L, case when r ? %L then %L end, case when r ? %L then %L end) from privado.operacao_marcar_menor(%L, %L, %L, %L) r',
    ' ', 'marca', 'esperando_outro_caso', 'esperando outro caso', 'falta_liberar_com_regra', 'falta liberar', pg_temp.oc(vaga), marca, 'Olhado pela equipe', pg_temp.id(3)))
$$;
create function pg_temp.decide(vaga int, decisao text) returns text language sql as $$
  select pg_temp.diz(format('select case when privado.aplicar_decisao(%L, %L, %L, %L, %L, false, %L) is not null then %L end', pg_temp.oc(vaga), decisao,
    -- O motivo não pode repetir o nome das contas sintéticas.
    'O texto está dentro das regras', pg_temp.id(3), '{}', case when decisao = 'retirar' then 'ofensa' end, 'decidido'))
$$;
-- O que o correio entregaria agora a quem publicou, do registro que guarda o texto.
create function pg_temp.a_quem_publicou(registro uuid) returns text language sql as $$
  select coalesce(string_agg(x.modelo, ' ' order by x.modelo), '-')
    from (select privado.dados_do_email_da_decisao(m.message ->> 'tipo', registro) ->> 'modelo' as modelo
            from pgmq.q_email m where m.message ->> 'escondido_id' = registro::text) x
   where x.modelo is not null
$$;
savepoint antes_da_guarda;
select pg_temp.denuncia_crianca(31, 11);
select is(pg_temp.vagas_fora() || ' · ' || pg_temp.a_quem_publicou(pg_temp.esc(31)), '31 32 33 34 35 36 · -',
  'G1: caso separado, a vaga e as cópias saem na hora e nada vai a quem publicou');
select is(concat_ws(' · ', pg_temp.marca(31, 'indicio'), pg_temp.decide(31, 'manter'), pg_temp.decide(31, 'retirar'),
            pg_temp.vagas_fora(), pg_temp.a_quem_publicou(pg_temp.esc(31))),
  'indicio · caso_separado - · caso_separado - · 31 32 33 34 35 36 · -',
  'G2: com indício não se decide: as cópias seguem fora e o aviso segue preso');
select is(pg_temp.marca(31, 'nao_menor') || ' · ' || pg_temp.vagas_fora(), 'nao_menor · 31 32 33 34 35 36',
  'G3: não sendo menor, o caso volta ao caminho comum, com as cópias ainda fora');
savepoint liberado;
select is(concat_ws(' · ', pg_temp.decide(31, 'manter'), (pg_temp.retrato() = (select r from antes))::text), 'decidido · true',
  'G4: mantido, as cópias voltam junto com o original');
rollback to savepoint liberado;
select is(concat_ws(' · ', pg_temp.decide(31, 'retirar'), pg_temp.vagas_fora()), 'decidido · 31 32 33 34 35 36',
  'G5: retirado, as cópias ficam fora junto com o original');
rollback to savepoint antes_da_guarda;
-- O caso de criança chega por uma cópia: divide o registro, segura o aviso dele e não deixa o original voltar.
select pg_temp.denuncia_texto(31);
select pg_temp.denuncia_crianca(32, 12);
select is(concat_ws(' · ', pg_temp.marca(32, 'indicio'), pg_temp.decide(31, 'manter'), pg_temp.vagas_fora(),
            pg_temp.a_quem_publicou(pg_temp.esc(31))),
  'indicio · caso_separado - · 31 32 33 34 35 36 · -',
  'G6: o caso separado de uma cópia trava o manter do original e segura o aviso');
rollback to savepoint antes_da_guarda;

-- ── A. Na mesma transação da denúncia ────────────────────────────────────────
select is(pg_temp.denuncia_texto(31), 'true', 'A1: a denúncia tira do ar na hora');
select is(pg_temp.vagas_fora(), '31 32 33 34 35 36', 'A2: o endereço sai da vaga, das iguais, das ligadas por origem em toda a cadeia e da que só tem o mesmo endereço');
select is((select v.traje || ' / ' || v.observacoes from public.vaga v where v.id = pg_temp.id(34)), 'Traje sintético / Outra observação sintética',
  'A11: dela sai só o endereço, e o texto fica');
select is((select count(*)::int from public.vaga v where v.id in (select pg_temp.id(n) from unnest(array[31, 32, 33, 35, 36]) n)
             and v.responsavel_local = 'Texto não disponível' and v.observacoes is null and v.traje is null), 5, 'A3: e o texto também');
select is((select e.nome || ' / ' || e.local from public.evento e where e.id = pg_temp.id(90)),
  'Nome do evento não disponível / Texto não disponível', 'A4: nome e endereço do evento saem');
select is((select count(*)::int from public.vaga v where v.id in (select pg_temp.id(n) from unnest(array[31, 32, 33, 35, 36]) n)
             and v.ponto is not null and v.regiao_administrativa = 'Plano Piloto' and v.inicio_em > now() and v.local is not null), 5,
  'A5: ponto, região e horário ficam, e o endereço nunca é nulo');
select is((select bool_and(cumprida) from privado.condicoes_da_denuncia_urgente() where codigo = 'copias'), true, 'A6: a condição está cumprida');
select is(pg_temp.tenta(format('select privado.operacao_moderar_texto(%L, %L, %L, %L)', pg_temp.id(32), 'reexibir', 'ensaio da prova', pg_temp.id(3))),
  'conteudo_em_denuncia vaga_id', 'A7: a cópia não volta pelo comando antes da decisão');
select is((select x ->> 'texto' from jsonb_array_elements(privado.equipe_conteudo(pg_temp.oc(31)) -> 'campos') x where x ->> 'rotulo' = 'Endereço escrito'),
  'Rua Sintética 1019, sala 90', 'A8: quem decide lê o endereço como estava');

-- Denunciar a cópia é denunciar o mesmo conteúdo: entra no mesmo registro, e uma decisão responde as duas.
savepoint antes_da_copia;
select pg_temp.como(12, format('select public.denunciar(alvo_tipo => %L, alvo_id => %L, motivo => %L, relato => %L, chave => gen_random_uuid(),
    conteudo => %L, vaga_id => %L, parece_menor => %L)', 'estabelecimento', pg_temp.id(21), 'violencia_mulher',
  'Relato sintético sobre a vaga que repete o texto', 'texto_vaga', pg_temp.id(32), 'nao'));
select is((select d.escondido_id = pg_temp.esc(31) from privado.denuncia_detalhe d where d.vaga_id = pg_temp.id(32)), true,
  'A9: a denúncia da cópia entra no mesmo registro');
select privado.aplicar_decisao(pg_temp.oc(32), 'manter', 'O texto está dentro das regras', pg_temp.id(3), array[pg_temp.oc(31)], false, null);
select is(pg_temp.retrato(), (select r from antes), 'A10: e o manter dela devolve todas');
rollback to savepoint antes_da_copia;

-- ── B. Devolver repõe tudo ───────────────────────────────────────────────────
savepoint antes_de_devolver;
select privado.devolver_conteudo(pg_temp.esc(31));
select is(pg_temp.retrato(), (select r from antes), 'B1: devolvido, cada vaga e o evento ficam como eram');
-- Um registro anterior a esta migração guarda só o texto da própria vaga e o nome do evento, e continua devolvível.
insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, oculto_em, responsavel_local, traje, observacoes)
select v.id, pg_temp.oc(31), now(), v.responsavel_local, v.traje, v.observacoes from public.vaga v where v.id = pg_temp.id(31);
update public.vaga set responsavel_local = 'Texto não disponível', traje = null, observacoes = null where id = pg_temp.id(31);
update public.evento set nome = 'Nome do evento não disponível' where id = pg_temp.id(90);
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em)
values (pg_temp.id(701), 'texto_vaga', pg_temp.id(31),
        jsonb_build_object('texto', true, 'evento_id', pg_temp.id(90), 'evento_nome', 'Evento Sintético 90'), now());
select privado.devolver_conteudo(pg_temp.id(701));
select is(pg_temp.retrato(), (select r from antes), 'B2: o registro anterior à migração devolve o texto e o nome do evento');
rollback to savepoint antes_de_devolver;

-- ── C. Retirar tira de todas, e diz o que sobrou ─────────────────────────────
select is((pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, regra => %L)', pg_temp.oc(31), 'retirar',
             'O texto expõe uma pessoa', pg_temp.id(3), 'ofensa'))::jsonb #> '{outras_vagas_com_o_mesmo_texto,vagas}'),
  jsonb_build_array(left(pg_temp.id(37)::text, 8)), 'C1: antes de confirmar, diz a outra vaga da casa com o mesmo texto');
select privado.aplicar_decisao(pg_temp.oc(31), 'retirar', 'O texto expõe uma pessoa', pg_temp.id(3), '{}', false, 'ofensa');
select is(pg_temp.vagas_fora(), '31 32 33 34 35 36', 'C2: retirado, segue fora em todas');

create temp table marca as select privado.impressao_do_escondido(pg_temp.esc(31)) as antes;
update privado.conteudo_escondido set original = original || '{"copias": ["00000000-0000-4000-8000-000000000001"]}' where id = pg_temp.esc(31);
select is(privado.impressao_do_escondido(pg_temp.esc(31)), (select antes from marca), 'C3: a lista de cópias não muda a marca do conteúdo');

-- ── D. Texto já ocultado à mão: o endereço e as iguais saem, o texto segue com a equipe ──
select privado.operacao_moderar_texto(pg_temp.id(41), 'ocultar', 'ensaio da prova', pg_temp.id(3));
select pg_temp.denuncia_texto(41);
select is(pg_temp.vagas_fora(), '31 32 33 34 35 36 41 42', 'D1: saem o endereço da ocultada à mão e a vaga igual');
select privado.devolver_conteudo(pg_temp.esc(41));
select is((select string_agg(right(v.id::text, 2) || ' ' || v.responsavel_local || ' ' || v.local, '; ' order by v.id) from public.vaga v
            where v.id in (pg_temp.id(41), pg_temp.id(42))),
  '41 Texto não disponível Rua Sintética 1019, sala 92; 42 Recebe Sintético Rua Sintética 1019, sala 92',
  'D2: devolve o que o automático tirou, e o que a equipe ocultou continua');
select privado.operacao_moderar_texto(pg_temp.id(37), 'ocultar', 'ensaio da prova', pg_temp.id(3));
select pg_temp.denuncia_texto(37);
select is((select v.local from public.vaga v where v.id = pg_temp.id(37)) || ' / ' ||
          pg_temp.tenta(format('select privado.aplicar_decisao(%L, %L, %L, %L, %L, false, null)', pg_temp.oc(37), 'manter',
            'O texto está dentro das regras', pg_temp.id(3), '{}')),
  'Texto não disponível / texto_ocultado_pela_equipe -', 'D3: saindo só o endereço, o manter continua com quem ocultou à mão');
select is(pg_temp.tenta(format('select privado.operacao_moderar_texto(%L, %L, %L, %L)', pg_temp.id(37), 'reexibir', 'ensaio da prova', pg_temp.id(3))),
  'conteudo_em_denuncia vaga_id', 'D4: reexibir à mão recusa enquanto o registro segura o endereço');
select privado.devolver_conteudo(pg_temp.esc(37));
select privado.operacao_moderar_texto(pg_temp.id(37), 'reexibir', 'ensaio da prova', pg_temp.id(3));
select is((select v.responsavel_local || ' / ' || v.local from public.vaga v where v.id = pg_temp.id(37)),
  'Recebe Sintético / Rua Sintética 1019, sala 90', 'D5: devolvido o registro, reexibir repõe o texto e o endereço');

-- ── E. O motivo repetido nos turnos ──────────────────────────────────────────
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + n), v.id, v.inicio_em, v.fim_em, 'confirmada', pg_temp.id(100 + n), now()
  from (values (12, 38), (13, 39)) x (n, vaga) join public.vaga v on v.id = pg_temp.id(x.vaga);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) select pg_temp.id(400 + n), pg_temp.id(300 + n), 15000, 'pendente' from unnest(array[12, 13]) n;
select pg_temp.como(1, format('select public.cancelar_vaga(%L, %L)', pg_temp.id(v), 'Motivo sintético que expõe')) from unnest(array[38, 39]) v;
select pg_temp.como(12, format('select public.denunciar(alvo_tipo => %L, alvo_id => %L, motivo => %L, relato => %L, chave => gen_random_uuid(),
    conteudo => %L, turno_id => %L, parece_menor => %L)', 'estabelecimento', pg_temp.id(21), 'violencia_mulher',
  'Relato sintético sobre o motivo do cancelamento', 'motivo_cancelamento', pg_temp.id(412), 'nao'));
select is((select string_agg(distinct o.motivo, ',') || ' ' || count(*) from public.ocorrencia o join public.posicao p on p.id = o.posicao_id
            where o.tipo = 'cancelamento' and p.vaga_id in (pg_temp.id(38), pg_temp.id(39))), 'Texto não disponível 2',
  'E1: o motivo sai dos dois turnos');
select pg_temp.como(13, format('select public.denunciar(alvo_tipo => %L, alvo_id => %L, motivo => %L, relato => %L, chave => gen_random_uuid(),
    conteudo => %L, turno_id => %L, parece_menor => %L)', 'estabelecimento', pg_temp.id(21), 'violencia_mulher',
  'Relato sintético sobre o motivo repetido no outro turno', 'motivo_cancelamento', pg_temp.id(413), 'nao'));
select is((select count(*)::text || ' ' || count(distinct d.escondido_id) from privado.denuncia_detalhe d where d.conteudo = 'motivo_cancelamento'),
  '2 1', 'E3: a denúncia do motivo repetido entra no mesmo registro');
select privado.devolver_conteudo(e.id) from privado.conteudo_escondido e where e.conteudo = 'motivo_cancelamento' and e.devolvido_em is null;
select is((select string_agg(distinct o.motivo, ',') || ' ' || count(*) from public.ocorrencia o join public.posicao p on p.id = o.posicao_id
            where o.tipo = 'cancelamento' and p.vaga_id in (pg_temp.id(38), pg_temp.id(39))), 'Motivo sintético que expõe 2',
  'E2: e volta aos dois');

-- ── F. O aviso de quem não tem conta: autor nulo, e as mesmas regras ──────────
insert into public.evento (id, estabelecimento_id, nome, data, local, chave, vagas)
values (pg_temp.id(93), pg_temp.id(21), 'Evento Sintético 93', (now() + interval '3 days')::date, 'Rua Sintética 1019, sala 93', gen_random_uuid(),
        array[pg_temp.id(51), pg_temp.id(52)]);
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
  posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente,
  publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), pg_temp.id(93), (select id from public.funcao where nome = 'garçom'), now() + interval '3 days',
       now() + interval '3 days 5 hours', 'Rua Sintética 1019, sala 93', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false,
       false, 'Recebe Sintético', 'Observação do aviso', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), now()
  from unnest(array[51, 52]) v;
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 100, 100, 100, pg_temp.id(3), 'valores de teste');
create temp table aviso as select privado.notificar_conteudo(jsonb_build_object(
    'nome', 'Quiteria Avisante', 'email', 'a1019@aviso.invalid', 'papel', 'vitima', 'motivo', 'conteudo_intimo', 'conteudo', 'texto_vaga',
    'perfil_tipo', 'estabelecimento', 'perfil_nome', 'Casa Sintética 1019', 'relato', 'Relato sintético do aviso', 'chave', gen_random_uuid(),
    'link', 'https://frilabr.com/app/vagas/' || pg_temp.id(51)), '189.6.9.9') as r;
select is((select (o.autor_id is null)::text || ' ' || (select count(*) from public.vaga v where v.id in (pg_temp.id(51), pg_temp.id(52))
             and v.local = 'Texto não disponível') from public.ocorrencia o, aviso where o.id = (r #>> '{corpo,protocolo}')::uuid),
  'true 2', 'F1: o aviso sem conta tira a vaga e a cópia, sem autor');
create temp table aviso_da_copia as select privado.notificar_conteudo(jsonb_build_object(
    'nome', 'Quiteria Avisante', 'email', 'b1019@aviso.invalid', 'papel', 'vitima', 'motivo', 'conteudo_intimo', 'conteudo', 'texto_vaga',
    'perfil_tipo', 'estabelecimento', 'perfil_nome', 'Casa Sintética 1019', 'relato', 'Relato sintético do aviso', 'chave', gen_random_uuid(),
    'link', 'https://frilabr.com/app/vagas/' || pg_temp.id(52)), '189.6.9.10') as r;
select is((select (s.identidade = (select p.identidade from privado.aviso_sem_conta p, aviso a where p.ocorrencia_id = (a.r #>> '{corpo,protocolo}')::uuid))::text
             || ' ' || d.automatico
             from privado.aviso_sem_conta s join privado.denuncia_detalhe d using (ocorrencia_id), aviso_da_copia c
            where s.ocorrencia_id = (c.r #>> '{corpo,protocolo}')::uuid),
  'true ja_escondido', 'F3: o aviso sobre a cópia já fora do ar fala do mesmo conteúdo');
insert into public.ocorrencia (id, tipo, estabelecimento_id, motivo, relato) values (pg_temp.id(801), 'denuncia', pg_temp.id(21), 'outro', 'Relato sem conta.');
insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, separada_em) values (pg_temp.id(801), pg_temp.id(52), now());
select is(pg_temp.tenta(format('select privado.aplicar_decisao(%L, %L, %L, %L, %L, false, null)', (select r #>> '{corpo,protocolo}' from aviso),
    'manter', 'O texto está dentro das regras', pg_temp.id(3), array[(select (r #>> '{corpo,protocolo}')::uuid from aviso_da_copia)])),
  'conteudo_em_denuncia vaga_id', 'F2: e o manter do aviso confere os casos separados, também os sem autor');

select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r,
    unnest(array['privado.vagas_da_mesma_origem(uuid)', 'privado.texto_escrito_na_vaga(uuid)', 'privado.vagas_do_mesmo_texto(uuid)',
                 'privado.esconder_texto_das_vagas(uuid,uuid)', 'privado.devolver_texto_das_vagas(uuid,uuid,jsonb)', 'privado.enderecos_do_arquivo(uuid,jsonb)',
                 'privado.esconder_copias_do_motivo(uuid,text)', 'privado.outras_vagas_com_o_texto(uuid)']) f
    where has_function_privilege(r, f, 'execute')), 'as funções novas não se chamam de fora');

select * from finish();
rollback;
