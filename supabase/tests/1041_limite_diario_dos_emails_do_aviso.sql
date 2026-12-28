-- 1041_limite_diario_dos_emails_do_aviso.sql
--
-- O limite diário dos e-mails do aviso sem conta (20261225388600): quem para primeiro, a conta por destinatário, a virada do dia, o e-mail
-- junto e a vítima que não coube. Os valores são de mentira. Conta 3: operação da equipe. 11 a 30: profissionais, cada um com a sua foto.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(49);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10410000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00') \g /dev/null
create function pg_temp.nome(n int) returns text language sql immutable as
  $$ select (array['Alfa', 'Bravo', 'Charlie', 'Delta', 'Eco', 'Foxtrote', 'Golfe', 'Hotel', 'India', 'Julieta', 'Quilo', 'Lima', 'Mike', 'Novembro',
                   'Oscar', 'Papa', 'Romeu', 'Sierra', 'Tango', 'Uniforme'])[n - 10] || ' Sintetico' $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', case when n = 3 then 'Operadora Sintética' else pg_temp.nome(n) end, 'p' || n || '@t1041.invalid', '1990-01-01', '2026-11-13', now()
  from unnest(array[3] || array(select generate_series(11, 30))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 30) n;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/1041-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada' from generate_series(11, 30) n;

create temp table aviso (k int primary key, r jsonb);
-- `k` é o apelido; `alvo`, o profissional; cada aviso vem de uma origem, salvo quando `ip` diz outra.
create function pg_temp.avisar(k int, alvo int, extra jsonb default '{}', ip text default null) returns void language sql as $$
  insert into aviso select k, privado.notificar_conteudo(jsonb_build_object(
    'nome', 'Quiteria Avisante', 'email', 'a' || k || '@aviso.invalid', 'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo', 'conteudo', 'foto_perfil',
    'relato', 'Relato sintético do aviso ' || k, 'chave', pg_temp.id(9000 + k),
    'perfil_nome', case when alvo is null then 'Ninguém ' || k else pg_temp.nome(alvo) end) || extra, coalesce(ip, '189.6.' || k || '.9'))
$$;
create function pg_temp.vitima(k int, alvo int) returns void language sql as $$ select pg_temp.avisar(k, alvo, '{"papel":"vitima"}') $$;
create function pg_temp.oc(k int) returns uuid language sql stable as $$ select (r #>> '{corpo,protocolo}')::uuid from aviso where aviso.k = oc.k $$;
create function pg_temp.curto(k int) returns text language sql stable as $$ select left(replace(pg_temp.oc(k)::text, '-', ''), 8) $$;
-- O que aconteceu com cada aviso: alerta próprio ou junto, com recibo ou sem.
create function pg_temp.saiu(variadic ks int[]) returns text language sql stable as $$
  select string_agg(case when s.proprio then 'proprio' else 'junto' end || case when s.recibo then '+recibo' else '' end, ' ' order by u.ordem)
    from unnest(ks) with ordinality u (k, ordem) join privado.aviso_sem_conta s on s.ocorrencia_id = pg_temp.oc(u.k)
$$;
create function pg_temp.gasto(d date) returns int language sql stable as $$ select coalesce((select emails from privado.aviso_sem_conta_gasto where dia = d), 0) $$;
create function pg_temp.emails(c text) returns int language sql stable as $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = c $$;
create function pg_temp.ultimo(c text) returns jsonb language sql stable as
  $$ select m.message -> 'detalhes' from pgmq.q_email m where m.message ->> 'codigo' = c order by m.msg_id desc limit 1 $$;
-- A conta feita por fora: o que a função de e-mail mandaria com o que está na fila, um por destinatário.
create function pg_temp.destinatarios() returns int language sql stable as $$
  select coalesce(sum(case when m.message ->> 'tipo' = 'denuncia'
                           then (select (d ->> 'equipe_pendente')::boolean::int + (d ->> 'autor_pendente')::boolean::int
                                   from privado.dados_do_email((m.message ->> 'ocorrencia_id')::uuid) d)
                           else 1 end), 0)::int from pgmq.q_email m
$$;
create function pg_temp.limites(r int, c int, v int, h int) returns void language sql as
  $$ select privado.mudar_limite_dos_emails_do_aviso(r, c, v, h, pg_temp.id(3), 'valores de teste') $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'passou';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
delete from pgmq.q_email;
delete from privado.alerta_emitido;
delete from privado.aviso_sem_conta_gasto;
delete from privado.aviso_sem_conta_limite;

-- ── A. Os valores, gravados na operação ───────────────────────────────────────
select is(pg_temp.tenta('select pg_temp.limites(4, 7, 12, 3)'), 'nao_encontrado limite', 'A1 antes dos outros limites, não grava');
select privado.mudar_limite_do_aviso(1000, 1000, 1000, 1000, 1000, 1000, 1000, pg_temp.id(3), 'valores de teste') \g /dev/null
select privado.mudar_limite_do_recibo(1000, 1000, 1000, pg_temp.id(3), 'valores de teste') \g /dev/null
select is(pg_temp.tenta(format('select privado.mudar_limite_dos_emails_do_aviso(4, 7, 12, 3, %L, %L)', pg_temp.id(11), 'x')), 'sem_permissao operador_id', 'A2 só a equipe grava');
select is(pg_temp.tenta(format('select privado.mudar_limite_dos_emails_do_aviso(4, 7, 12, 3, %L, %L)', pg_temp.id(3), ' ')), 'campo_obrigatorio motivo', 'A3 com o motivo');
select is(pg_temp.tenta('select pg_temp.limites(4, 7, null, 3)'), 'campo_obrigatorio limite', 'A4 e os quatro valores');
select throws_ok(format('select pg_temp.limites(%s)', x.v), '23514', null, 'A5 ' || x.nome) from (values
  ('0, 7, 12, 3', 'recibo em zero, não'), ('8, 7, 12, 3', 'o recibo não passa do alerta comum'), ('4, 13, 12, 3', 'nem o comum passa do da vítima'),
  ('4, 7, 12, 0', 'sem intervalo, não'), ('4, 7, 12, 25', 'nem mais de um dia de intervalo')) x (v, nome);

-- ── B. Sem os valores, tudo sai como antes ────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = false;
select pg_temp.avisar(1, 11) \g /dev/null
select is(pg_temp.saiu(1), 'proprio+recibo', 'B1 sem o limite do dia, saem o alerta próprio e o recibo');
select is(pg_temp.gasto('2027-02-11'), 3, 'B2 e a conta já anda: a equipe duas vezes e quem avisou');
select pg_temp.limites(4, 7, 12, 3) \g /dev/null
select is((select (valores ->> 'emails_vitima') || ' ' || (valores ->> 'motivo') from privado.aviso_sem_conta_limite_historico order by id desc limit 1),
          '12 valores de teste', 'B3 cada mudança fica no histórico');

-- ── C. Quem para primeiro ─────────────────────────────────────────────────────
select pg_temp.avisar(2, 12) \g /dev/null
select pg_temp.avisar(3, 13) \g /dev/null
-- O recibo não para no limite do dia (20261225395000): passando do dele, sai sem contar, e o lugar dos alertas é o mesmo.
select is(pg_temp.saiu(2, 3), 'proprio+recibo proprio+recibo', 'C1 o recibo sai sem tomar o lugar: o alerta comum ainda sai');
select is(pg_temp.gasto('2027-02-11'), 7, 'C2 gasto o que cabia aos dois');
select pg_temp.avisar(4, 14) \g /dev/null
select is(pg_temp.saiu(4), 'junto+recibo', 'C3 o alerta comum para depois, e o aviso entra');
select pg_temp.vitima(5, 15) \g /dev/null
select pg_temp.vitima(6, 16) \g /dev/null
select is(pg_temp.saiu(5, 6), 'proprio+recibo proprio+recibo', 'C4 o da vítima ainda tem lugar');
select pg_temp.vitima(7, 17) \g /dev/null
select is(pg_temp.saiu(7), 'junto+recibo', 'C5 sem lugar para os dois e-mails dela, vai no junto');
select is(array[pg_temp.emails('avisos_de_vitimas'), pg_temp.gasto('2027-02-11')], array[1, 12], 'C6 e o alerta das vítimas, que ainda cabia, sai na hora');
select ok(pg_temp.ultimo('avisos_de_vitimas') -> 'protocolos' ? pg_temp.curto(7), 'C7 com o protocolo dela');
select pg_temp.avisar(8, null, '{}', '189.7.7.7') \g /dev/null
select pg_temp.avisar(9, null, '{}', '189.7.7.7') \g /dev/null
select pg_temp.avisar(10, null, '{}', '189.7.7.7') \g /dev/null
select pg_temp.avisar(11, null, '{}', '189.7.7.7') \g /dev/null
select is(array[pg_temp.emails('denuncias_urgentes_em_volume'), pg_temp.gasto('2027-02-11')], array[0, 12], 'C8 passado o limite, o alerta de volume também não sai');
select is(array[pg_temp.gasto('2027-02-11'), pg_temp.destinatarios()], array[12, 22], 'C9 a conta do dia é a mesma; os recibos além do limite saem a mais, sem contar');

-- ── D. O e-mail junto ─────────────────────────────────────────────────────────
select is(privado.vigiar_avisos_sem_conta(), 1, 'D1 o junto sai com o limite cheio');
select ok(pg_temp.ultimo('avisos_sem_conta') -> 'protocolos' @> to_jsonb(array[pg_temp.curto(5), pg_temp.curto(6), pg_temp.curto(7)]), 'D2 com o protocolo de cada vítima no ar');
select ok(not pg_temp.ultimo('avisos_sem_conta') -> 'protocolos' ? pg_temp.curto(4), 'D3 e sem o de quem não é vítima');
select is(array[pg_temp.gasto('2027-02-11'), pg_temp.destinatarios()], array[13, 23], 'D4 ele entra na conta');
select pg_temp.agora('2027-02-11 14:59:00') \g /dev/null
select pg_temp.vitima(12, 18) \g /dev/null
select is(privado.vigiar_avisos_sem_conta(), 0, 'D5 antes do intervalo não sai outro');
select is(array[pg_temp.emails('avisos_de_vitimas'), pg_temp.gasto('2027-02-11')], array[1, 13], 'D6 nem o das vítimas, sem lugar no dia');
select ok(exists (select 1 from privado.toque_casos() c where c.ocorrencia_id = pg_temp.oc(12) and c.cala_ate is null), 'D7 e a vítima que chegou está no alerta que toca');
select pg_temp.agora('2027-02-11 15:00:00') \g /dev/null
select is(privado.vigiar_avisos_sem_conta(), 1, 'D8 cumprido o intervalo, sai');
select ok(pg_temp.ultimo('avisos_sem_conta') -> 'protocolos' ? pg_temp.curto(12), 'D9 com o protocolo da vítima que chegou no meio');
select pg_temp.avisar(13, null, '{"parece_menor":"sim"}') \g /dev/null
select pg_temp.agora('2027-02-11 18:00:00') \g /dev/null
select privado.vigiar_avisos_sem_conta() \g /dev/null
select ok(pg_temp.ultimo('avisos_sem_conta') -> 'protocolos' ? pg_temp.curto(13), 'D10 o caso de criança que não coube também tem o protocolo nele');

-- ── E. A vítima no meio de uma enxurrada, com o alerta que toca parado ────────
select pg_temp.agora('2027-02-11 18:10:00') \g /dev/null
select pg_temp.vitima(100 + n, null) from generate_series(1, 30) n \g /dev/null
select pg_temp.vitima(20, 19) \g /dev/null
select pg_temp.vitima(200 + n, null) from generate_series(1, 30) n \g /dev/null
select is(pg_temp.saiu(20), 'junto+recibo', 'E1 ela chega no meio de sessenta, com o dia cheio');
select ok(exists (select 1 from privado.toque_casos() c where c.ocorrencia_id = pg_temp.oc(20) and c.cala_ate is null), 'E2 está no alerta que toca');
update privado.toque set canal = null, tocado_em = null, pedido = null, falhas = 0;
select privado.tocar() \g /dev/null
select ok(pg_temp.ultimo('toque_falhou') -> 'protocolos' ? pg_temp.curto(20), 'E3 com ele parado, o e-mail da reserva traz o protocolo dela, sem corte');
select pg_temp.agora('2027-02-11 21:00:00') \g /dev/null
select privado.vigiar_avisos_sem_conta() \g /dev/null
select ok(pg_temp.ultimo('avisos_sem_conta') -> 'protocolos' ? pg_temp.curto(20), 'E4 e o e-mail junto também');
select is(array[pg_temp.gasto('2027-02-11'), pg_temp.destinatarios()], array[17, 90], 'E5 a conta segue certa, e os recibos saem a mais');
-- Doze do limite, quatro juntos e um do alerta parado: a enxurrada não gastou nada.
select is(pg_temp.gasto('2027-02-11'), 17, 'E6 e a enxurrada não gastou nenhum a mais');

-- ── F. A virada do dia ────────────────────────────────────────────────────────
select pg_temp.agora('2027-02-11 23:49:59') \g /dev/null
select pg_temp.vitima(30, 21) \g /dev/null
select is(pg_temp.saiu(30), 'junto+recibo', 'F1 até o fim do dia UTC, vale o mesmo limite');
select pg_temp.agora('2027-02-12 00:00:00') \g /dev/null
select pg_temp.avisar(31, 22) \g /dev/null
select is(array[pg_temp.saiu(31), pg_temp.gasto('2027-02-12')::text], array['proprio+recibo', '3'], 'F2 à meia-noite UTC começa outro');
select pg_temp.agora('2027-02-12 03:00:00') \g /dev/null
select pg_temp.avisar(32, 23) \g /dev/null
select is(array[pg_temp.saiu(32), pg_temp.gasto('2027-02-12')::text], array['proprio+recibo', '5'], 'F3 e a meia-noite de Brasília não muda nada');
select pg_temp.agora('2027-02-12 23:50:00') \g /dev/null
select pg_temp.avisar(33, 24) \g /dev/null
select is(array[pg_temp.gasto('2027-02-12'), pg_temp.gasto('2027-02-13')], array[7, 2], 'F4 perto da virada o e-mail conta nos dois dias, porque pode sair no seguinte');

-- Cada alerta comum a todos sai uma vez por hora: o que não sai não gasta.
select pg_temp.agora('2027-02-13 12:00:00') \g /dev/null
select privado.mudar_limite_do_aviso(1000, 1000, 1000, 1000, 1000, 0, 1000, pg_temp.id(3), 'valores de teste') \g /dev/null
select pg_temp.vitima(50, 27) \g /dev/null
select pg_temp.vitima(51, 28) \g /dev/null
select is(array[pg_temp.emails('avisos_de_vitimas'), pg_temp.gasto('2027-02-13')], array[2, 4], 'F5 a segunda vítima da hora não gasta o alerta que já saiu');
select privado.mudar_limite_do_aviso(1000, 1000, 1000, 1000, 1000, 1000, 1000, pg_temp.id(3), 'valores de teste') \g /dev/null
-- O caso de criança tem o lugar da vítima, mesmo avisado por outra pessoa.
select pg_temp.avisar(52, 29) \g /dev/null
select pg_temp.avisar(53, null) \g /dev/null
select pg_temp.avisar(54, null, '{"parece_menor":"sim"}') \g /dev/null
select is(array[pg_temp.saiu(52, 53, 54), pg_temp.gasto('2027-02-13')::text], array['proprio+recibo junto+recibo proprio+recibo', '8'],
          'F6 sem lugar para o alerta comum, o caso de criança avisado por outra pessoa ainda tem o seu');

-- ── G. O e-mail a quem publicou ───────────────────────────────────────────────
select pg_temp.agora('2027-02-14 12:00:00') \g /dev/null
update privado.denuncia_urgente_chave set ligada = true;
delete from pgmq.q_email;
select pg_temp.avisar(40, 25, '{"parece_menor":"nao"}') \g /dev/null
select is(array[pg_temp.gasto('2027-02-14'), (select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'conteudo_escondido')], array[2, 1],
          'G1 o aviso que tira do ar conta o e-mail a quem publicou e o recibo');
select pg_temp.avisar(41, 25) \g /dev/null
select is(array[pg_temp.gasto('2027-02-14'), pg_temp.destinatarios()], array[3, 3], 'G2 o segundo aviso do mesmo conteúdo só manda o recibo');
update privado.aviso_sem_conta_gasto set emails = 12 where dia = '2027-02-14';
select pg_temp.avisar(42, 26) \g /dev/null
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'conteudo_escondido'), 2, 'G3 com o dia cheio, quem publicou é avisado do mesmo jeito');
select is(pg_temp.gasto('2027-02-14'), 13, 'G4 e a conta anda');

-- ── H. Quem pode ──────────────────────────────────────────────────────────────
select is((select string_agg(p.proname, ', ' order by p.proname) from pg_proc p
            where p.pronamespace = 'privado'::regnamespace
              and p.proname in ('gastar_email_do_aviso', 'alertar_no_limite', 'alertar_da_reserva', 'avisar_toque_parado', 'mudar_limite_dos_emails_do_aviso',
                                'confirmar_toque', 'conferir_toque')
              and has_function_privilege('service_role', p.oid, 'execute')), 'conferir_toque, confirmar_toque, mudar_limite_dos_emails_do_aviso', 'H1 de fora só se chama o que é da operação');
select ok(not has_table_privilege('service_role', 'privado.aviso_sem_conta_gasto', 'select') and not has_table_privilege('authenticated', 'privado.aviso_sem_conta_gasto', 'select'),
          'H2 e a conta do dia não se lê nem se grava de fora');

select * from finish();
rollback;
