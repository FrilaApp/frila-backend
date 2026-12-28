-- 1049_limite_diario_dos_emails.sql
--
-- O limite diário dos avisos (20261225395000): o que precisa de lugar, o que sai sempre, o que espera o dia seguinte e o que se junta.
-- Os valores são de mentira. Contas: 1 administra a casa, 3 é da equipe (operação), 11 a 16 denunciam. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(50);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10490000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2032-03-10 12:00:00') \g /dev/null

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c1049-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12, 13, 14, 15, 16]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15, 16]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa 1049 ' || n, '104900000000' || n, 'food_service', 'Rua Sintética 1049', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');

create function pg_temp.tenta(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'passou';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
when others then
  return sqlstate;
end $$;
-- Um pedido na fila, com a hora em que foi feito.
create function pg_temp.pede(tipo text, oc uuid default null, pedido_em timestamptz default null) returns bigint language sql as $$
  select pgmq.send('email', jsonb_build_object('tipo', tipo, 'ocorrencia_id', oc, 'pedido_em', coalesce(pedido_em, privado.agora())))
$$;
create function pg_temp.lugar(classe text, vezes int default 1) returns text language sql as $$
  select string_agg(privado.reservar_email(0, classe), ' ') from generate_series(1, vezes)
$$;
create function pg_temp.gasto() returns int language sql stable as
  $$ select count(*)::int from privado.email_gasto where dia = (privado.agora() at time zone 'UTC')::date $$;
-- Uma denúncia gravada direto: `alvo` é a casa; `n` é o apelido.
create temp table den (n int primary key, id uuid);
create function pg_temp.denuncia(n int, autor int, motivo text default 'outro', alvo int default 21, papel text default null) returns void language plpgsql as $$
declare v_id uuid;
begin
  -- Cada uma no seu segundo: a ordem entre elas não depende do sorteio do id.
  insert into public.ocorrencia (tipo, autor_id, estabelecimento_id, motivo, relato, chave_cliente, criada_em)
  values ('denuncia', pg_temp.id(autor), pg_temp.id(alvo), motivo, 'Relato sintético', gen_random_uuid(), privado.agora() + make_interval(secs => n))
  returning id into v_id;
  if papel is not null then
    insert into privado.denuncia_detalhe (ocorrencia_id, papel) values (v_id, papel);
  end if;
  insert into den values (n, v_id);
end $$;
create function pg_temp.oc(k int) returns uuid language sql stable as $$ select id from den where den.n = k $$;
create function pg_temp.lim(k int, campo text) returns text language sql stable as
  $$ select privado.limite_do_email_da_denuncia(pg_temp.oc(k)) ->> campo $$;
create function pg_temp.limites(a int, r int, c int, d int, h int, quem int default 3) returns void language sql as
  $$ select privado.mudar_limite_de_email(a, r, c, d, h, pg_temp.id(quem), 'valores de teste') $$;
create function pg_temp.juntas() returns jsonb language sql stable as $$
  select coalesce(jsonb_agg(m.message -> 'detalhes' order by m.msg_id), '[]') from pgmq.q_email m where m.message ->> 'codigo' = 'denuncias_juntas'
$$;
create function pg_temp.curto(k int) returns text language sql stable as $$ select left(replace(pg_temp.oc(k)::text, '-', ''), 8) $$;
delete from pgmq.q_email;

-- ── A. Sem valor gravado, tudo como antes ─────────────────────────────────────
select is(pg_temp.lugar('recibo', 3), 'envia envia envia', 'A1 sem valor gravado, todo pedido tem lugar');
select is(pg_temp.gasto(), 3, 'A2 e fica contado');
select is(privado.reservar_email(pg_temp.pede('denuncia', null, '2032-03-01 12:00+00'), 'recibo'), 'envia', 'A3 sem valor gravado, nada vence');
select pg_temp.denuncia(n, 16) from generate_series(1, 3) n \g /dev/null
select is(pg_temp.lim(3, 'acima'), 'false', 'A4 sem valor gravado, nenhuma denúncia passa do limite');

-- ── B. A operação grava os valores ────────────────────────────────────────────
select is(pg_temp.tenta('select pg_temp.limites(4, 2, 2, 4, 6, 11)'), 'sem_permissao operador_id', 'B1 só quem é da operação grava');
select is(pg_temp.tenta(format('select privado.mudar_limite_de_email(4, 2, 2, 4, 6, %L, %L)', pg_temp.id(3), ' ')),
  'campo_obrigatorio motivo', 'B2 o motivo é obrigatório');
select is(pg_temp.tenta('select pg_temp.limites(4, null, 2, 4, 6)'), 'campo_obrigatorio limite', 'B3 nenhum valor fica de fora');
select is(pg_temp.tenta('select pg_temp.limites(2, 4, 2, 4, 6)'), '23514', 'B4 o recibo não pode ter mais lugar que o total');
select is(pg_temp.tenta('select pg_temp.limites(4, -1, 2, 4, 6)'), '23514', 'B5 nem lugar negativo');
select is(pg_temp.tenta('select pg_temp.limites(4, 2, 0, 4, 6)'), '23514', 'B6 o limite por conta é de pelo menos uma');
select is(pg_temp.tenta('select pg_temp.limites(4, 2, 2, 0, 6)'), '23514', 'B7 o limite do dia também');
select is(pg_temp.tenta('select pg_temp.limites(4, 2, 2, 4, 25)'), '23514', 'B8 o junto sai pelo menos uma vez por dia');
select pg_temp.limites(9, 9, 9, 9, 9) \g /dev/null
select pg_temp.limites(4, 2, 2, 4, 6) \g /dev/null
select is((select avisos_por_dia || ' ' || recibos_por_dia || ' ' || denuncia_por_conta || ' ' || denuncia_no_dia || ' ' || junto_horas
             from privado.email_limite), '4 2 2 4 6', 'B9 vale o último valor gravado, numa linha só');
select is((select count(*)::int from privado.email_limite_historico), 2, 'B10 cada gravação fica no histórico');
select is(pg_temp.tenta(format($q$insert into privado.email_limite (unica, avisos_por_dia, recibos_por_dia, denuncia_por_conta, denuncia_no_dia,
  junto_horas, operador_id, motivo) values (false, 4, 2, 2, 4, 6, %L, 'x')$q$, pg_temp.id(3))), '23514', 'B11 não há segunda linha de valores');
select is(pg_temp.tenta($q$insert into privado.email_gasto (dia, classe) values ('2032-03-10', 'outra')$q$), '23514', 'B12 a conta só aceita as classes');

-- ── C. Lugar no dia ───────────────────────────────────────────────────────────
delete from privado.email_gasto;
select is(pg_temp.lugar('recibo', 3), 'envia envia sem_lugar', 'C1 o recibo para no limite dele');
select is(pg_temp.lugar('comum', 3), 'envia envia sem_lugar', 'C2 o aviso comum vai até o total');
select privado.contar_email('critico'), privado.contar_email('prazo'), privado.contar_email('codigo') \g /dev/null
select is(pg_temp.gasto(), 7, 'C3 o que sai sempre é contado, mesmo depois do limite');
select pg_temp.agora('2032-03-11 00:00:01') \g /dev/null
select is(pg_temp.lugar('recibo'), 'envia', 'C4 o dia vira à meia-noite UTC');
select pg_temp.agora('2032-03-12 12:00:00') \g /dev/null
create temp table pedidos as select n, privado.reservar_email(0, case when n % 2 = 0 then 'comum' else 'recibo' end) as lugar from generate_series(1, 200) n;
select is((select count(*)::int from pedidos where lugar = 'envia'), 4, 'C5 de 200 avisos num dia, só saem os do limite: o resto do teto fica para o código');
select is(pg_temp.tenta('select privado.reservar_email(0, ''codigo'')'), '22023', 'C6 o código de entrada não pede lugar');

-- ── D. O que vence ────────────────────────────────────────────────────────────
delete from privado.email_gasto;
select is(privado.reservar_email(pg_temp.pede('denuncia', null, '2032-03-10 11:00+00'), 'recibo'), 'vencido', 'D1 recibo de mais de 48 horas não sai');
select is(privado.reservar_email(pg_temp.pede('identidade_social_vinculada', null, '2032-03-10 11:00+00'), 'comum'), 'envia',
  'D2 o aviso de segurança da conta não vence');
select pg_temp.denuncia(10, 15, 'conteudo_intimo') \g /dev/null
select is(privado.reservar_email(pg_temp.pede('denuncia', pg_temp.oc(10)), 'recibo'), 'envia', 'D3 recibo com prazo em horas sai dentro do prazo');
select pg_temp.agora('2032-03-13 09:00:00') \g /dev/null
select is(privado.reservar_email(pg_temp.pede('denuncia', pg_temp.oc(10), '2032-03-13 08:00+00'), 'recibo'), 'vencido',
  'D4 e não sai depois que o prazo prometido passou');

-- ── E. O que espera o dia seguinte ────────────────────────────────────────────
delete from pgmq.q_email;
delete from privado.email_gasto;
create temp table fila as
  select 1 as n, pg_temp.pede('contestacao', pg_temp.oc(1)) as msg union all select 2, pg_temp.pede('revisao_despacho', pg_temp.oc(2));
select privado.adiar_email(msg) from fila order by n \g /dev/null
select is((select count(*)::int from pgmq.q_email), 0, 'E1 o pedido adiado sai da fila');
select is((select string_agg((mensagem ->> 'tipo') || ' ' || to_char(sair_em at time zone 'UTC', 'DD HH24:MI'), ', ' order by id) from privado.email_adiado),
  'contestacao 14 00:00, revisao_despacho 14 00:00', 'E2 e espera a virada do dia, na ordem');
select privado.andar_emails_adiados() \g /dev/null
select is((select count(*)::int from pgmq.q_email), 0, 'E3 antes da virada nada volta');
select pg_temp.agora('2032-03-14 00:00:30') \g /dev/null
select privado.andar_emails_adiados() \g /dev/null
select is((select string_agg(message ->> 'tipo', ',' order by msg_id) from pgmq.q_email), 'contestacao', 'E4 volta um por rodada, o mais antigo primeiro');
select is((select message ->> 'pedido_em' from pgmq.q_email)::timestamptz, '2032-03-13 09:00+00'::timestamptz, 'E5 com a hora do pedido original');
select pg_temp.lugar('recibo', 2) \g /dev/null
select privado.andar_emails_adiados() \g /dev/null
select is((select count(*)::int from privado.email_adiado), 1, 'E6 sem lugar no dia, continua esperando');
select pg_temp.agora('2032-03-15 10:00:00') \g /dev/null
select privado.andar_emails_adiados() \g /dev/null
select is((select count(*)::int from privado.email_adiado) + (select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'revisao_despacho'), 0,
  'E7 o que passou de 48 horas é descartado sem sair');

-- ── F. O que o banco diz de cada denúncia ─────────────────────────────────────
select pg_temp.agora('2032-03-20 12:00:00') \g /dev/null
select pg_temp.limites(20, 20, 2, 4, 6) \g /dev/null
delete from den;
select pg_temp.denuncia(1, 11), pg_temp.denuncia(2, 11), pg_temp.denuncia(3, 11) \g /dev/null
select is(pg_temp.lim(1, 'acima') || pg_temp.lim(2, 'acima') || pg_temp.lim(3, 'acima'), 'falsefalsetrue', 'F1 a terceira da mesma conta passa do limite');
select pg_temp.denuncia(4, 12), pg_temp.denuncia(5, 13) \g /dev/null
select is(pg_temp.lim(4, 'acima') || pg_temp.lim(5, 'acima'), 'falsetrue', 'F2 a quinta do dia passa do limite de todas as contas');
select pg_temp.denuncia(6, 14, 'conteudo_intimo', 22), pg_temp.denuncia(7, 15, 'conteudo_intimo', 22),
       pg_temp.denuncia(8, 15, 'violencia_mulher', 22, 'vitima') \g /dev/null
select is(pg_temp.lim(6, 'urgente') || ' ' || pg_temp.lim(6, 'repetida'), 'true false', 'F3 o primeiro caso urgente do conteúdo não é repetição');
select is(pg_temp.lim(7, 'repetida'), 'true', 'F4 o segundo, sem nada novo, é');
select is(pg_temp.lim(8, 'repetida'), 'false', 'F5 quando é a vítima que avisa, não é');
select is(pg_temp.lim(1, 'urgente'), 'false', 'F6 motivo sem prazo em horas não é urgente');
update public.ocorrencia set email_autor_em = privado.agora() where id = pg_temp.oc(1);
select is(pg_temp.lim(1, 'ja_respondida') || pg_temp.lim(2, 'ja_respondida') || pg_temp.lim(4, 'ja_respondida'), 'falsetruefalse',
  'F7 a mesma conta já teve hoje resposta sobre o mesmo alvo');

-- ── G. O e-mail junto da equipe ───────────────────────────────────────────────
delete from pgmq.q_email;
delete from privado.alerta_emitido where codigo = 'denuncias_juntas';
select privado.juntar_denuncia(pg_temp.oc(3)) \g /dev/null
select is(pg_temp.juntas() -> 0 ->> 'quantas', '1', 'G1 a primeira do intervalo sai na hora');
select is(pg_temp.juntas() -> 0 -> 'protocolos', jsonb_build_array(pg_temp.curto(3)), 'G2 com o protocolo, e nada do que foi denunciado');
-- Duas horas depois: fora da hora que o emissor de alerta já segura, e ainda dentro do intervalo gravado.
select pg_temp.agora('2032-03-20 14:00:00') \g /dev/null
select privado.juntar_denuncia(pg_temp.oc(5)), privado.juntar_denuncia(pg_temp.oc(5)), privado.juntar_denuncia(pg_temp.oc(7)) \g /dev/null
select is(jsonb_array_length(pg_temp.juntas()), 1, 'G3 no mesmo intervalo, as outras esperam');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'encerrada no teste' where id = pg_temp.oc(7)
   and not exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(7));
select pg_temp.agora('2032-03-20 18:00:01') \g /dev/null
select privado.andar_emails_adiados() \g /dev/null
select is(pg_temp.juntas() -> 1 -> 'protocolos', jsonb_build_array(pg_temp.curto(5)), 'G4 passado o intervalo, sai o que esperava e segue aberto');
select ok((pg_temp.juntas() -> 1 ->> 'prazo') ~ '^\d\d/\d\d \d\d:\d\d$', 'G5 com o primeiro prazo');

-- ── H. A denúncia entra sempre ────────────────────────────────────────────────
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
select is((select string_agg(distinct pg_temp.denunciar(11), ',') from generate_series(1, 6) n), 'entrou', 'H1 acima do limite de e-mails, a denúncia entra');

-- ── I. Quem alcança ───────────────────────────────────────────────────────────
select is((select coalesce(string_agg(p.proname || ':' || r, ',' order by p.proname, r), '') from pg_proc p, unnest(array['anon', 'authenticated']) r
            where p.pronamespace = 'privado'::regnamespace and has_function_privilege(r, p.oid, 'execute')
              and p.proname in ('mudar_limite_de_email', 'contar_email', 'reservar_email', 'email_sem_lugar', 'recibo_vencido', 'adiar_email',
                                'andar_emails_adiados', 'limite_do_email_da_denuncia', 'juntar_denuncia', 'avisar_denuncias_juntas')),
  '', 'I1 conta de app não chama nenhuma das funções');
select is((select string_agg(p.proname, ',' order by p.proname) from pg_proc p where p.pronamespace = 'privado'::regnamespace
              and has_function_privilege('service_role', p.oid, 'execute')
              and p.proname in ('mudar_limite_de_email', 'contar_email', 'reservar_email', 'email_sem_lugar', 'recibo_vencido', 'adiar_email',
                                'andar_emails_adiados', 'limite_do_email_da_denuncia', 'juntar_denuncia', 'avisar_denuncias_juntas')),
  'adiar_email,contar_email,juntar_denuncia,limite_do_email_da_denuncia,mudar_limite_de_email,reservar_email', 'I2 o serviço chama só o que o envio usa');
select is((select coalesce(string_agg(t || ':' || r, ','), '') from unnest(array['email_limite', 'email_limite_historico', 'email_gasto', 'email_adiado', 'email_junto']) t,
             unnest(array['anon', 'authenticated', 'service_role']) r where has_table_privilege(r, 'privado.' || t, 'select, insert, update, delete')),
  '', 'I3 as tabelas não se alcançam por fora');
select is((select string_agg(schedule || ' ' || command, ';') from cron.job where jobname = 'andar_emails_adiados' and active),
  '* * * * * select privado.andar_emails_adiados()', 'I4 a rotina roda a cada minuto');

select * from finish();
rollback;
