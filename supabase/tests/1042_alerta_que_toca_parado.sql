-- 1042_alerta_que_toca_parado.sql
--
-- O alerta que toca sem canal, sem destinatário ou sem chave avisa por e-mail, e a chave dele se confere antes de ligar a denúncia urgente
-- (20261225388600). Nada sai daqui: o endereço não existe e a transação é desfeita. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(15);
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00') \g /dev/null
create function pg_temp.oc(n int) returns uuid language sql immutable as $$ select (lpad(n::text, 8, 'c') || '-1042-4000-8000-000000000000')::uuid $$;

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('10420000-0000-4000-8000-000000000003', 'contratante', 'Conta sintética 1042', 'c1042@frila.test', '1990-01-01', '2026-11-13', now());
insert into privado.conta_equipe (usuario_id) values ('10420000-0000-4000-8000-000000000003');
delete from vault.secrets where name in ('toque_function_url', 'edge_function_url', 'agendador_secret');
-- O banco pode ter o segredo e o endereço gravados na configuração dele: aqui começa sem nenhum dos dois.
set local frila.agendador_secret = '';
set local frila.toque_function_url = '';
delete from pgmq.q_email;
delete from privado.alerta_emitido;
delete from privado.toque_destino;
-- Só os casos deste arquivo entram na conta: o que houver de outro fica assumido por muito tempo.
insert into privado.toque_posse (ocorrencia_id, com, assumido_em)
select c.ocorrencia_id, '10420000-0000-4000-8000-000000000003', '2030-01-01' from privado.toque_casos() c
on conflict (ocorrencia_id) do update set assumido_em = excluded.assumido_em;
insert into privado.toque_destino (membro) values ('U0000000001');
update privado.toque set canal = 'C0000000001', tocado_em = null, resultado = null, pedido = null, falhas = 0;
create function pg_temp.marca() returns boolean language sql as $$ select cumprida_em is not null from privado.denuncia_urgente_condicao where codigo = 'toque' $$;

-- ── A. A conferência da chave ─────────────────────────────────────────────────
select is(privado.conferir_toque(), null, 'A1 sem o endereço e sem o segredo, não há a quem perguntar');
select vault.create_secret('http://funcao.invalid/tocar-alerta', 'toque_function_url') \g /dev/null
select is(privado.conferir_toque(), null, 'A2 nem só com o endereço');
set local frila.agendador_secret = 'segredo-de-teste-1042';
create temp table pedido as select privado.conferir_toque() as id;
select is((select q.url || ' ' || convert_from(q.body, 'UTF8') || ' ' || (q.headers ->> 'x-agendador-secret') from net.http_request_queue q join pedido p on p.id = q.id),
          'http://funcao.invalid/tocar-alerta {"conferir": true} segredo-de-teste-1042', 'A3 com os dois, pede só a conferência');
select ok(not pg_temp.marca(), 'A4 pedir não basta: quem registra é a função');
select privado.confirmar_toque() \g /dev/null
select ok(pg_temp.marca(), 'A5 respondida, fica registrado');

-- ── B. Sem o que precisa, e com caso à espera ─────────────────────────────────
-- Tira uma peça, toca, olha o e-mail e a marca, e volta atrás.
create function pg_temp.sem(p_tira text, p_responde text default null) returns text language plpgsql as $$
declare r text;
begin
  begin
    execute p_tira;
    perform privado.tocar();
    if p_responde is not null then
      insert into net._http_response (id, status_code, content) select t.pedido, 200, p_responde from privado.toque t;
      perform pg_temp.agora('2027-02-11 12:05:00');
      perform privado.tocar();
    end if;
    r := concat_ws(' ', (select resultado from privado.toque),
           coalesce((select string_agg((m.message #>> '{detalhes,falta}') || ' ' || (m.message #> '{detalhes,protocolos}')::text, ' + ')
                       from pgmq.q_email m where m.message ->> 'codigo' = 'toque_falhou'), 'sem e-mail'),
           case when pg_temp.marca() then 'marca de pé' else 'marca caiu' end);
    raise exception 'desfaz' using errcode = 'ZZ001';
  exception when sqlstate 'ZZ001' then null;
  end;
  return r;
end $$;
create function pg_temp.sem_canal() returns text language sql immutable as $$ select 'update privado.toque set canal = null'::text $$;
select is(pg_temp.sem(pg_temp.sem_canal()), 'sem e-mail marca de pé', 'B1 sem caso à espera, não há o que avisar');
insert into public.ocorrencia (id, tipo, motivo, relato, criada_em) values (pg_temp.oc(1), 'denuncia', 'conteudo_intimo', 'Relato sintético', privado.agora());
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo) values (pg_temp.oc(1), 'nome');
select is(pg_temp.sem(x.tira, x.responde), 'bloqueado ' || x.falta || ' ["ccccccc1"] marca caiu', 'B2 ' || x.nome) from (values
  ('sem canal', pg_temp.sem_canal(), null, 'canal'),
  ('sem destinatário', 'delete from privado.toque_destino', null, 'destinatario'),
  ('sem chave, segundo a função', 'select 1', '{"resultado": "bloqueado"}', 'chave'),
  ('sem endereço', 'delete from vault.secrets where name = ''toque_function_url''', null, 'endereco')) x (nome, tira, responde, falta);
select is(pg_temp.sem('select 1', '{"resultado": "enviado"}'), 'enviado sem e-mail marca de pé', 'B3 com tudo de pé, toca e não manda e-mail');

-- ── C. De quanto em quanto tempo ──────────────────────────────────────────────
create function pg_temp.toca_em(em text) returns int language plpgsql as $$
begin
  perform pg_temp.agora(em);
  update privado.toque set tocado_em = null;
  perform privado.tocar();
  return (select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = 'toque_falhou');
end $$;
select pg_temp.sem_canal() \gexec
select is(array[pg_temp.toca_em('2027-02-11 12:00:00'), pg_temp.toca_em('2027-02-11 12:59:00'), pg_temp.toca_em('2027-02-11 13:00:00')], array[1, 1, 2],
          'C1 sem limite gravado, um por hora');
insert into privado.aviso_sem_conta_limite (por_origem, total_intimo, total_violencia, sem_origem_seguidos, proprios_por_hora, vitimas_por_hora, vitimas_por_conteudo,
                                            operador_id, motivo, emails_recibo, emails_comum, emails_vitima, emails_horas)
values (1, 1, 1, 1, 1, 1, 1, '10420000-0000-4000-8000-000000000003', 'valores de teste', 1, 1, 1, 5)
on conflict (unica) do update set emails_recibo = 1, emails_comum = 1, emails_vitima = 1, emails_horas = 5;
select is(array[pg_temp.toca_em('2027-02-11 17:59:00'), pg_temp.toca_em('2027-02-11 18:00:00')], array[2, 3], 'C2 gravado, um por intervalo, mesmo com o limite do dia cheio');

-- ── D. As três falhas seguidas ────────────────────────────────────────────────
select pg_temp.agora('2027-02-12 12:00:00') \g /dev/null
update privado.toque set canal = 'C0000000001', tocado_em = null, pedido = null, falhas = 2;
select privado.confirmar_toque() \g /dev/null
select privado.tocar() \g /dev/null
insert into net._http_response (id, status_code, content) select pedido, 200, '{"resultado": "falhou", "codigo": "invalid_auth"}' from privado.toque;
select pg_temp.agora('2027-02-12 12:05:00') \g /dev/null
select privado.tocar() \g /dev/null
select is((select (m.message #>> '{detalhes,valor}') || ' ' || coalesce(m.message #>> '{detalhes,falta}', '-') || ' ' || (m.message #> '{detalhes,protocolos}')::text
             from pgmq.q_email m where m.message ->> 'codigo' = 'toque_falhou' order by m.msg_id desc limit 1), '3 - ["ccccccc1"]', 'D1 a terceira falha avisa, com quem está à espera');
select ok(not pg_temp.marca(), 'D2 e a conferência de antes deixa de valer');

select * from finish();
rollback;
