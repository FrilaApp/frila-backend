-- 997_prazo_da_nova_analise.sql
--
-- A foto com nova análise pedida espera (20261225170000): a linha do tempo inteira. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-997';
select plan(46);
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
select is(array[split_part(pg_temp.m(5), ' ', 1), (select count(*)::text from pgmq.q_expurgo_midia where message ->> 'verificacao_id' = pg_temp.id(505)::text)],
          array['removida', '1'], 'B1 apagada pela própria pessoa: vai para o apagamento na hora');
select 'preparo: ' || (privado.excluir_conta(pg_temp.id(n)) ->> 'turnos_cancelados') from unnest(array[6, 7]) n;
select set_config('privado.retencao', 'off', true);
select is(pg_temp.m(6), 'em_analise 02 11:00', 'B2 conta excluída: o prazo da recusa volta a valer');
select is(pg_temp.m(7), 'em_analise 02 11:00', 'B3 foto da casa que ficou sem membros: também');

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
       unnest(array['privado.teto_da_nova_analise()', 'privado.devolver_prazo_das_fotos_sem_conta()', 'privado.devolver_prazo_na_exclusao()']) f;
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
  $$ select count(*)::int from pgmq.q_expurgo_midia where message ->> 'verificacao_id' = alvo::text $$;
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
select is(array[pg_temp.estado(pg_temp.id(512)), pg_temp.expurgos(pg_temp.id(512))::text], array['removida guardada', '0'], 'J8 a antiga fica guardada, sem pedido de apagar');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(512), 'midia-perfil'), false, 'J9 nenhum pedido a apaga enquanto guardada');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(pg_temp.estado(pg_temp.id(512)), 'removida guardada', 'J10 nem a rotina, com o caso aberto');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Caso sintético encerrado' where id = pg_temp.id(912);
select privado.expurgar_midias_recusadas() \g /dev/null
select is(array[pg_temp.estado(pg_temp.id(512)), pg_temp.expurgos(pg_temp.id(512))::text, privado.validar_expurgo_midia_perfil(pg_temp.id(512), 'midia-perfil')::text],
          array['removida', '1', 'true'], 'J11 fechado o caso, a rotina a apaga');
-- Caso separado, mesmo encerrado, continua guardando.
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, resolvido_em, resultado)
values (pg_temp.id(913), 'denuncia', pg_temp.id(11), pg_temp.id(13), pg_temp.id(513), 'outro', privado.agora(), 'Caso sintético');
insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) values (pg_temp.id(913), privado.agora());
select pg_temp.enviar(13, 'e');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(array[pg_temp.estado(pg_temp.id(513)), pg_temp.expurgos(pg_temp.id(513))::text], array['removida guardada', '0'], 'J12 caso separado: guardada');

-- A foto da casa: quem a administra troca.
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(14), 'role', 'authenticated')::text, true);
select public.pedir_nova_analise_midia(pg_temp.id(514));
select is(array[pg_temp.enviar(14, 'f', pg_temp.id(214)), pg_temp.estado(pg_temp.id(514))], array['em_analise', 'removida'], 'J13 a foto da casa também se troca');
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'J14 o app não executa as funções da troca')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.trocar_foto_pendente(uuid)', 'privado.foto_presa_a_caso(uuid)', 'privado.pedir_expurgo_da_foto(uuid)', 'privado.soltar_fotos_guardadas_pelo_caso()']) f;
select * from finish();
rollback;
