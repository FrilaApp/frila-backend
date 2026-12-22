-- 971_moderacao_tentativas.sql
--
-- Envios da foto ao provedor de moderação (20261223110000): até 3 quando ele falha, com espera de 2 e 10 minutos; depois,
-- nao_publicada/nao_analisada. Nova análise dá um envio extra, 4 no total. Teto mensal e parada não gastam nem encerram.
-- A parada conta fotos diferentes. Foto anterior à migração não muda sozinha: só por lista explícita, tudo ou nada.
-- Massa sintética; o arquivo desfaz tudo no rollback.

begin;
select plan(54);

insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local "frila.agora" = '2026-12-23 12:00:00+00';
set local frila.agendador_secret = '';
set local client_min_messages = error;
delete from pgmq.q_moderacao_midia;
delete from privado.alerta_emitido where codigo like 'moderacao_parada_%';
update privado.moderacao_controle set parada = false, falhas_seguidas = 0;

-- Uma conta por foto: só cabe uma foto em análise por dono.
create function pg_temp.f(n integer) returns uuid language sql immutable as $$
  select ('c9710000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.f(n), 'profissional', 'Conta 971', '+5561999710' || lpad(n::text, 3, '0'), 'c971-' || n || '@test.invalid',
       '1990-01-01', '1.0', '2026-09-20 12:00:00-03' from generate_series(1, 20) n;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.f(n), pg_temp.f(n), 'profissional', 'foto_perfil', 'perfil/971-' || n || '.jpg', 'image/jpeg', 1000, 'em_analise'
  from generate_series(1, 20) n;

create function pg_temp.enfileirar(n integer) returns bigint language sql as $$
  select pgmq.send('moderacao_midia', jsonb_build_object('midia_id', pg_temp.f(n))) $$;
create function pg_temp.msg(n integer) returns bigint language sql as $$
  select max(msg_id) from pgmq.q_moderacao_midia where message->>'midia_id' = pg_temp.f(n)::text $$;
create function pg_temp.reservar(n integer, extra boolean default false, teto integer default 5000) returns text language sql as $$
  select resultado from privado.reservar_envio_da_foto(pg_temp.f(n), extra, 'azure', '2099-08', teto, 80) $$;
create function pg_temp.falhar(n integer, extra boolean default false, tipo text default 'provedor') returns text language sql as $$
  select parada || '/' || avisar || '/' || encerrada
    from privado.registrar_falha_da_foto(pg_temp.f(n), coalesce(pg_temp.msg(n), 0), extra, tipo) $$;
create function pg_temp.foto(n integer) returns text language sql as $$
  select estado || '/' || coalesce(motivo_recusa, '-') from privado.midia where id = pg_temp.f(n) $$;
create function pg_temp.envios(n integer) returns integer language sql as $$
  select count(*)::int from privado.moderacao_chamada where midia_id = pg_temp.f(n) $$;
-- Espera marcada para a mensagem, em segundos, com folga de 5 s para o tempo do próprio teste.
create function pg_temp.espera(n integer) returns integer language sql volatile as $$
  select (round(extract(epoch from vt - clock_timestamp()) / 10) * 10)::int
    from pgmq.q_moderacao_midia where msg_id = pg_temp.msg(n) $$;

-- ── 1. Fechamento ─────────────────────────────────────────────────────────────
select ok(has_function_privilege('service_role', f, 'execute') and not has_function_privilege('authenticated', f, 'execute')
          and not has_function_privilege('anon', f, 'execute'), 'só o service_role executa ' || f)
  from unnest(array['privado.reservar_envio_da_foto(uuid,boolean,text,text,integer,integer)',
    'privado.registrar_falha_da_foto(uuid,bigint,boolean,text)', 'privado.registrar_veredito_da_foto(uuid)',
    'privado.conferir_fotos_presas(uuid[])', 'privado.encerrar_fotos_presas(uuid[])']) f;
select ok(not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'),
  'o app não executa ' || f)
  from unnest(array['privado.foto_tem_envio_disponivel(uuid,boolean)', 'privado.encerrar_foto_sem_analise(uuid)']) f;

-- ── 2. Três envios, com espera, e o fim ───────────────────────────────────────
select pg_temp.enfileirar(1);
select is(pg_temp.reservar(1), 'ok', 'primeiro envio');
select is(pg_temp.reservar(1), 'em_andamento', 'outra execução não envia em dobro enquanto o primeiro não termina');
select is(pg_temp.falhar(1), 'false/false/false', 'primeira falha não para nem encerra');
select is(pg_temp.espera(1), 120, 'espera de 2 minutos');
select is(pg_temp.reservar(1), 'ok', 'segundo envio');
select pg_temp.falhar(1);
select is(pg_temp.espera(1), 600, 'espera de 10 minutos');
select is(pg_temp.reservar(1), 'ok', 'terceiro envio');
select is(pg_temp.foto(1), 'em_analise/-', 'até aqui a foto segue em análise');
select is(pg_temp.falhar(1), 'false/false/true', 'a terceira falha encerra a foto e não para a moderação');
select is(pg_temp.foto(1), 'nao_publicada/nao_analisada', 'com o estado final do contrato');
select is(pg_temp.msg(1), null, 'e fora da fila');
select is((select falhas_seguidas from privado.moderacao_controle), 1, 'três falhas da mesma foto contam como uma');
select throws_ok($$ update privado.moderacao_chamada set desfecho = 'outro' $$, '23514', null,
  'moderacao_chamada_desfecho: valor fora da lista é recusado');

-- ── 3. Nova análise: um envio extra ───────────────────────────────────────────
update privado.midia set estado = 'em_analise', motivo_recusa = null, nova_analise_pedida_em = privado.agora()
 where id = pg_temp.f(1);
select pg_temp.enfileirar(1);
select is(pg_temp.reservar(1, true), 'ok', 'nova análise ganha o quarto envio');
select is(pg_temp.falhar(1, true), 'false/false/true', 'se ele falha, encerra sem nova tentativa');
update privado.midia set estado = 'em_analise', motivo_recusa = null where id = pg_temp.f(1);
select is(pg_temp.reservar(1, true), 'esgotada', 'não há quinto envio');
select is(pg_temp.foto(1), 'nao_publicada/nao_analisada', 'e a foto é encerrada');
select is(pg_temp.envios(1), 4, 'quatro envios no total');

-- ── 4. Só se repete o que falhou ──────────────────────────────────────────────
select pg_temp.reservar(2);
select privado.registrar_veredito_da_foto(pg_temp.f(2));
select is((select falhas_seguidas from privado.moderacao_controle), 0, 'veredito zera as falhas');
select is(pg_temp.reservar(2), 'esgotada', 'envio com veredito não se repete');
select pg_temp.reservar(3);
set local "frila.agora" = '2026-12-23 12:03:00+00';
select is(pg_temp.reservar(3), 'esgotada', 'envio sem desfecho conhecido também não');
select is(pg_temp.envios(3), 1, 'e nada mais é gasto');

-- ── 5. Teto mensal e parada não gastam nem encerram ───────────────────────────
select is(pg_temp.reservar(4, false, 0), 'teto_mensal', 'teto do mês');
select is(pg_temp.foto(4) || '/' || pg_temp.envios(4), 'em_analise/-/0', 'não encerra nem gasta');
select pg_temp.reservar(10);
select is(pg_temp.falhar(10, false, 'imagem'), 'false/false/false', 'arquivo recusado não para');
select is((select falhas_seguidas from privado.moderacao_controle), 0, 'nem conta para a parada');

select pg_temp.reservar(5);
select pg_temp.falhar(5);
select pg_temp.reservar(5);
select pg_temp.falhar(5);
select pg_temp.reservar(5);
select pg_temp.reservar(6);
select pg_temp.reservar(7);
select pg_temp.falhar(6);
select is(pg_temp.falhar(7), 'true/true/false', 'a terceira foto diferente para a moderação, com um aviso');
select is(pg_temp.falhar(5), 'true/false/false', 'falha que chega com a moderação parada não avisa nem encerra');
select is(pg_temp.foto(5), 'em_analise/-', 'mesmo sendo o terceiro envio da foto');
select is(pg_temp.reservar(4), 'parada', 'parada não reserva');
update privado.moderacao_controle set parada = false, falhas_seguidas = 0;
select is(pg_temp.reservar(5), 'esgotada', 'religada, a foto sem envio disponível é encerrada');
select pg_temp.reservar(8);
select is(pg_temp.falhar(8), 'false/false/false', 'religar recomeça a conta das fotos');
select pg_temp.reservar(9);
select is(pg_temp.falhar(9, false, 'configuracao'), 'true/true/false', 'credencial recusada para na hora');
select is((select parada_motivo from privado.moderacao_controle), 'configuracao_invalida', 'com o motivo certo');
select throws_ok($$ select pg_temp.falhar(9, false, 'outro') $$, '22023', 'tipo_invalido', 'tipo desconhecido é recusado');

-- ── 6. Fotos anteriores à migração: 11 a 13 ───────────────────────────────────
update privado.moderacao_controle set parada = false, falhas_seguidas = 0;
insert into privado.moderacao_chamada (midia_id, provedor, mes, criado_em)
select pg_temp.f(n), 'azure', '2099-07', '2026-12-10 12:00:00+00' from generate_series(11, 13) n;
select pg_temp.enfileirar(n) from generate_series(11, 13) n;
select is(pg_temp.reservar(11), 'limite_foto', 'foto presa antiga não ganha envio');
select is(pg_temp.foto(11) || '/' || (pg_temp.msg(11) is not null), 'em_analise/-/true', 'nem muda de estado ou sai da fila');
select is(pg_temp.reservar(13, true), 'ok', 'mas a nova análise pedida pela pessoa vale para ela');

-- ── 7. Encerrar por lista explícita ───────────────────────────────────────────
select throws_ok($$ select privado.encerrar_fotos_presas(array[pg_temp.f(11)]) $$, '55000', 'moderacao_ligada',
  'só com a moderação parada');
select privado.parar_moderacao();
select throws_ok($$ select privado.encerrar_fotos_presas('{}') $$, '22023', 'lista_obrigatoria', 'lista vazia é recusada');
select is((select array_agg(midia_id order by midia_id) from privado.conferir_fotos_presas()
            where midia_id between pg_temp.f(1) and pg_temp.f(20)),
  array[pg_temp.f(11), pg_temp.f(12)] || pg_temp.f(13), 'sem lista, mostra as candidatas');
select is((select string_agg(situacao, '; ' order by midia_id)
             from privado.conferir_fotos_presas(array[pg_temp.f(1), pg_temp.f(4), pg_temp.f(11), pg_temp.f(13), pg_temp.f(99)])),
  'recusada: não está em análise; recusada: ainda tem envio disponível; encerrar; recusada: envio em andamento; recusada: foto não encontrada',
  'com lista, mostra a situação de cada uma');
select throws_ok($$ select privado.encerrar_fotos_presas(array[pg_temp.f(11), pg_temp.f(4)]) $$, '55000', 'foto_recusada',
  'uma foto recusada derruba a lista');
select is(pg_temp.foto(11), 'em_analise/-', 'e nenhuma muda');
select is(privado.encerrar_fotos_presas(array[pg_temp.f(11), pg_temp.f(11)]), 1, 'encerra a lista conferida');
select is(pg_temp.foto(11) || '/' || (pg_temp.msg(11) is null), 'nao_publicada/nao_analisada/true', 'com o estado final, fora da fila');
select is(pg_temp.foto(12), 'em_analise/-', 'e a presa que não estava na lista não muda');

select * from finish();
rollback;
