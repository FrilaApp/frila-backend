-- 971_moderacao_tentativas.sql
--
-- Envios da foto ao provedor de moderação (20261223110000): até 3 quando ele falha, com espera de 2 e 10 minutos; depois,
-- nao_publicada/nao_analisada. Nova análise dá um envio extra, 4 no total. Teto mensal e parada não gastam nem encerram.
-- A parada conta fotos diferentes. Sem resposta boa recente do provedor, uma execução testa antes de a foto ser baixada, e
-- teste falho põe todas em espera. O veredito fica guardado até a foto ser gravada. Foto anterior à migração não muda sozinha: só por lista explícita, tudo ou nada.
-- Massa sintética; o arquivo desfaz tudo no rollback.

begin;
select plan(115);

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
create function pg_temp.liberar(n integer, extra boolean default false, teto integer default 5000) returns text language sql as $$
  select resultado from privado.liberar_analise_da_foto(pg_temp.f(n), extra, 'azure', '2099-08', teto, 80) $$;
create function pg_temp.sonda(r text) returns text language sql as $$
  select parada || '/' || avisar from privado.registrar_sonda_moderacao(r) $$;
create function pg_temp.veredito(n integer) returns void language sql as $$
  select privado.registrar_veredito_da_foto(pg_temp.f(n), true, repeat('a', 64), repeat('b', 64)) $$;
create function pg_temp.guardado(n integer) returns boolean language sql as $$
  select exists (select 1 from privado.moderacao_veredito where midia_id = pg_temp.f(n)) $$;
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
    'privado.registrar_falha_da_foto(uuid,bigint,boolean,text)', 'privado.registrar_veredito_da_foto(uuid,boolean,text,text)',
    'privado.descartar_veredito_da_foto(uuid)', 'privado.registrar_sonda_moderacao(text)', 'privado.adiar_foto(bigint,text)',
    'privado.liberar_analise_da_foto(uuid,boolean,text,text,integer,integer)',
    'privado.conferir_fotos_presas(uuid[])', 'privado.encerrar_fotos_presas(uuid[])']) f;
select ok(not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'),
  'o app não executa ' || f)
  from unnest(array['privado.foto_tem_envio_disponivel(uuid,boolean)', 'privado.encerrar_foto_sem_analise(uuid)',
    'privado.impedimento_de_envio(uuid,boolean)', 'privado.apagar_veredito_da_foto()']) f;
select ok(not has_table_privilege('authenticated', 'privado.moderacao_veredito', 'select')
          and not has_table_privilege('anon', 'privado.moderacao_veredito', 'select'), 'o app não lê os vereditos');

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
select is(pg_temp.falhar(1, true), 'false/false/true', 'se ele falha, sai da fila sem nova tentativa');
select is(pg_temp.foto(1) || '/' || (pg_temp.msg(1) is null), 'em_analise/-/true', 'sem ser encerrada: a foto espera uma pessoa');
select is(pg_temp.reservar(1, true), 'esgotada', 'não há quinto envio');
select is(pg_temp.foto(1), 'em_analise/-', 'e a foto continua esperando');
select is(pg_temp.envios(1), 4, 'quatro envios no total');

-- ── 4. Só se repete o que falhou ──────────────────────────────────────────────
select 'preparo: ' || pg_temp.reservar(2);
select pg_temp.veredito(2);
select is((select falhas_seguidas from privado.moderacao_controle), 0, 'veredito zera as falhas');
select is(pg_temp.reservar(2) || '/' || pg_temp.foto(2), 'em_andamento/em_analise/-',
  'com veredito guardado, outra execução não envia nem encerra a foto');
update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada' where id = pg_temp.f(2);
select is(pg_temp.guardado(2), false, 'midia_apaga_veredito: o veredito some quando a foto sai de em_analise');
update privado.midia set estado = 'em_analise', motivo_recusa = null where id = pg_temp.f(2);
select is(pg_temp.reservar(2), 'esgotada', 'envio com veredito não se repete');
select 'preparo: ' || pg_temp.reservar(3);
set local "frila.agora" = '2026-12-23 12:03:00+00';
select is(pg_temp.reservar(3), 'esgotada', 'envio sem desfecho conhecido também não');
select is(pg_temp.envios(3), 1, 'e nada mais é gasto');

-- ── 5. Teto mensal e parada não gastam nem encerram ───────────────────────────
select is(pg_temp.reservar(4, false, 0), 'teto_mensal', 'teto do mês');
select is(pg_temp.foto(4) || '/' || pg_temp.envios(4), 'em_analise/-/0', 'não encerra nem gasta');
select 'preparo: ' || pg_temp.reservar(10);
select is(pg_temp.falhar(10, false, 'imagem'), 'false/false/false', 'arquivo recusado não para');
select is((select falhas_seguidas from privado.moderacao_controle), 0, 'nem conta para a parada');

select 'preparo: ' || pg_temp.reservar(5);
select pg_temp.falhar(5);
select 'preparo: ' || pg_temp.reservar(5);
select pg_temp.falhar(5);
select 'preparo: ' || pg_temp.reservar(5);
select 'preparo: ' || pg_temp.reservar(6);
select 'preparo: ' || pg_temp.reservar(7);
select pg_temp.falhar(6);
select is(pg_temp.falhar(7), 'true/true/false', 'a terceira foto diferente para a moderação, com um aviso');
select is(pg_temp.falhar(5), 'true/false/false', 'falha que chega com a moderação parada não avisa nem encerra');
select is(pg_temp.foto(5), 'em_analise/-', 'mesmo sendo o terceiro envio da foto');
select is(pg_temp.reservar(4), 'parada', 'parada não reserva');
update privado.moderacao_controle set parada = false, falhas_seguidas = 0;
select is(pg_temp.reservar(5), 'esgotada', 'religada, a foto sem envio disponível é encerrada');
select 'preparo: ' || pg_temp.reservar(8);
select is(pg_temp.falhar(8), 'false/false/false', 'religar recomeça a conta das fotos');
select 'preparo: ' || pg_temp.reservar(9);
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
  array[pg_temp.f(1), pg_temp.f(11), pg_temp.f(12)] || pg_temp.f(13), 'sem lista, mostra as candidatas');
select is((select string_agg(situacao, '; ' order by midia_id)
             from privado.conferir_fotos_presas(array[pg_temp.f(1), pg_temp.f(4), pg_temp.f(11), pg_temp.f(13), pg_temp.f(99)])),
  'recusada: nova análise pedida, espera uma pessoa; recusada: ainda tem envio disponível; encerrar; recusada: envio em andamento; recusada: foto não encontrada',
  'com lista, mostra a situação de cada uma');
select throws_ok($$ select privado.encerrar_fotos_presas(array[pg_temp.f(11), pg_temp.f(4)]) $$, '55000', 'foto_recusada',
  'uma foto recusada derruba a lista');
select is(pg_temp.foto(11), 'em_analise/-', 'e nenhuma muda');
select is(privado.encerrar_fotos_presas(array[pg_temp.f(11), pg_temp.f(11)]), 1, 'encerra a lista conferida');
select is(pg_temp.foto(11) || '/' || (pg_temp.msg(11) is null), 'nao_publicada/nao_analisada/true', 'com o estado final, fora da fila');
select is(pg_temp.foto(12), 'em_analise/-', 'e a presa que não estava na lista não muda');

-- ── 8. Testar o provedor antes de baixar ──────────────────────────────────────
set local "frila.agora" = '2026-12-23 13:00:00+00';
set local frila.agendador_secret = 'segredo-971';
update privado.moderacao_controle
   set parada = false, falhas_seguidas = 0, testes_falhos = 0, espera_ate = null, sonda_em = null, servico_ok_em = null;
delete from privado.alerta_emitido where codigo like 'moderacao_parada_%';
create temp table antes as select count(*) as n from privado.moderacao_chamada;
select pg_temp.enfileirar(14);

select is(pg_temp.liberar(12), 'limite_foto', 'foto presa não provoca teste');
select is(pg_temp.liberar(14, false, 0), 'teto_mensal', 'teto do mês também não');
select is((select count(*) from privado.moderacao_chamada), (select n from antes), 'e nenhum dos dois gasta cota');
select is(pg_temp.liberar(14), 'testar', 'sem resposta boa recente, a primeira execução testa');
select is(pg_temp.liberar(15), 'em_espera', 'a segunda espera o teste da primeira');
select is((select count(*) from privado.moderacao_chamada), (select n + 1 from antes), 'um teste só, contado no teto do mês');
select is(pg_temp.envios(14), 0, 'e não no envio da foto');
set local "frila.agora" = '2026-12-23 13:02:01+00';
select is(pg_temp.liberar(14), 'testar', 'teste de execução que morreu vence em 2 minutos');

select is(pg_temp.sonda('falha'), 'false/false', 'o primeiro teste falho não para');
select is(pg_temp.liberar(14), 'em_espera', 'mas põe todas as fotos em espera');
select is((select espera_ate - privado.agora() from privado.moderacao_controle), interval '2 minutes', 'de 2 minutos');
select is(privado.disparar_moderar_midia(), null, 'na espera, nem cron nem gatilho chamam a função');
set local "frila.agora" = '2026-12-23 13:04:02+00';
select isnt(privado.disparar_moderar_midia(), null, 'passada a espera, chamam');
select is(pg_temp.liberar(14), 'testar', 'e a foto provoca novo teste');
select pg_temp.sonda('falha');
select is((select espera_ate - privado.agora() from privado.moderacao_controle), interval '10 minutes', 'a segunda espera é de 10 minutos');
select is(pg_temp.sonda('falha'), 'true/true', 'o terceiro teste falho para, com um aviso');
select is((select parada_motivo || '/' || falhas_seguidas from privado.moderacao_controle), 'falhas_do_provedor/0',
  'teste falho não entra na conta das fotos');
select is(pg_temp.sonda('falha'), 'true/false', 'parada, não avisa de novo');

update privado.moderacao_controle set teste_ok_em = privado.agora();
select cron.alter_job((select jobid from cron.job where jobname = 'processar_fila_moderacao_midia'), active := false);
select throws_ok($$ select privado.religar_moderacao('Teste 971') $$, '55000', 'agendador_pausado',
  'com o agendador inativo, não religa');
select cron.unschedule('processar_fila_moderacao_midia');
select throws_ok($$ select privado.religar_moderacao('Teste 971') $$, '55000', 'agendador_pausado',
  'nem com o agendador ausente');
select ok((select parada and teste_ok_em is not null from privado.moderacao_controle), 'e a recusa não gasta o teste');
select cron.schedule('processar_fila_moderacao_midia', '* * * * *', 'select privado.disparar_moderar_midia()');
select lives_ok($$ select privado.religar_moderacao('Teste 971') $$, 'o teste manual vale mesmo durante a espera');
select ok((select testes_falhos = 0 and espera_ate is null and sonda_em is null and servico_ok_em is null
             from privado.moderacao_controle), 'religar zera a espera e os testes falhos');
select is(pg_temp.sonda('configuracao'), 'true/true', 'credencial recusada no teste para na hora');
select throws_ok($$ select pg_temp.sonda('outro') $$, '22023', 'resultado_invalido', 'resultado desconhecido é recusado');

update privado.moderacao_controle set parada = false, falhas_seguidas = 1, fotos_com_falha = array[pg_temp.f(20)], testes_falhos = 2;
select pg_temp.sonda('sucesso');
select ok((select testes_falhos = 0 and falhas_seguidas = 1 and teste_ok_em is null from privado.moderacao_controle),
  'teste bom zera só os testes falhos e não vale para religar');
select is(pg_temp.liberar(14), 'seguir', 'e libera as fotos');
select 'preparo: ' || pg_temp.reservar(15);
select pg_temp.falhar(15, false, 'imagem');
select is(pg_temp.liberar(14), 'seguir', 'recusa do arquivo não exige novo teste');
select 'preparo: ' || pg_temp.reservar(16);
select pg_temp.falhar(16);
select is(pg_temp.liberar(14), 'testar', 'queda do provedor numa foto exige');
select pg_temp.sonda('sucesso');
set local "frila.agora" = '2026-12-23 13:19:02+00';
select is(pg_temp.liberar(14), 'testar', 'a resposta boa vale por 15 minutos');
select pg_temp.sonda('sucesso');

-- ── 9. Veredito guardado e adiamento ──────────────────────────────────────────
select 'preparo: ' || pg_temp.reservar(18);
select pg_temp.veredito(18);
select is(pg_temp.guardado(18), true, 'o veredito fica guardado');
select is((select situacao from privado.conferir_fotos_presas(array[pg_temp.f(18)])), 'recusada: já tem veredito, falta gravar',
  'e a foto não pode ser encerrada à mão');
select throws_ok($$ update privado.moderacao_veredito set hash_entrada = 'x' $$, '23514', null, 'moderacao_veredito_hash_entrada');
select throws_ok($$ update privado.moderacao_veredito set hash_saida = 'x' $$, '23514', null, 'moderacao_veredito_hash_saida');
select privado.descartar_veredito_da_foto(pg_temp.f(18));
select is(pg_temp.guardado(18) || '/' || pg_temp.reservar(18) || '/' || pg_temp.envios(18), 'false/ok/2',
  'descartado, a foto é analisada de novo, e o envio conta');
update privado.midia set estado = 'removida' where id = pg_temp.f(18);
select pg_temp.veredito(18);
select is(pg_temp.guardado(18), false, 'foto que saiu da análise não ganha veredito');

select pg_temp.enfileirar(19);
select privado.adiar_foto(pg_temp.msg(19), 'storage');
select is(pg_temp.espera(19), 120, 'Storage fora: 2 minutos na primeira');
update pgmq.q_moderacao_midia set read_ct = 3 where msg_id = pg_temp.msg(19);
select privado.adiar_foto(pg_temp.msg(19), 'storage');
select is(pg_temp.espera(19), 1800, '30 na terceira');
update pgmq.q_moderacao_midia set read_ct = 40 where msg_id = pg_temp.msg(19);
select privado.adiar_foto(pg_temp.msg(19), 'storage');
select is(pg_temp.espera(19), 3600, 'e no máximo 60');
select privado.adiar_foto(pg_temp.msg(19), 'memoria');
select is(pg_temp.espera(19), 21600, 'foto que não cabe na memória espera 6 horas');
select throws_ok($$ select privado.adiar_foto(1, 'outro') $$, '22023', 'motivo_invalido', 'motivo desconhecido é recusado');

-- ── 10. A função cai depois da reserva: caminho inteiro, até a nova análise ───
update privado.configuracao_app set foto_de_perfil = true;
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.f(17), 'role', 'authenticated')::text, true);
set local "frila.agora" = '2026-12-23 14:00:00+00';
select pg_temp.sonda('sucesso');
select pg_temp.enfileirar(17);
select is(pg_temp.liberar(17) || '/' || pg_temp.reservar(17), 'seguir/ok', 'a foto é reservada, e a função cai sem registrar nada');
set local "frila.agora" = '2026-12-23 14:01:00+00';
select is(pg_temp.liberar(17) || '/' || pg_temp.foto(17), 'em_andamento/em_analise/-', 'com 1 minuto, espera');
set local "frila.agora" = '2026-12-23 14:02:01+00';
select is(pg_temp.liberar(17), 'esgotada', 'passados 2 minutos, encerra sem novo envio');
select is(pg_temp.foto(17) || '/' || (pg_temp.msg(17) is null), 'nao_publicada/nao_analisada/true', 'a foto não fica presa e sai da fila');

select is(public.pedir_nova_analise_midia(pg_temp.f(17))->>'estado', 'em_analise', 'a pessoa pode pedir nova análise');
select is((select message->>'reanalise' from pgmq.q_moderacao_midia where msg_id = pg_temp.msg(17)), 'true', 'que volta à fila com o envio extra');
select is(pg_temp.liberar(17, true) || '/' || pg_temp.reservar(17, true), 'seguir/ok', 'e o envio extra é reservado');
set local "frila.agora" = '2026-12-23 14:04:02+00';
select is(pg_temp.liberar(17, true), 'esgotada', 'se a função cai de novo, desiste');
select is(pg_temp.foto(17) || '/' || pg_temp.envios(17) || '/' || (pg_temp.msg(17) is null), 'em_analise/-/2/true',
  'com dois envios no total, fora da fila e sem encerrar');
select is(public.pedir_nova_analise_midia(pg_temp.f(17))->>'estado', 'em_analise', 'e um segundo pedido não gera outra análise');

select * from finish();
rollback;
