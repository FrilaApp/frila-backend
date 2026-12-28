-- 997_prazo_da_nova_analise.sql
--
-- A foto com nova análise pedida espera (20261225170000): a linha do tempo inteira. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-997';
-- A limpeza da casa com CPF e caso aberto guarda o número embaralhado (20261225300000): precisa da chave.
select vault.create_secret('chave-inventada-997', 'documento_pepper');
select plan(69);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('99700000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-03-01 12:00:00');
-- Contas 1 a 6 são de profissionais; a 7 é de quem tem uma casa sozinho.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n = 7 then 'contratante' else 'profissional' end)::public.perfil_conta,
       'Conta sintética zq', 'c997-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from generate_series(1, 7) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(1, 6) n;
-- O documento é da família reservada de noves, que não passa na validação (a mesma do teste 979).
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(207), 'Casa Sintética 997', '99999999999900', 'food_service', 'Rua Sintética 997', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(7), pg_temp.id(207), 'administrador');
update privado.configuracao_app set foto_de_perfil = true;
-- Sete fotos recusadas às 11:00.
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado, motivo_recusa, criado_em, atualizado_em)
select pg_temp.id(500 + n), pg_temp.id(n), case when n = 7 then pg_temp.id(207) end,
       case when n = 7 then 'estabelecimento' else 'profissional' end, 'foto_perfil', 'perfil/997-' || n || '.jpg', 'image/jpeg', 1000,
       'recusada', 'foto_inadequada', '2027-03-01 11:00:00+00', '2027-03-01 11:00:00+00' from generate_series(1, 7) n;
-- Toda recusa veio de um envio com veredito.
insert into privado.moderacao_chamada (midia_id, provedor, mes, tentativa, desfecho, criado_em)
select pg_temp.id(500 + n), 'local', '2027-03', 1, 'veredito', '2027-03-01 11:00:00+00' from generate_series(1, 7) n;
create function pg_temp.pedir(n int) returns text language plpgsql as $$
declare r text; alvo uuid := pg_temp.id(500 + n);
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := public.pedir_nova_analise_midia(alvo) ->> 'estado';
  reset role;
  return r;
end $$;
create function pg_temp.m(n int) returns text language sql as
  $$ select estado || ' ' || coalesce(to_char(expurgo_ate at time zone 'UTC', 'DD HH24:MI'), 'sem prazo') from privado.midia where id = pg_temp.id(500 + n) $$;
create function pg_temp.na_fila(n int) returns int language sql as
  $$ select count(*)::int from pgmq.q_moderacao_midia where message ->> 'midia_id' = pg_temp.id(500 + n)::text $$;
-- Roda o vigia e devolve os avisos de nova análise que saíram agora, "codigo=contagem".
create function pg_temp.vigia() returns text language plpgsql as $$
declare r text;
begin
  delete from pgmq.q_email;
  perform privado.verificar_saude();
  select coalesce(string_agg((message ->> 'codigo') || '=' || (message ->> 'valor'), ' ' order by message ->> 'codigo'), '-') into r
    from pgmq.q_email where message ->> 'codigo' like 'nova_analise%';
  return r;
end $$;

select is(array(select pg_temp.pedir(n) from generate_series(1, 7) n), array_fill('em_analise'::text, array[7]), 'partida: sete pedidos de nova análise');
select is(array[pg_temp.m(1), (select to_char(recusa_expurgo_ate at time zone 'UTC', 'DD HH24:MI') from privado.midia where id = pg_temp.id(501))],
          array['em_analise sem prazo', '02 11:00'], 'A1 o prazo fica suspenso, e o da recusa é guardado');

-- A conta 5 apaga a foto; a 6 (profissional) e a 7 (dona da casa) são excluídas, com a análise pendente.
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(5), 'role', 'authenticated')::text, true);
select public.remover_midia(pg_temp.id(505));
select is(array[split_part(pg_temp.m(5), ' ', 1), (select count(*)::text from pgmq.q_expurgo_midia where message ->> 'verificacao_id' = pg_temp.id(505)::text and vt <= clock_timestamp())],
          array['removida', '1'], 'B1 apagada pela própria pessoa: vai para o apagamento na hora');
select 'preparo: ' || (privado.excluir_conta(pg_temp.id(n)) ->> 'turnos_cancelados') from unnest(array[6, 7]) n;
select set_config('privado.retencao', 'off', true);
-- Excluída a conta, o pedido se encerra e o prazo vence na hora (20261225180000).
select is(pg_temp.m(6), 'em_analise 01 12:00', 'B2 conta excluída: o prazo vence na hora');
select is(pg_temp.m(7), 'em_analise 01 12:00', 'B3 foto da casa que ficou sem membros: também');

-- 25 horas depois da recusa a rotina roda: só as duas saem.
select pg_temp.agora('2027-03-02 11:30:00');
select is(privado.expurgar_midias_recusadas(), 2, 'C1 passadas 24 horas da recusa, a rotina apaga só duas');
select is(array[split_part(pg_temp.m(6), ' ', 1), split_part(pg_temp.m(7), ' ', 1), split_part(pg_temp.m(1), ' ', 1)],
          array['expurgada', 'expurgada', 'em_analise'], 'C2 as da exclusão, e não a que espera');

-- Avisos: 24 horas de espera, contadas do pedido, e uma vez só.
select pg_temp.agora('2027-03-02 11:59:00');
select is(pg_temp.vigia(), '-', 'D1 antes de 24 horas, nada');
select pg_temp.agora('2027-03-02 12:01:00');
select is(pg_temp.vigia(), 'nova_analise_24h=4', 'D2 com 24 horas, o aviso, com a contagem');
select pg_temp.agora('2027-03-02 15:00:00');
select is(pg_temp.vigia(), '-', 'D3 a mesma foto não avisa de novo');

-- A nova análise automática de uma delas falha: a foto não é encerrada, sai da fila e espera uma pessoa.
select privado.encerrar_foto_sem_analise(pg_temp.id(503));
select is(array[pg_temp.m(3), pg_temp.na_fila(3)::text], array['em_analise sem prazo', '0'], 'E1 falha da nova análise não encerra a foto');
select is((select situacao from privado.conferir_fotos_presas(array[pg_temp.id(503)])), 'recusada: ainda tem envio disponível',
          'E2 sem o envio extra registrado, ela ainda pode ser enviada');

-- 5º dia: 96 horas do pedido.
select pg_temp.agora('2027-03-05 12:01:00');
select is(pg_temp.vigia(), 'nova_analise_5_dias=4', 'F1 no 5º dia, o segundo aviso');
select pg_temp.agora('2027-03-05 15:00:00');
select is(pg_temp.vigia(), '-', 'F2 e uma vez só');

-- Teto: 7 dias corridos. Nada é apagado, a foto sai da fila automática e o aviso se repete por dia.
select pg_temp.agora('2027-03-08 11:59:00');
select is(pg_temp.vigia(), '-', 'G1 antes do teto, nada');
select is(privado.foto_tem_envio_disponivel(pg_temp.id(504), true), true, 'G2 antes do teto ainda pode ser enviada');
select pg_temp.agora('2027-03-08 12:01:00');
select is(pg_temp.vigia(), 'nova_analise_espera_pessoa=4', 'G3 no teto, o aviso de que uma pessoa decide');
select is(privado.foto_tem_envio_disponivel(pg_temp.id(504), true), false, 'G4 e não vai mais ao provedor');
select is(privado.impedimento_de_envio(pg_temp.id(504), true), 'esgotada', 'G5 a fila automática desiste dela');
select is(array[pg_temp.m(4), pg_temp.na_fila(4)::text], array['em_analise sem prazo', '0'], 'G6 sem encerrar nem pôr prazo');
select is((select situacao from privado.conferir_fotos_presas(array[pg_temp.id(504)])), 'recusada: nova análise pedida, espera uma pessoa',
          'G7 a lista das presas diz que espera uma pessoa');
select pg_temp.agora('2027-03-09 11:00:00');
select is(pg_temp.vigia(), '-', 'G8 no mesmo dia não repete');
select pg_temp.agora('2027-03-09 12:02:00');
select is(pg_temp.vigia(), 'nova_analise_espera_pessoa=4', 'G9 no dia seguinte repete');
select is(privado.expurgar_midias_recusadas(), 0, 'G10 e nada é apagado');

-- A decisão: recusada de novo, 24 horas da segunda decisão; aprovada, sem prazo.
update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada', atualizado_em = privado.agora() where id = pg_temp.id(501);
update privado.midia set estado = 'aprovada', atualizado_em = privado.agora() where id = pg_temp.id(502);
select pg_temp.agora('2027-03-10 11:00:00');
select is(privado.expurgar_midias_recusadas(), 0, 'H1 23 horas depois da segunda decisão, nada sai');
select pg_temp.agora('2027-03-10 13:00:00');
select is(privado.expurgar_midias_recusadas(), 1, 'H2 25 horas depois, a recusada sai');
select is(array[split_part(pg_temp.m(1), ' ', 1), pg_temp.m(2)], array['expurgada', 'aprovada sem prazo'], 'H3 e a aprovada fica, sem prazo');
select is(pg_temp.vigia(), 'nova_analise_espera_pessoa=2', 'H4 as decididas saem do aviso');

select is(privado.teto_da_nova_analise(), interval '7 days', 'I1 o teto num lugar só');
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'I2 o app não executa as funções novas')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.teto_da_nova_analise()']) f;
select ok(not has_table_privilege('authenticated', 'privado.midia', 'select'), 'I3 e não lê o prazo guardado');

-- ── J. Outra foto troca a que espera uma nova análise ─────────────────────────
select pg_temp.agora('2027-04-02 12:00:00');
delete from pgmq.q_expurgo_midia;
-- Contas 11 a 13 são de profissionais; a casa da conta 14 é nova.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n = 14 then 'contratante' else 'profissional' end)::public.perfil_conta, 'Conta sintética zq', 'c997-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from generate_series(11, 14) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 13) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(214), 'Casa Sintética 997 B', '99999999999901', 'food_service', 'Rua Sintética 997', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(14), pg_temp.id(214), 'administrador');
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado, motivo_recusa, atualizado_em)
select pg_temp.id(500 + n), pg_temp.id(n), case when n = 14 then pg_temp.id(214) end, case when n = 14 then 'estabelecimento' else 'profissional' end,
       'foto_perfil', 'perfil/997-' || n || '.jpg', 'image/jpeg', 1000, 'recusada', 'foto_inadequada', privado.agora() from generate_series(11, 14) n;
-- Envia outra foto como a conta n: pede o envio, põe o arquivo no bucket e confirma. Devolve a id nova ou o erro.
create temp table nova (k text primary key, id uuid);
create function pg_temp.enviar(n int, k text, casa uuid default null) returns text language plpgsql as $$
declare r jsonb; alvo uuid;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  alvo := (public.solicitar_upload_midia('foto_perfil', 'image/jpeg', 1000, casa) ->> 'midia_id')::uuid;
  reset role;
  insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/' || alvo || '.jpg');
  execute 'set local role authenticated';
  begin
    r := public.confirmar_upload_midia(alvo);
  exception when sqlstate 'PGRST' then
    reset role;
    return (sqlerrm::jsonb ->> 'code') || ' ' || (sqlerrm::jsonb ->> 'details');
  end;
  reset role;
  insert into nova values (enviar.k, alvo);
  return r ->> 'estado';
end $$;
create function pg_temp.de(k text) returns uuid language sql as $$ select id from nova where nova.k = de.k $$;
create function pg_temp.estado(alvo uuid) returns text language sql as
  $$ select estado || case when guardada_pelo_caso then ' guardada' else '' end from privado.midia where id = alvo $$;
create function pg_temp.expurgos(alvo uuid) returns int language sql as
  $$ select count(*)::int from pgmq.q_expurgo_midia where message ->> 'verificacao_id' = alvo::text and vt <= clock_timestamp() $$;  -- o de hoje; o de dez minutos depois está no 998
create function pg_temp.fila(alvo uuid) returns int language sql as
  $$ select count(*)::int from pgmq.q_moderacao_midia where message ->> 'midia_id' = alvo::text $$;

select is(array(select pg_temp.pedir(n) from generate_series(11, 13) n), array_fill('em_analise'::text, array[3]), 'J0 partida: três esperando nova análise');
select is(pg_temp.enviar(11, 'b'), 'em_analise', 'J1 a foto nova entra na conferência');
select is(array[pg_temp.estado(pg_temp.id(511)), pg_temp.expurgos(pg_temp.id(511))::text, pg_temp.fila(pg_temp.id(511))::text, pg_temp.fila(pg_temp.de('b'))::text],
          array['removida', '1', '0', '1'], 'J2 a antiga sai como foto trocada, sem o pedido dela na fila');
-- A resposta da análise antiga, chegando depois, não muda nada: todas só mexem em foto em análise.
select privado.encerrar_foto_sem_analise(pg_temp.id(511));
update privado.midia set estado = 'aprovada' where id = pg_temp.id(511) and estado = 'em_analise';
select is(array[pg_temp.estado(pg_temp.id(511)), pg_temp.estado(pg_temp.de('b'))], array['removida', 'em_analise'], 'J3 a resposta antiga não mexe em nada');
-- A primeira conferência continua uma por vez.
select is(pg_temp.enviar(11, 'c'), 'midia_invalida limite_atingido', 'J4 com a primeira conferência em andamento, outra é recusada');
-- Segunda troca seguida: a nova é recusada, a pessoa pede nova análise, e manda mais uma.
update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada', atualizado_em = privado.agora() where id = pg_temp.de('b');
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(11), 'role', 'authenticated')::text, true);
select public.pedir_nova_analise_midia(pg_temp.de('b'));
select is(pg_temp.enviar(11, 'c'), 'em_analise', 'J5 a segunda troca seguida');
select is(array[pg_temp.estado(pg_temp.de('b')), pg_temp.estado(pg_temp.de('c'))], array['removida', 'em_analise'], 'J6 e fica só a última');

-- Com denúncia aberta, a antiga não some: fica guardada até o caso fechar. Para a pessoa, é uma foto removida.
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo) values (pg_temp.id(912), 'denuncia', pg_temp.id(13), pg_temp.id(12), pg_temp.id(512), 'outro');
select is(pg_temp.enviar(12, 'd'), 'em_analise', 'J7 a nova entra');
select is(array[pg_temp.estado(pg_temp.id(512)), pg_temp.expurgos(pg_temp.id(512))::text], array['removida guardada', '1'], 'J8 a antiga fica guardada; o pedido de apagar vai como o de qualquer outra');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(512), 'midia-perfil'), false, 'J9 nenhum pedido a apaga enquanto guardada');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(pg_temp.estado(pg_temp.id(512)), 'removida guardada', 'J10 nem a rotina, com o caso aberto');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Caso sintético encerrado' where id = pg_temp.id(912);
select privado.expurgar_midias_recusadas() \g /dev/null
select is(array[pg_temp.estado(pg_temp.id(512)), pg_temp.expurgos(pg_temp.id(512))::text, privado.validar_expurgo_midia_perfil(pg_temp.id(512), 'midia-perfil')::text],
          array['removida', '2', 'true'], 'J11 fechado o caso, a rotina pede de novo, e o validador autoriza');
-- Caso separado, mesmo encerrado, continua guardando.
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, resolvido_em, resultado)
values (pg_temp.id(913), 'denuncia', pg_temp.id(11), pg_temp.id(13), pg_temp.id(513), 'outro', privado.agora(), 'Caso sintético');
insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) values (pg_temp.id(913), privado.agora());
select pg_temp.enviar(13, 'e');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(array[pg_temp.estado(pg_temp.id(513)), privado.validar_expurgo_midia_perfil(pg_temp.id(513), 'midia-perfil')::text], array['removida guardada', 'false'], 'J12 caso separado: guardada');

-- A foto da casa: quem a administra troca.
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(14), 'role', 'authenticated')::text, true);
select public.pedir_nova_analise_midia(pg_temp.id(514));
select is(array[pg_temp.enviar(14, 'f', pg_temp.id(214)), pg_temp.estado(pg_temp.id(514))], array['em_analise', 'removida'], 'J13 a foto da casa também se troca');
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'J14 o app não executa as funções da troca')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.trocar_foto_pendente(uuid)', 'privado.foto_presa_a_caso(uuid)', 'privado.pedir_expurgo_da_foto(uuid)', 'privado.soltar_fotos_guardadas_pelo_caso()']) f;

-- ── K. O dono lê o mesmo, haja ou não um caso sobre a foto trocada ────────────
-- Contas 15 (troca comum) e 16 (denúncia aberta), com a mesma foto esperando a nova análise.
select pg_temp.agora('2027-05-02 12:00:00');
delete from pgmq.q_expurgo_midia;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional'::public.perfil_conta, 'Conta sintética zq', 'c997-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01' from generate_series(15, 16) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(15, 16) n;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, motivo_recusa, criado_em, atualizado_em)
select pg_temp.id(500 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/997-' || n || '.jpg', 'image/jpeg', 1000, 'recusada', 'foto_inadequada',
       privado.agora() - interval '1 hour', privado.agora() from generate_series(15, 16) n;
select pg_temp.pedir(n) from generate_series(15, 16) n;
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo) values (pg_temp.id(916), 'denuncia', pg_temp.id(13), pg_temp.id(16), pg_temp.id(516), 'outro');
-- Tudo o que o dono lê, com as ids trocadas por A (a antiga) e B (a nova), para as duas contas darem o mesmo texto.
create function pg_temp.chama(n int, sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    r := (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
  end;
  reset role;
  return r;
end $$;
create function pg_temp.sem_ids(t text, n int) returns text language sql as
  $$ select replace(replace(replace(t, pg_temp.id(500 + n)::text, 'A'), coalesce(pg_temp.de('k' || n)::text, '-'), 'B'), pg_temp.id(n)::text, 'DONO') $$;
create function pg_temp.lista(n int) returns text language sql as
  $$ select pg_temp.sem_ids((select jsonb_agg(x - 'url')::text from jsonb_array_elements(pg_temp.chama(n, 'select public.minhas_midias()')::jsonb) x), n) $$;
create function pg_temp.exportado(n int) returns text language sql as
  $$ select pg_temp.sem_ids((select jsonb_build_object('midias', d -> 'midias', 'decisoes', d -> 'decisoes', 'ocorrencias', d -> 'ocorrencias')::text
                               from (select privado.meus_dados(pg_temp.id(n)) as d) x), n) $$;
create function pg_temp.por_id(n int) returns text language plpgsql as $$
declare r text := ''; f text;
begin
  foreach f in array array['remover_midia', 'pedir_nova_analise_midia', 'confirmar_upload_midia'] loop
    r := r || f || '=' || coalesce(pg_temp.chama(n, format('select public.%I(%L)::text', f, pg_temp.id(500 + n))), '-') || ';';
  end loop;
  return pg_temp.sem_ids(r, n);
end $$;
create function pg_temp.le(n int) returns text language sql as $$ select concat_ws(' | ', pg_temp.lista(n), pg_temp.exportado(n)) $$;

select is(pg_temp.le(16), pg_temp.le(15), 'K1 antes da troca, o mesmo');
select pg_temp.agora('2027-05-02 13:00:00');
select pg_temp.enviar(15, 'k15');
select pg_temp.enviar(16, 'k16');
select is(array[pg_temp.estado(pg_temp.id(515)), pg_temp.estado(pg_temp.id(516))], array['removida', 'removida guardada'], 'K2 partida: uma comum, uma guardada');
select is(pg_temp.le(16), pg_temp.le(15), 'K3 no instante da troca, o mesmo');
select is(array(select x ->> 'id' from jsonb_array_elements(pg_temp.chama(16, 'select public.minhas_midias()')::jsonb) x), array[pg_temp.de('k16')::text],
          'K4 a trocada sai da lista na hora');
select is(pg_temp.exportado(16) like '%"A"%', false, 'K5 e da exportação');
select is(pg_temp.por_id(16), pg_temp.por_id(15), 'K6 por id, o mesmo');
-- O expurgo: a comum é apagada; a guardada não.
select is(array[privado.validar_expurgo_midia_perfil(pg_temp.id(515), 'midia-perfil'), privado.validar_expurgo_midia_perfil(pg_temp.id(516), 'midia-perfil')],
          array[true, false], 'K7 partida: só a comum pode ser apagada');
select privado.confirmar_expurgo_midia_perfil(pg_temp.id(515)) \g /dev/null
select is(array[pg_temp.estado(pg_temp.id(515)), pg_temp.estado(pg_temp.id(516))], array['expurgada', 'removida guardada'], 'K8 partida: depois do expurgo');
select is(array[pg_temp.le(16), pg_temp.por_id(16)], array[pg_temp.le(15), pg_temp.por_id(15)], 'K9 depois do expurgo, o mesmo');
-- O caso fecha, a rotina solta a guardada e ela também é apagada.
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Caso sintético encerrado' where id = pg_temp.id(916);
select pg_temp.agora('2027-05-02 14:00:00');
create temp table antes_k as select pg_temp.le(15) as l, pg_temp.por_id(15) as p;
select privado.expurgar_midias_recusadas() \g /dev/null
select privado.confirmar_expurgo_midia_perfil(pg_temp.id(516)) \g /dev/null
select is(array[pg_temp.le(16), pg_temp.por_id(16)], (select array[l, p] from antes_k), 'K10 depois de o caso fechar, o mesmo');
-- Quem remove a própria foto também a vê sair na hora.
select pg_temp.chama(16, format('select public.remover_midia(%L)::text', pg_temp.de('k16'))) \g /dev/null
select is(array[coalesce(pg_temp.lista(16), 'vazia'), (pg_temp.exportado(16)::jsonb -> 'midias')::text], array['vazia', '[]'], 'K11 a removida pela pessoa também');

-- ── L. Todo caminho que tira a foto guarda a de um caso (D72) ────────────────
select pg_temp.agora('2027-06-01 12:00:00');
delete from pgmq.q_expurgo_midia;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n = 27 then 'contratante' else 'profissional' end)::public.perfil_conta, 'Conta sintética zq', 'c997-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'
  from generate_series(21, 30) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(21, 30) n where n <> 27;
-- Casa de pessoa física com o documento de noves, que não passa na validação.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(227), 'Casa Sintética 997 C', '99999999999', 'servico_domestico', 'Rua Sintética 997', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(27), pg_temp.id(227), 'administrador');
create function pg_temp.poe(m int, n int, estado text default 'aprovada', casa uuid default null) returns void language sql as $$
  insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em, atualizado_em)
  values (pg_temp.id(m), pg_temp.id(n), casa, case when casa is null then 'profissional' else 'estabelecimento' end, 'foto_perfil', 'perfil/997-' || m || '.jpg',
          'image/jpeg', 1000, estado, privado.agora(), privado.agora())
$$;
create function pg_temp.denuncia(k int, m int, n int) returns void language sql as $$
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo)
  values (pg_temp.id(k), 'denuncia', pg_temp.id(13), pg_temp.id(n), pg_temp.id(m), 'outro')
$$;
create function pg_temp.fechar(k int) returns void language sql as
  $$ update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Caso sintético encerrado' where id = pg_temp.id(k) $$;
-- O estado da foto, o que o validador responde agora e quantos pedidos de apagar ela tem na fila.
create function pg_temp.como_esta(m int) returns text language plpgsql as $$
declare apaga boolean := privado.validar_expurgo_midia_perfil(pg_temp.id(m), 'midia-perfil');
begin
  return pg_temp.estado(pg_temp.id(m)) || case when apaga then ' · apaga' else ' · não apaga' end || ' · ' || pg_temp.expurgos(pg_temp.id(m));
end $$;

-- L1: o dono remove.
select pg_temp.poe(521, 21);
select pg_temp.denuncia(921, 521, 21);
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(21), 'role', 'authenticated')::text, true);
select public.remover_midia(pg_temp.id(521)) \g /dev/null
select is(pg_temp.como_esta(521), 'removida guardada · não apaga · 1', 'L1 removida pelo dono com denúncia aberta: guardada');
-- L2: a troca da que espera nova análise é o J. L3: outra foto aprovada toma o lugar, como faz a moderar-midia.
select pg_temp.poe(523, 23);
select pg_temp.denuncia(923, 523, 23);
select pg_temp.poe(623, 23, 'em_analise');
update privado.midia set estado = 'removida', atualizado_em = privado.agora() where id = pg_temp.id(523);
select privado.pedir_expurgo_da_foto(pg_temp.id(523));
update privado.midia set estado = 'aprovada' where id = pg_temp.id(623);
select is(pg_temp.como_esta(523), 'removida guardada · não apaga · 1', 'L3 substituída por outra aprovada com o caso aberto: guardada');
-- L4: a foto escondida volta, mas já há outra no ar, e o caso segue separado.
select pg_temp.poe(524, 24);
update privado.midia set estado = 'ocultada' where id = pg_temp.id(524);
insert into privado.conteudo_escondido (id, conteudo, referencia, original) values (pg_temp.id(824), 'foto_perfil', pg_temp.id(524), '{}');
select pg_temp.poe(624, 24);
select pg_temp.denuncia(924, 524, 24);
select pg_temp.fechar(924);
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id, separada_em) values (pg_temp.id(924), pg_temp.id(824), privado.agora());
select privado.devolver_conteudo(pg_temp.id(824)) \g /dev/null
select is(pg_temp.como_esta(524), 'removida guardada · não apaga · 1', 'L4 devolvida quando já há outra, com o caso separado: guardada');
-- L5: conta excluída. L6: casa de pessoa física que ficou sem membros.
select pg_temp.poe(525, 25);
select pg_temp.denuncia(925, 525, 25);
select pg_temp.poe(527, 27, 'aprovada', pg_temp.id(227));
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, midia_id, motivo) values (pg_temp.id(927), 'denuncia', pg_temp.id(13), pg_temp.id(227), pg_temp.id(527), 'outro');
select 'preparo: ' || (privado.excluir_conta(pg_temp.id(n)) ->> 'turnos_cancelados') from unnest(array[25, 27]) n;
select pg_temp.agora('2027-06-20 12:00:00');
select privado.limpar_foto_e_perfil_rico_de_contas_anonimizadas(1) \g /dev/null
select privado.limpar_casas_pf_sem_membros(1) \g /dev/null
select set_config('privado.retencao', 'off', true);
select is(pg_temp.como_esta(525), 'removida guardada · não apaga · 1', 'L5 conta excluída: a foto do caso fica');
select is(pg_temp.como_esta(527), 'removida guardada · não apaga · 1', 'L6 casa sem membros: a foto do caso fica');
-- L7: a denúncia chega depois do pedido de apagar, com ele ainda na fila.
select pg_temp.poe(528, 28);
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(28), 'role', 'authenticated')::text, true);
select public.remover_midia(pg_temp.id(528)) \g /dev/null
select is(pg_temp.como_esta(528), 'removida · apaga · 1', 'L7 partida: sem caso, apaga');
select pg_temp.denuncia(928, 528, 28);
select is(pg_temp.como_esta(528), 'removida guardada · não apaga · 1', 'L7b a denúncia que chega depois também a segura');
-- L8: a recusada, que a rotina marca como expurgada antes de o arquivo sair.
select pg_temp.poe(529, 29, 'recusada');
select pg_temp.denuncia(929, 529, 29);
select pg_temp.agora('2027-06-22 12:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(pg_temp.como_esta(529), 'expurgada guardada · não apaga · 1', 'L8 recusada com o caso aberto: o pedido fica na fila, sem apagar');
-- L9: fechado o caso, sai na rotina.
select pg_temp.fechar(k) from unnest(array[921, 923, 925, 927, 928, 929]) k;
select is(array[pg_temp.como_esta(521), pg_temp.como_esta(529)],
          array['removida · apaga · 1', 'expurgada · apaga · 1'], 'L9 fechado o caso, o validador autoriza o pedido que esperava');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(array(select pg_temp.estado(pg_temp.id(m)) from unnest(array[523, 525, 527]) m), array['removida', 'removida', 'removida'], 'L10 e a rotina solta as que estavam marcadas');
select is(pg_temp.como_esta(524), 'removida guardada · não apaga · 1', 'L11 o caso separado continua segurando');
-- Sem caso, todo caminho apaga como antes.
select pg_temp.poe(530, 30);
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(30), 'role', 'authenticated')::text, true);
select public.remover_midia(pg_temp.id(530)) \g /dev/null
select is(pg_temp.como_esta(530), 'removida · apaga · 1', 'L12 sem caso, o pedido é autorizado');
select * from finish();
rollback;
