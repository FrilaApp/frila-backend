-- 1049_limite_diario_dos_emails.sql
--
-- O limite diário dos e-mails de aviso (20261225395000): o que precisa de lugar, o que sai sempre, o que espera na fila e o que o
-- monitor de fila parada ignora. Os valores são de mentira. Contas: 1 administra a casa, 3 é da operação, 11 a 13 denunciam.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(44);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10490000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- O "hoje" do teste é o meio-dia UTC de amanhã: a hora de entrada na fila é a do relógio de verdade, e tem de ficar perto.
create function pg_temp.base() returns timestamptz language sql stable as
  $$ select (date_trunc('day', now() at time zone 'UTC') + interval '1 day 12 hours') at time zone 'UTC' $$;
create function pg_temp.agora(em timestamptz) returns void language sql as $$ select set_config('frila.agora', em::text, true) $$;
create function pg_temp.hoje(depois interval default '0') returns void language sql as $$ select pg_temp.agora(pg_temp.base() + depois) $$;
select pg_temp.hoje() \g /dev/null

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c1049-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12, 13]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa 1049 ' || n, '104900000000' || n, 'food_service', 'Rua Sintética 1049', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from unnest(array[21, 22]) n;

create function pg_temp.tenta(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'passou';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
when others then
  return sqlstate;
end $$;
-- A mensagem entra na fila na hora do relógio do teste.
create function pg_temp.pede(tipo text default 'contestacao', oc uuid default null) returns bigint language plpgsql as $$
declare v bigint;
begin
  select pgmq.send('email', jsonb_build_object('tipo', tipo, 'ocorrencia_id', oc)) into v;
  update pgmq.q_email set enqueued_at = privado.agora() where msg_id = v;
  return v;
end $$;
create function pg_temp.lugar(m bigint, classe text default 'recibo', destino text default 'autor') returns text language sql as
  $$ select privado.reservar_email(m, destino, classe) $$;
-- Um pedido novo de cada vez.
create function pg_temp.lugares(classe text, vezes int) returns text language plpgsql as $$
declare r text[] := '{}';
begin
  for i in 1 .. vezes loop r := r || pg_temp.lugar(pg_temp.pede(), classe); end loop;
  return array_to_string(r, ' ');
end $$;
-- Volátil: conta também o que a própria consulta acabou de gravar.
create function pg_temp.gasto(mais int default 0) returns int language sql as
  $$ select count(*)::int from privado.email_gasto where dia = (privado.agora() at time zone 'UTC')::date + mais $$;
create function pg_temp.limites(a int, r int, quem int default 3) returns void language sql as
  $$ select privado.mudar_limite_de_email(a, r, pg_temp.id(quem), 'valores de teste') $$;
delete from pgmq.q_email;

-- ── A. Sem valor gravado, tudo como antes ─────────────────────────────────────
select is(pg_temp.lugares('recibo', 3), 'envia envia envia', 'A1 sem valor gravado, todo pedido tem lugar');
select is(pg_temp.gasto(), 3, 'A2 e fica contado');
select pg_temp.agora(now() + interval '100 hours') \g /dev/null
select is(pg_temp.lugar(pg_temp.pede()), 'envia', 'A3 sem valor gravado, nada vence');
select pg_temp.hoje() \g /dev/null

-- ── B. A operação grava os valores ────────────────────────────────────────────
select is(pg_temp.tenta('select pg_temp.limites(4, 2, 11)'), 'sem_permissao operador_id', 'B1 só quem é da operação grava');
select is(pg_temp.tenta(format('select privado.mudar_limite_de_email(4, 2, %L, %L)', pg_temp.id(3), ' ')),
  'campo_obrigatorio motivo', 'B2 o motivo é obrigatório');
select is(pg_temp.tenta('select pg_temp.limites(4, null)'), 'campo_obrigatorio limite', 'B3 nenhum valor fica de fora');
select is(pg_temp.tenta('select pg_temp.limites(2, 4)'), '23514', 'B4 o recibo não pode ter mais lugar que o total');
select is(pg_temp.tenta('select pg_temp.limites(4, -1)'), '23514', 'B5 nem lugar negativo');
select pg_temp.limites(9, 9) \g /dev/null
select pg_temp.limites(4, 2) \g /dev/null
select is((select avisos_por_dia || ' ' || recibos_por_dia from privado.email_limite), '4 2', 'B6 vale o último valor, numa linha só');
select is((select count(*)::int from privado.email_limite_historico), 2, 'B7 cada gravação fica no histórico');
select is(pg_temp.tenta(format($q$insert into privado.email_limite (unica, avisos_por_dia, recibos_por_dia, operador_id, motivo)
  values (false, 4, 2, %L, 'x')$q$, pg_temp.id(3))), '23514', 'B8 não há segunda linha de valores');
select is(pg_temp.tenta($q$insert into privado.email_gasto (dia, classe) values (current_date, 'outra')$q$), '23514',
  'B9 a conta só aceita as classes');

-- ── C. Lugar no dia ───────────────────────────────────────────────────────────
delete from privado.email_gasto;
select is(pg_temp.lugares('recibo', 3), 'envia envia sem_lugar', 'C1 o recibo para no limite dele');
select is(pg_temp.lugares('comum', 3), 'envia envia sem_lugar', 'C2 com o recibo sem lugar, o aviso comum ainda passa, até o total');
select privado.contar_email('critico'), privado.contar_email('prazo'), privado.contar_email('equipe') \g /dev/null
select is(pg_temp.gasto(), 7, 'C3 o que sai sempre é contado, mesmo depois do limite');
select pg_temp.hoje('1 day') \g /dev/null
select is(pg_temp.lugar(pg_temp.pede()), 'envia', 'C4 o dia vira');
select pg_temp.hoje('2 days') \g /dev/null
select is((select count(*)::int from generate_series(1, 200) n
            where pg_temp.lugar(pg_temp.pede(), case when n % 2 = 0 then 'comum' else 'recibo' end) = 'envia'), 4,
  'C5 de 200 avisos num dia, só saem os do limite');
select is(pg_temp.tenta('select privado.reservar_email(1, ''autor'', ''critico'')') || ' ' ||
          pg_temp.tenta('select privado.reservar_email(null, ''autor'', ''recibo'')'), '22023 22023', 'C6 só o que espera pede lugar, e com o pedido');

-- ── D. O mesmo pedido ─────────────────────────────────────────────────────────
select pg_temp.hoje('3 days') \g /dev/null
create temp table um as select pg_temp.pede() as m;
select is(pg_temp.lugar((select m from um)) || ' ' || pg_temp.lugar((select m from um)) || ' ' || pg_temp.gasto(), 'envia ocupado 1',
  'D1 a segunda leitura do mesmo pedido espera, e não ocupa outro lugar');
select privado.devolver_lugar((select m from um), 'autor') \g /dev/null
select is(pg_temp.lugar((select m from um)) || ' ' || pg_temp.gasto(), 'envia 1', 'D2 a tentativa que não saiu não é cobrada de novo');
select pg_temp.hoje('3 days 6 minutes') \g /dev/null
select is(pg_temp.lugar((select m from um)) || ' ' || pg_temp.gasto(), 'envia 1', 'D3 quem parou no meio libera o mesmo lugar depois');
select is(pg_temp.lugar((select m from um), destino => 'titular') || ' ' || pg_temp.gasto(), 'envia 2', 'D4 outro destinatário é outro lugar');

insert into privado.email_gasto (dia, classe) values ((privado.agora() at time zone 'UTC')::date - 36, 'prazo');
insert into privado.aviso_sem_conta_gasto_a_parte (dia, emails) values ((privado.agora() at time zone 'UTC')::date - 36, 1);
select pg_temp.lugar(pg_temp.pede(), 'comum') \g /dev/null
select is((select count(*)::int from privado.email_gasto where dia < (privado.agora() at time zone 'UTC')::date - 35)
          + (select count(*)::int from privado.aviso_sem_conta_gasto_a_parte where dia < (privado.agora() at time zone 'UTC')::date - 35), 0,
  'D5 a conta de mais de 35 dias sai');

-- ── E. A virada do dia ────────────────────────────────────────────────────────
select pg_temp.hoje('5 days 11 hours 57 minutes') \g /dev/null
select is(pg_temp.lugar(pg_temp.pede()) || ' ' || pg_temp.gasto() || ' ' || pg_temp.gasto(1), 'envia 1 1',
  'E1 perto da meia-noite o lugar vale nos dois dias');
select privado.contar_email('prazo'), privado.contar_email('prazo') \g /dev/null
insert into privado.email_gasto (dia, classe) select (privado.agora() at time zone 'UTC')::date + 1, 'prazo' from generate_series(1, 3);
select is(pg_temp.lugar(pg_temp.pede()), 'sem_lugar', 'E2 e não sai se o dia seguinte já está cheio');

-- ── F. O que vence ────────────────────────────────────────────────────────────
select pg_temp.hoje('10 days') \g /dev/null
create temp table velhos as select pg_temp.pede() as recibo, pg_temp.pede('identidade_social_vinculada') as aviso;
select pg_temp.hoje('12 days 1 hour') \g /dev/null
select is(pg_temp.lugar((select recibo from velhos)), 'vencido', 'F1 recibo de mais de 48 horas não sai');
select is(pg_temp.lugar((select aviso from velhos), 'comum', 'titular'), 'envia', 'F2 o aviso de segurança da conta não vence');

-- ── G. O que espera fica na fila ──────────────────────────────────────────────
select pg_temp.hoje() \g /dev/null
delete from pgmq.q_email;
delete from privado.email_espera;
create temp table f as select n, pg_temp.pede() as m from generate_series(1, 3) n;
create function pg_temp.m(k int) returns bigint language sql stable as $$ select m from f where n = k $$;
-- Adiados na ordem inversa da fila, como fariam duas rodadas ao mesmo tempo.
select privado.adiar_email(pg_temp.m(2)) \g /dev/null
select privado.adiar_email(pg_temp.m(1)) \g /dev/null
select is((select count(*)::int from pgmq.q_email), 3, 'G1 o pedido adiado continua na fila');
select is((select string_agg(msg_id::text, ',') from pgmq.read('email', 1, 10)), pg_temp.m(3)::text,
  'G2 e não segura quem vem atrás');
select ok((select (select vt from pgmq.q_email where msg_id = pg_temp.m(1)) < (select vt from pgmq.q_email where msg_id = pg_temp.m(2))),
  'G3 a ordem da fila se mantém, ainda que adiados ao contrário');
select is((select string_agg(to_char((e.volta_em - pg_temp.base()) , 'HH24:MI'), ' ' order by e.msg_id) from privado.email_espera e),
  '12:00 12:01', 'G4 e a volta é na virada do dia, um minuto depois do outro');

-- ── H. O monitor de fila parada ───────────────────────────────────────────────
delete from pgmq.q_email;
delete from pgmq.q_despacho;
delete from privado.email_espera;
create temp table w as select pgmq.send('email', '{"tipo":"contestacao"}') as m;
select privado.adiar_email((select m from w)) \g /dev/null
-- Se a rotina de saúde acusa a fila parada, agora. A fila fica só com o pedido em teste.
create function pg_temp.acusa() returns text language plpgsql as $$
declare v numeric; r boolean;
begin
  delete from pgmq.q_email where msg_id <> (select m from w);
  delete from privado.alerta_emitido where codigo = 'fila_email_antiga';
  perform privado.verificar_saude();
  r := exists (select 1 from privado.alerta_emitido where codigo = 'fila_email_antiga');
  delete from pgmq.q_email where msg_id <> (select m from w);
  select fila_idade_segundos into v from privado.consultar_saude_operacional();
  return r || ' ' || (coalesce(v, 0) > 900);
end $$;
select is(pg_temp.acusa(), 'false false', 'H1 a que espera, dentro do prazo, não acusa');
select pg_temp.agora((select volta_em + interval '14 minutes' from privado.email_espera)) \g /dev/null
select is(pg_temp.acusa(), 'false false', 'H2 nem logo depois da volta');
select pg_temp.agora((select volta_em + interval '16 minutes' from privado.email_espera)) \g /dev/null
select is(pg_temp.acusa(), 'true true', 'H3 a espera vencida acusa');
delete from privado.email_espera;
select pg_temp.hoje() \g /dev/null
select is(pg_temp.acusa(), 'true true', 'H4 sem marca de espera, acusa como antes');

-- ── I. O recibo que sai sempre ────────────────────────────────────────────────
select pg_temp.hoje('20 days') \g /dev/null
create temp table den (n int primary key, id uuid);
create function pg_temp.denuncia(n int, autor int, motivo text default 'outro') returns void language plpgsql as $$
declare v_id uuid;
begin
  -- Cada uma no seu segundo: a ordem entre elas não depende do sorteio do id.
  insert into public.ocorrencia (tipo, autor_id, estabelecimento_id, motivo, relato, chave_cliente, criada_em)
  values ('denuncia', pg_temp.id(autor), pg_temp.id(21), motivo, 'Relato sintético', gen_random_uuid(), privado.agora() + make_interval(secs => n))
  returning id into v_id;
  insert into den values (n, v_id);
end $$;
create function pg_temp.sempre(variadic ks int[]) returns text language sql stable as $$
  select string_agg(privado.recibo_sai_sempre(d.id)::text, ' ' order by u.ordem)
    from unnest(ks) with ordinality u (k, ordem) join den d on d.n = u.k
$$;
select pg_temp.denuncia(n, 11) from generate_series(1, 5) n \g /dev/null
select pg_temp.denuncia(6, 12), pg_temp.denuncia(7, 11, 'conteudo_intimo'), pg_temp.denuncia(8, 12, 'violencia_mulher'),
       pg_temp.denuncia(9, null, 'conteudo_intimo'), pg_temp.denuncia(10, null) \g /dev/null
select is(pg_temp.sempre(1, 2, 5), 'true false false', 'I1 só a primeira confirmação do dia da conta sai sempre');
select is(pg_temp.sempre(6), 'true', 'I2 a primeira de outra conta sai, seja qual for o que a primeira conta fez');
select is(pg_temp.sempre(7, 8), 'true true', 'I3 o recibo de caso urgente sai sempre');
select is(pg_temp.sempre(9, 10), 'true false', 'I4 também o de quem avisou sem conta');
select is(privado.recibo_sai_sempre(gen_random_uuid()), true, 'I5 na dúvida, sai');

-- ── J. A denúncia entra sempre, e quem alcança ────────────────────────────────
create function pg_temp.denunciar(conta int) returns text language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(22);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => v_alvo, motivo => 'outro', relato => 'Relato sintético', chave => gen_random_uuid());
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return case when r ->> 'ocorrencia_id' is null then 'recusada' else 'entrou' end;
end $$;
select is((select string_agg(distinct pg_temp.denunciar(13), ',') from generate_series(1, 6) n), 'entrou', 'J1 com o limite gravado, a denúncia entra');
select is((select coalesce(string_agg(p.proname || ':' || r, ',' order by p.proname, r), '') from pg_proc p, unnest(array['anon', 'authenticated']) r
            where p.pronamespace = 'privado'::regnamespace and has_function_privilege(r, p.oid, 'execute')
              and p.proname in ('mudar_limite_de_email', 'contar_email', 'dias_do_email', 'email_sem_lugar', 'reservar_email', 'devolver_lugar',
                                'adiar_email', 'email_em_espera', 'recibo_sai_sempre')),
  '', 'J2 conta de app não chama nenhuma das funções');
select is((select string_agg(p.proname, ',' order by p.proname) from pg_proc p where p.pronamespace = 'privado'::regnamespace
              and has_function_privilege('service_role', p.oid, 'execute')
              and p.proname in ('mudar_limite_de_email', 'contar_email', 'dias_do_email', 'email_sem_lugar', 'reservar_email', 'devolver_lugar',
                                'adiar_email', 'email_em_espera', 'recibo_sai_sempre')),
  'adiar_email,contar_email,devolver_lugar,mudar_limite_de_email,recibo_sai_sempre,reservar_email', 'J3 o serviço chama só o que o envio usa');
select is((select coalesce(string_agg(t || ':' || r, ','), '') from unnest(array['email_limite', 'email_limite_historico', 'email_gasto', 'email_espera']) t,
             unnest(array['anon', 'authenticated', 'service_role']) r where has_table_privilege(r, 'privado.' || t, 'select, insert, update, delete')),
  '', 'J4 as tabelas não se alcançam por fora');

select * from finish();
rollback;
