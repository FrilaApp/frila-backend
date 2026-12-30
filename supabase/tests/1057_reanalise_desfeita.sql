-- 1057_reanalise_desfeita.sql
--
-- A equipe volta atrás na decisão da reanálise (20261225407000): prévia e confirmação, o que cai junto, o registro do que valia,
-- as recusas e o que continua valendo. Ids `10570000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1057';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
set local frila.problema_no_endereco = 'nao';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
-- O envio do alerta sai na hora, e a função de e-mail o confirma (20261225410000).
create function pg_temp.envia() returns trigger language plpgsql as $$
begin
  perform privado.confirmar_aviso_de_apagamento(new.message ->> 'codigo');
  return null;
end $$;
create trigger envio_na_hora after insert on pgmq.q_email for each row
  when (new.message ->> 'codigo' like 'apagamento_em_7_dias_%') execute function pg_temp.envia();
select plan(73);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10570000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 é da casa; 3 é da equipe; 11 a 15 são denunciados; 21 a 29 denunciam, um por caso.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1057.invalid', now(), now(), false, false
  from unnest(array[1, 3, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta,
       case n when 15 then 'Zuleica Quirino Sintetica' when 44 then 'Yolanda Prazeres Sintetica' else 'Conta Sintética' end,
       'p' || n || '@t1057.invalid', '+55619990057' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42]) n;
update public.profissional set apresentacao = 'Apresentação original sintética', onde_trabalhei = 'Lugares originais sintéticos', cursos = array['Curso sintético']
 where id = pg_temp.id(111);
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1057', '99999999999900', 'food_service', 'Rua Sintética 1057', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1057, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético ' || v,
       'Observação sintética ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[31, 32]) v;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(50 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/1057-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from unnest(array[12, 13, 14, 40]) n;
insert into storage.objects (bucket_id, name) select 'midia-perfil', 'perfil/1057-' || n || '.jpg' from unnest(array[12, 13, 14, 40]) n;

create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, vaga int default null, chamada int default null, turno int default null)
returns uuid language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.como(conta);
  v := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => pg_temp.id(alvo), motivo => 'violencia_mulher', relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => case when vaga is null then null else pg_temp.id(vaga) end,
    parece_menor => 'nao', papel => case when conteudo = 'nome' then 'outra_pessoa' end,
    chamada_id => case when chamada is null then null else pg_temp.id(chamada) end, turno_id => case when turno is null then null else pg_temp.id(turno) end);
  perform pg_temp.como(null);
  return (v ->> 'ocorrencia_id')::uuid;
end $$;
create temp table caso (k text primary key, oc uuid);
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.esc(k text) returns uuid language sql as $$
  select coalesce((select escondido_id from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc(k)),
                  (select id from privado.conteudo_escondido where conteudo = 'nome' and original ->> 'ocorrencia_id' = pg_temp.oc(k)::text)) $$;
create function pg_temp.manter(k text) returns void language sql as
  $$ select privado.aplicar_decisao(pg_temp.oc(k), 'manter', 'O conteúdo está dentro das regras', pg_temp.id(3), '{}', false, null) $$;
create function pg_temp.guardado(k text) returns jsonb language sql as
  $$ select nao_voltou - 'passou_em' from privado.conteudo_escondido where id = pg_temp.esc(k) $$;
create function pg_temp.marca(k text, acao text) returns jsonb language sql as
  $$ select privado.operacao_marcar_contestacao(pg_temp.oc(k), acao, 'Contestação recebida por e-mail', pg_temp.id(3)) $$;
create function pg_temp.le(k text, op int default 3) returns jsonb language sql as
  $$ select privado.operacao_ler_original(pg_temp.oc(k), 'Reexaminar o caso contestado', pg_temp.id(op)) $$;
create function pg_temp.rotina(em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  perform privado.apagar_conteudo_retirado_vencido();
end $$;


create function pg_temp.valida(k text) returns text language sql as
  $$ select (privado.apagar_original_validado(pg_temp.esc(k)) - 'o_que')::text $$;
-- O comando sem o código só mostra; com o código da prévia, faz.
create function pg_temp.previa(k text, regra text default 'ofensa', codigo text default null) returns jsonb language sql as
  $$ select privado.operacao_aceitar_contestacao(pg_temp.oc(k), regra, 'O texto ofende, na reanálise', pg_temp.id(3), codigo) $$;
create function pg_temp.aceita(k text, regra text default 'ofensa') returns jsonb language plpgsql as $$
begin
  return pg_temp.previa(k, regra, pg_temp.previa(k, regra) ->> 'confirmacao');
end $$;
create function pg_temp.decisao(k text) returns text language sql as $$
  select concat_ws('|', decisao, regra_aplicada, to_char(decidido_em at time zone 'UTC', 'YYYY-MM-DD')) from privado.conteudo_escondido where id = pg_temp.esc(k) $$;
create function pg_temp.fila(k text, tipo text) returns int language sql as $$
  select count(*)::int from pgmq.q_email where message ->> 'tipo' = tipo and message ->> 'escondido_id' = pg_temp.esc(k)::text $$;
create function pg_temp.envio(k text, tipo text) returns jsonb language sql as
  $$ select privado.dados_do_email_da_decisao(tipo, pg_temp.esc(k)) $$;
create function pg_temp.enviado(k text, tipo text) returns void language sql as
  $$ select privado.registrar_email_da_decisao(tipo, pg_temp.esc(k)) $$;

-- Um caso de texto do perfil até a reanálise ter concluído que houve violação, sem contestação nova.
create function pg_temp.reanalisado(k text, quem int, alvo int) returns void language plpgsql as $$
begin
  update public.profissional set apresentacao = 'Texto que violava sintético ' || k where id = pg_temp.id(100 + alvo);
  insert into caso values (k, pg_temp.denuncia(quem, 'profissional', 100 + alvo, 'texto_perfil'));
  update public.profissional set apresentacao = 'Texto trocado sintético ' || k where id = pg_temp.id(100 + alvo);
  update privado.conteudo_escondido set email_escondido_em = privado.agora() where id = pg_temp.esc(k);
  perform pg_temp.manter(k);
  perform pg_temp.marca(k, 'em_analise');
  perform pg_temp.aceita(k);
end $$;
create function pg_temp.desfazer(k text, codigo text default null, op int default 3, just text default null) returns jsonb language sql as
  $$ select privado.operacao_desfazer_reanalise(pg_temp.oc(k), 'O conteúdo está dentro das regras', pg_temp.id(op), codigo, just) $$;
-- A pessoa 3 decidiu as anteriores, então justifica.
create function pg_temp.desfaz(k text) returns jsonb language plpgsql as $$
begin
  return pg_temp.desfazer(k, pg_temp.desfazer(k) ->> 'confirmacao', 3, 'Só eu da equipe estava disponível');
end $$;
create function pg_temp.avisos(k text) returns setof privado.aviso_da_reanalise_desfeita language sql as
  $$ select * from privado.aviso_da_reanalise_desfeita where escondido_id = pg_temp.esc(k) $$;
create function pg_temp.manda(k text, quem text) returns jsonb language sql as $$
  select privado.dados_do_email_da_decisao('decisao_desfeita', a.id) from pg_temp.avisos(k) a
   where a.lado = quem order by a.criado_em, a.id limit 1 $$;
create function pg_temp.recusa(k text, op int default 3) returns text language plpgsql as $$
begin
  perform pg_temp.desfazer(k, null, op);
  return 'aceitou';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code');
end $$;
create function pg_temp.tenta_desfazer(k text) returns text language plpgsql as $$
begin
  perform pg_temp.desfazer(k, pg_temp.desfazer(k) ->> 'confirmacao');
  return 'aceitou';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code');
end $$;
create function pg_temp.linha(k text) returns privado.conteudo_escondido language sql as
  $$ select * from privado.conteudo_escondido where id = pg_temp.esc(k) $$;
create function pg_temp.pedidos(k text) returns int language sql as
  $$ select count(*)::int from pgmq.q_email where message ->> 'escondido_id' = pg_temp.esc(k)::text $$;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(11)), (pg_temp.id(42)), (pg_temp.id(43));

-- Prepara uma condição, roda a prévia, devolve a recusa (ou "aceitou") e desfaz a condição.
create function pg_temp.com(prep text, k text, op int default 3, motivo text default 'O conteúdo está dentro das regras') returns text
language plpgsql as $$
declare r text;
begin
  begin
    if prep <> '' then execute prep; end if;
    begin
      perform privado.operacao_desfazer_reanalise(pg_temp.oc(k), motivo, pg_temp.id(op));
      r := 'aceitou';
    exception when sqlstate 'PGRST' then
      r := concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details');
    end;
    raise exception 'desfaz' using errcode = 'FR003';
  exception when sqlstate 'FR003' then
    return r;
  end;
end $$;
-- Outra denúncia sobre o mesmo registro.
create function pg_temp.outra_denuncia(n int, k text, quem int, alvo int, relato text default 'Relato sintético', aberta boolean default false) returns uuid
language plpgsql as $$
begin
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, resolvido_em, resultado)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(quem), pg_temp.id(alvo), 'violencia_mulher', relato,
          case when aberta then null else privado.agora() end, case when aberta then null else 'Encerrada no teste' end);
  insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id) values (pg_temp.id(n), pg_temp.esc(k));
  return pg_temp.id(n);
end $$;
-- Outro registro do mesmo conteúdo, ainda sem decisão.
create function pg_temp.outro_registro(n int, k text) returns uuid language plpgsql as $$
begin
  insert into privado.conteudo_escondido
  select (jsonb_populate_record(c, jsonb_build_object('id', pg_temp.id(n), 'decisao', null, 'regra_aplicada', null, 'decisao_motivo', null,
            'decidido_em', null, 'decidido_por', null, 'classificacao', null, 'classificada_por', null, 'reanalise_em', null,
            'devolvido_em', null, 'nao_voltou', null))).*
    from privado.conteudo_escondido c where c.id = pg_temp.esc(k);
  return pg_temp.id(n);
end $$;

-- ── A. Recusas ───────────────────────────────────────────────────────────────
update public.profissional set apresentacao = 'Texto que violava sintético a' where id = pg_temp.id(111);
insert into caso values ('a', pg_temp.denuncia(21, 'profissional', 111, 'texto_perfil'));
update public.profissional set apresentacao = 'Texto trocado sintético a' where id = pg_temp.id(111);
update privado.conteudo_escondido set email_escondido_em = privado.agora() where id = pg_temp.esc('a');
select pg_temp.manter('a');
select pg_temp.marca('a', 'em_analise');
select is(pg_temp.recusa('a'), 'sem_reanalise_para_desfazer', 'A1 sem decisão de reanálise não há o que desfazer');
select pg_temp.aceita('a');
select is(pg_temp.recusa('a'), 'sem_contestacao_aberta', 'A2 sem a contestação de quem publicou, não se desfaz');
select pg_temp.marca('a', 'em_analise');
select is(pg_temp.recusa('a', 21) || ' ' || pg_temp.recusa('a', 11), 'sem_permissao sem_permissao', 'A3 nem quem é de fora da equipe, nem quem é parte no caso');
select pg_temp.envio('a', 'decisao_reanalise') \g /dev/null
select is(pg_temp.recusa('a'), 'aguarde_o_envio', 'A4 com o e-mail da reanálise saindo, espera');
select pg_temp.agora('2027-01-11 12:05:00');

select is(pg_temp.tenta_desfazer('a'), 'justificativa_insuficiente', 'A6 quem já decidiu no caso só desfaz justificando');
select is((select (pg_temp.desfazer('a') ->> 'mesma_pessoa') || ' ' || (pg_temp.desfazer('a', null, 42) ->> 'mesma_pessoa')),
  'true false', 'A7 a prévia avisa quem já decidiu, e não avisa outra pessoa');
-- Duas outras denúncias do mesmo registro: uma sem resultado mandado, outra que o recebeu depois da reanálise.
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, resolvido_em, resultado)
select pg_temp.id(n), 'denuncia', pg_temp.id(quem), pg_temp.id(11), 'violencia_mulher', 'Relato sintético', privado.agora(), 'Encerrada no teste'
  from (values (801, 30), (802, 32)) x (n, quem);
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id, email_decisao_em)
values (pg_temp.id(801), pg_temp.esc('a'), null), (pg_temp.id(802), pg_temp.esc('a'), privado.agora());

-- ── B. A prévia ──────────────────────────────────────────────────────────────
create temp table visto as select pg_temp.desfazer('a') as r;
select is((select (r ->> 'confirmada') || ' ' || (r ->> 'decisao') || ' ' || (r -> 'antes' ->> 'regra') || ' ' || (r ->> 'original_guardado') || ' ' || (r ->> 'conta_suspensa') from visto),
  'false manter ofensa true false', 'B1 a prévia diz o que valia e o que passa a valer');
select is((select string_agg((x ->> 'lado') || ' ' || (x ->> 'modelo'), ', ' order by x ->> 'lado', x ->> 'protocolo')
             from visto, jsonb_array_elements(r -> 'emails') x) || ' ' || (select r ->> 'email_a_mao' from visto),
  'quem_denunciou desfeita_denunciou, quem_denunciou desfeita_denunciou, quem_publicou desfeita_publicou false',
  'B2 a prévia mostra os e-mails: quem publicou e quem ouviu que houve violação');
select ok((select r::text !~ '@' and not exists (select 1 from jsonb_array_elements(r -> 'emails') x where x ? 'para') from visto),
  'B5 e não mostra o endereço de ninguém');
select is(pg_temp.desfazer('a', 'errado') ->> 'confirmada', 'false', 'B3 com o código errado, não faz');
select ok((pg_temp.linha('a')).decisao = 'retirar' and privado.contestacao_pendente(pg_temp.esc('a'))
          and (pg_temp.linha('a')).reanalises_desfeitas = '[]'
          and not exists (select 1 from pg_temp.avisos('a'))
          and not exists (select 1 from privado.equipe_registro where acao = 'reanalise_desfeita' and ocorrencia_id = pg_temp.oc('a')),
  'B4 a prévia não muda nada');

-- ── C. Desfaz ────────────────────────────────────────────────────────────────
-- Três semanas depois da reanálise: o prazo conta desta decisão.
select pg_temp.agora('2027-02-01 12:00:00');
insert into privado.codigo_de_texto (codigo, escondido_id) values (repeat('a', 64), pg_temp.esc('a'));
create temp table antes as select (select count(*) from privado.decisoes_da_denuncia(pg_temp.id(11))) as arquivo, pg_temp.pedidos('a') as pedidos;
select is(pg_temp.desfaz('a') ->> 'confirmada', 'true', 'C1 com o código da prévia, desfaz');
select is(pg_temp.decisao('a'), 'manter|2027-02-01', 'C2 a decisão volta a ser manter, sem regra, contada de hoje');
select ok((pg_temp.linha('a')).classificacao is null and (pg_temp.linha('a')).reanalise_em is null, 'C3 a classificação sai');
select is((select concat_ws(' ', x ->> 'regra', x ->> 'classificacao', (x ->> 'desfeita_por' = pg_temp.id(3)::text)::text, x ->> 'porque')
             from (select (pg_temp.linha('a')).reanalises_desfeitas -> 0 as x) y),
  'ofensa ofensa true O conteúdo está dentro das regras', 'C4 o que valia fica guardado, com quem desfez e por quê');
select ok(not privado.contestacao_pendente(pg_temp.esc('a'))
          and exists (select 1 from privado.equipe_registro where acao = 'reanalise_desfeita' and ocorrencia_id = pg_temp.oc('a')),
  'C5 a contestação fica respondida e a equipe registra');
select ok(pg_temp.envio('a', 'decisao_reanalise') is null and pg_temp.pedidos('a') = (select pedidos from antes)
          and (select count(*) from pgmq.q_email q join pg_temp.avisos('a') a on a.id::text = q.message ->> 'aviso_id') = 3,
  'C6 o e-mail da reanálise não sai mais, e há um pedido para cada e-mail novo');
select is((select (x.d ->> 'modelo') || ' ' || (x.d ->> 'outro_bloqueio') || ' ' || (x.d ->> 'motivo') from (select pg_temp.manda('a', 'publicou') as d) x),
  'desfeita_publicou false O conteúdo está dentro das regras', 'C13 o envio a quem publicou leva o motivo, sem outro bloqueio');
select is(pg_temp.manda('a', 'publicou'), '{"aguardar": true}'::jsonb, 'C14 uma segunda leitura, com a primeira mandando, espera');
select privado.registrar_email_da_decisao('decisao_desfeita', (select id from pg_temp.avisos('a') where lado = 'publicou'));
select ok(pg_temp.manda('a', 'publicou') is null and pg_temp.manda('a', 'denunciou') ->> 'modelo' = 'desfeita_denunciou',
  'C15 marcado um, ele não sai de novo, e o outro continua por mandar');
select is((select (pg_temp.linha('a')).reanalises_desfeitas -> 0 ->> 'justificativa_da_mesma_pessoa'), 'Só eu da equipe estava disponível',
  'C16 a justificativa de quem já decidiu fica registrada');
select is((select arquivo from antes)::text || ' ' || (select count(*) from privado.decisoes_da_denuncia(pg_temp.id(11))), '1 0',
  'C7 o arquivo dos dados deixa de mostrar a retirada');
select ok(not exists (select 1 from privado.retiradas() t where t.retirada = pg_temp.esc('a')), 'C8 e ela sai da fila de classificação');
select is((select count(*)::int from privado.codigo_de_texto where codigo = repeat('a', 64)), 0, 'C9 o bloqueio de republicar cai');
select is(pg_temp.recusa('a'), 'sem_reanalise_para_desfazer', 'C10 rodar de novo não faz nada');
select pg_temp.rotina('2027-02-15 12:00:00');
select ok(pg_temp.guardado('a') is not null, 'C11 o guardado segue o prazo do "manter"');
select pg_temp.rotina('2027-02-17 12:00:00');
select is(pg_temp.guardado('a'), null, 'C12 e sai depois dele');

-- ── D. O original que já não existe ──────────────────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
select pg_temp.reanalisado('d', 22, 12);
select pg_temp.agora('2027-07-20 12:00:00');
select privado.vigiar_contestacoes();
select pg_temp.rotina('2027-07-27 12:00:00');
select is(pg_temp.guardado('d'), null, 'D1 passado o prazo, o original saiu');
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora() where id = pg_temp.id(12);
create function pg_temp.sem_justificar(k text, op int) returns text language plpgsql as $$
begin
  return pg_temp.desfazer(k, pg_temp.desfazer(k, null, op) ->> 'confirmacao', op) ->> 'confirmada';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code');
end $$;
select is(pg_temp.sem_justificar('d', 42), 'justificativa_insuficiente', 'D4 sem o original não há contestação: só desfaz justificando');
select is((select (r ->> 'confirmada') || ' ' || (r ->> 'original_guardado') || ' ' || coalesce(r ->> 'original_sai_a_partir_de', 'nada')
             from (select pg_temp.desfaz('d') as r) x), 'true false nada', 'D2 desfaz sem a contestação, que já não se marca, e diz que não há original');
select is((select string_agg(lado, ',' order by lado) from pg_temp.avisos('d')), 'denunciou', 'D3 conta excluída não recebe e-mail');
select is((pg_temp.linha('d')).reanalises_desfeitas -> 0 ->> 'justificativa_sem_contestacao', 'Só eu da equipe estava disponível',
  'D5 e a justificativa fica registrada');

-- ── E. Separado, apuração de menor e validado ───────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
select pg_temp.reanalisado('e', 23, 13);
select pg_temp.marca('e', 'em_analise');
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('e');
select is(pg_temp.recusa('e'), 'caso_separado', 'E1 o caso separado segue o roteiro dele');
select pg_temp.reanalisado('f', 24, 14);
select pg_temp.marca('f', 'em_analise');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.oc('f'), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste');
select is(pg_temp.recusa('f'), 'caso_separado', 'E2 e o que tem apuração de menor também');
select pg_temp.reanalisado('k', 31, 18);
select pg_temp.marca('k', 'em_analise');
select set_config('frila.troca_de_classificacao', 'correcao', true);
update privado.conteudo_escondido set classificacao = 'crianca' where id = pg_temp.esc('k');
select set_config('frila.troca_de_classificacao', '', true);
select is(pg_temp.recusa('k'), 'caso_separado', 'E3 nem o que a equipe classificou como caso de criança');

-- ── F. Outro caso com violação no mesmo conteúdo, e conta suspensa ───────────
update public.profissional set apresentacao = 'Texto que violava sintético g1' where id = pg_temp.id(116);
insert into caso values ('g1', pg_temp.denuncia(25, 'profissional', 116, 'texto_perfil'));
select privado.aplicar_decisao(pg_temp.oc('g1'), 'retirar', 'O texto ofende', pg_temp.id(3), '{}', false, 'ofensa');
select is(pg_temp.recusa('g1'), 'sem_reanalise_para_desfazer', 'F3 retirada que não veio de reanálise não se desfaz por aqui');
select pg_temp.agora('2027-01-11 13:00:00');
select pg_temp.reanalisado('g2', 26, 16);
select pg_temp.marca('g2', 'em_analise');
update public.usuario set estado = 'suspensa' where id = pg_temp.id(16);
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora() where id = pg_temp.id(26);
select is((select (r -> 'outros_casos_com_violacao' = jsonb_build_array(pg_temp.oc('g1')))::text || ' ' || (r ->> 'conta_suspensa')
             from (select pg_temp.desfazer('g2') as r) x), 'true true', 'F1 a prévia mostra o outro caso e a conta suspensa');
select pg_temp.desfaz('g2') \g /dev/null
select is((select decisao from privado.conteudo_escondido where id = pg_temp.esc('g1')), 'retirar', 'F2 o outro caso continua valendo');
select is((select bool_and(outro_bloqueio) from pg_temp.avisos('g2')), true, 'F4 com o outro caso em pé, os e-mails não prometem envio de novo');
select is((select string_agg(lado, ',' order by lado) from pg_temp.avisos('g2')), 'publicou', 'F5 quem denunciou e teve a conta excluída não recebe');

-- ── G. De novo, e o nome ─────────────────────────────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
select pg_temp.reanalisado('h', 27, 17);
select pg_temp.marca('h', 'em_analise');
select pg_temp.desfaz('h') \g /dev/null
create temp table primeiro as select id from pg_temp.avisos('h') where lado = 'publicou';
select pg_temp.marca('h', 'em_analise');
select pg_temp.aceita('h');
select is(privado.dados_do_email_da_decisao('decisao_desfeita', (select id from primeiro)), null,
  'G3 decidido de novo, o e-mail que ainda não saiu se descarta');
select pg_temp.marca('h', 'em_analise');
select pg_temp.desfaz('h') \g /dev/null
select is(jsonb_array_length((pg_temp.linha('h')).reanalises_desfeitas), 2, 'G1 reanalisado e desfeito de novo, os dois ficam guardados');
insert into caso values ('nome', pg_temp.denuncia(28, 'profissional', 115, 'nome'));
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'trocar', 'motivo sintético');
update public.usuario set nome = 'Nome Novo Sintetico' where id = pg_temp.id(15);
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'devolver', 'motivo sintético');
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.oc('nome');
select pg_temp.marca('nome', 'em_analise');
select pg_temp.aceita('nome');
select pg_temp.marca('nome', 'em_analise');
-- A denúncia do nome pode estar ligada ao registro: mesmo assim, os dois e-mails são à mão.
update privado.denuncia_detalhe set escondido_id = pg_temp.esc('nome') where ocorrencia_id = pg_temp.oc('nome');
update public.usuario set estado = 'suspensa' where id = pg_temp.id(15);
select is(pg_temp.desfazer('nome') ->> 'conta_suspensa', 'true', 'G7 sobre nome, a prévia também avisa a conta suspensa');
select is(privado.operacao_desfazer_reanalise(pg_temp.oc('nome'), 'Outro motivo, visto por ninguém', pg_temp.id(3),
            pg_temp.desfazer('nome') ->> 'confirmacao', 'Só eu da equipe estava disponível') ->> 'confirmada', 'false',
  'G8 sem e-mail, o código vale só para o motivo da prévia');
select is(pg_temp.desfaz('nome') ->> 'confirmada' || ' ' || pg_temp.decisao('nome'), 'true manter|2027-01-11', 'G2 a decisão sobre nome também se desfaz');
select is((select count(*)::int from pg_temp.avisos('nome')), 0, 'G4 sobre nome, os e-mails vão à mão');
select pg_temp.reanalisado('m', 33, 34);
select pg_temp.marca('m', 'em_analise');
select is((privado.operacao_desfazer_reanalise(pg_temp.oc('m'), 'Depois da contestação, está dentro das regras', pg_temp.id(3))) ->> 'motivo_cita_contestacao',
  'true', 'G5 a prévia avisa quando o motivo fala em contestação');
select is(pg_temp.desfazer('m') ->> 'ordem_de_autoridade_no_registro', 'false', 'G9 sem ordem, a prévia não avisa');
select privado.operacao_marcar_ordem('conta', pg_temp.id(34), 'oficio sintetico 1057 m', null, pg_temp.id(3), array['vaga']) \g /dev/null
select is((select (r ->> 'ordem_de_autoridade_no_registro') || ' ' || (r ->> 'decisao') from (select pg_temp.desfazer('m') as r) x),
  'true manter', 'G10 com ordem no próprio registro, a prévia avisa e não recusa');
select throws_like($$ select privado.operacao_desfazer_reanalise(pg_temp.oc('m'), 'A denúncia não procede', pg_temp.id(3)) $$, '%motivo_revela%',
  'G6 e recusa o que cita a denúncia, como no comando da reanálise');

-- ── I. Quem já decidiu, por um caminho de cada vez ──────────────────────────
update public.profissional set apresentacao = 'Texto que violava sintético n' where id = pg_temp.id(119);
insert into caso values ('n', pg_temp.denuncia(34, 'profissional', 119, 'texto_perfil'));
update public.profissional set apresentacao = 'Texto trocado sintético n' where id = pg_temp.id(119);
select pg_temp.manter('n');
select pg_temp.marca('n', 'em_analise');
-- A reanálise é de outra pessoa: a 3 só encerrou, a 42 só decidiu, a 11 não fez nada.
select privado.operacao_aceitar_contestacao(pg_temp.oc('n'), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(42),
  privado.operacao_aceitar_contestacao(pg_temp.oc('n'), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(42)) ->> 'confirmacao') \g /dev/null
select pg_temp.marca('n', 'em_analise');
select is((select pg_temp.desfazer('n') ->> 'mesma_pessoa'), 'true', 'I1 quem tomou a primeira decisão é avisado');
select is((select pg_temp.desfazer('n', null, 42) ->> 'mesma_pessoa'), 'true', 'I2 quem fez a reanálise também');
select is((select pg_temp.desfazer('n', null, 11) ->> 'mesma_pessoa'), 'false', 'I3 quem não decidiu nada no caso, não');

-- ── H. Validado por outro registro da mesma foto, e quem chama ───────────────
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(76), pg_temp.id(19), 'profissional', 'foto_perfil', 'perfil/1057-val.jpg', 'image/jpeg', 1000, 'aprovada');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1057-val.jpg');
insert into caso values ('foto', pg_temp.denuncia(29, 'profissional', 119, 'foto_perfil'));
select pg_temp.como(19);
select public.remover_midia(pg_temp.id(76));
select pg_temp.como(null);
select pg_temp.manter('foto');
select pg_temp.marca('foto', 'em_analise');
select pg_temp.aceita('foto', 'conteudo_intimo');
select pg_temp.marca('foto', 'em_analise');
insert into privado.conteudo_escondido
select (jsonb_populate_record(c, jsonb_build_object('id', pg_temp.id(900)))).* from privado.conteudo_escondido c where c.id = pg_temp.esc('foto');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, resolvido_em, resultado)
values (pg_temp.id(901), 'denuncia', pg_temp.id(30), pg_temp.id(19), 'conteudo_intimo', 'Relato sintético', privado.agora(), 'Encerrada no teste');
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id) values (pg_temp.id(901), pg_temp.id(900));
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.id(901), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date, 'canal sintético', privado.agora()::date);
select is(pg_temp.recusa('foto'), 'conteudo_validado', 'H1 o que a autoridade validou não se desfaz por aqui');
select is((select count(*)::int from unnest(array['privado.operacao_desfazer_reanalise(uuid,text,uuid,text,text)', 'privado.desfazer_reanalise(uuid,text,uuid,text)',
                                                  'privado.original_apos_desfazer(uuid)', 'privado.avisar_reanalise_desfeita(uuid,boolean,timestamptz)',
                                                  'privado.exigir_quem_julga_a_reanalise(uuid,uuid,uuid)', 'privado.dados_do_aviso_desfeito(uuid)',
                                                  'privado.reservar_aviso_desfeito(uuid)', 'privado.ja_decidiu_no_caso(uuid,uuid)',
                                                  'privado.denuncias_do_mesmo_conteudo(uuid)', 'privado.denuncias_abertas_do_conteudo(uuid)',
                                                  'privado.e_de_quem_publicou(uuid,uuid)', 'privado.ordem_sobre_o_registro(uuid)',
                                                  'privado.exigir_sem_relacao_com_o_conteudo(uuid,uuid,uuid)',
                                                  'privado.recusar_pelo_mesmo_conteudo(uuid)']) f,
                                      unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')), 0,
  'H2 o app não chama nenhuma delas');
select is((select coalesce(string_agg(r, ','), '') from unnest(array['anon', 'authenticated', 'service_role']) r
            where has_table_privilege(r, 'privado.aviso_da_reanalise_desfeita', 'select, insert, update, delete')), '',
  'H3 a tabela dos e-mails não se alcança por fora');
select throws_ok($$ insert into privado.aviso_da_reanalise_desfeita (escondido_id, lado, decidido_em, outro_bloqueio)
  values (pg_temp.esc('a'), 'outro', now(), false) $$, '23514', null, 'H4 o e-mail é de um dos dois lados');
select throws_ok($$ insert into privado.aviso_da_reanalise_desfeita (escondido_id, lado, decidido_em, outro_bloqueio)
  values (pg_temp.esc('a'), 'denunciou', now(), false) $$, '23514', null, 'H5 e o de quem denunciou diz de qual denúncia');

-- ── J. Todas as denúncias do mesmo conteúdo, e quem publicou ────────────────
select pg_temp.agora('2027-01-11 12:00:00');
select pg_temp.reanalisado('r', 35, 36);
select pg_temp.marca('r', 'em_analise');
select pg_temp.outra_denuncia(811, 'r', 43, 36) \g /dev/null
select is(pg_temp.com('', 'r', 43), 'sem_permissao operador_id', 'J1 quem denunciou o mesmo conteúdo não julga pelo protocolo de outra pessoa');
select pg_temp.outra_denuncia(812, 'r', 44, 36, 'Essa pessoa escreveu no perfil uma ofensa pesada contra mim ontem') \g /dev/null
select is(pg_temp.com('', 'r', 42, 'O texto de Yolanda está dentro das regras'), 'motivo_revela nome', 'J2 o motivo não cita o nome de outra pessoa que denunciou');
select is(pg_temp.com('', 'r', 42, 'Onde se lê escreveu no perfil uma ofensa pesada contra, está certo'), 'motivo_revela relato',
  'J3 nem um trecho do relato de outra denúncia');
-- A vaga 33 foi publicada por alguém que já não é da casa e hoje é da equipe.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(33), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1057, sala 33', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Recebe Sintético 33',
       'Observação sintética 33', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(43), '2027-01-10 12:00+00';
insert into caso values ('vaga', pg_temp.denuncia(37, 'estabelecimento', 21, 'texto_vaga', 33));
select is(pg_temp.com('', 'vaga', 43), 'sem_permissao operador_id', 'J4 quem publicou não julga');

-- ── K. O outro registro do mesmo conteúdo ───────────────────────────────────
select pg_temp.outro_registro(920, 'r') \g /dev/null
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, resolvido_em, resultado)
values (pg_temp.id(821), 'denuncia', pg_temp.id(38), pg_temp.id(36), 'violencia_mulher', 'Relato sintético', privado.agora(), 'Encerrada no teste');
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id) values (pg_temp.id(821), pg_temp.id(920));
select is(pg_temp.com('', 'r'), 'aceitou', 'K1 outro registro sem nada de especial não recusa');
select is(pg_temp.com($$ update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.id(821) $$, 'r'),
  'caso_separado', 'K2 recusa com outro registro separado');
select is(pg_temp.com($$ select set_config('frila.troca_de_classificacao', 'correcao', true);
                         update privado.conteudo_escondido set classificacao = 'crianca' where id = pg_temp.id(920) $$, 'r'),
  'caso_separado', 'K3 de criança');
select is(pg_temp.com($$ insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
                         values (pg_temp.id(821), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste') $$, 'r'),
  'caso_separado', 'K4 com apuração de menor');
select is(pg_temp.com($$ insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
                         values (pg_temp.id(821), 'indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste', privado.agora()::date,
                                 'canal sintético', privado.agora()::date) $$, 'r'),
  'caso_separado', 'K5 validado pela autoridade');
select is(pg_temp.com($$ select privado.operacao_marcar_ordem('conta', pg_temp.id(36), 'oficio sintetico 1057', null, pg_temp.id(3), array['vaga']) $$, 'r'),
  'ordem_de_autoridade', 'K6 ou com ordem de autoridade');
select is(pg_temp.com($$ update public.ocorrencia set resolvido_em = null, resultado = null where id = pg_temp.id(821) $$, 'r'),
  'aceitou', 'K7 denúncia comum ainda aberta não recusa');
update public.ocorrencia set resolvido_em = null, resultado = null where id = pg_temp.id(821);
select is(pg_temp.desfazer('r', null, 42) -> 'denuncias_abertas', jsonb_build_array(pg_temp.id(821)), 'K8 e aparece na prévia');
select pg_temp.desfazer('r', pg_temp.desfazer('r', null, 42) ->> 'confirmacao', 42) \g /dev/null
select is((select bool_and(outro_bloqueio) from pg_temp.avisos('r')), true, 'K9 com outro registro ainda fora do ar, o e-mail não promete envio de novo');

-- ── L. O mesmo arquivo de foto barrado por outro caso ───────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
insert into caso values ('foto2', pg_temp.denuncia(39, 'profissional', 140, 'foto_perfil'));
select pg_temp.como(40);
select public.remover_midia(pg_temp.id(90));
select pg_temp.como(null);
select pg_temp.manter('foto2');
select pg_temp.marca('foto2', 'em_analise');
select pg_temp.aceita('foto2', 'conteudo_intimo');
select pg_temp.marca('foto2', 'em_analise');
with c as (insert into privado.codigo_de_reenvio (exato) values (repeat('b', 64)) returning id)
insert into privado.codigo_do_caso (escondido_id, codigo_id) select pg_temp.esc('foto2'), c.id from c;
-- O mesmo arquivo, guardado de um caso que já saiu.
insert into privado.codigo_de_reenvio (exato) values (repeat('b', 64));
select pg_temp.desfaz('foto2') \g /dev/null
select is((select bool_and(outro_bloqueio) from pg_temp.avisos('foto2')), true, 'L1 o mesmo arquivo barrado por outro caso: o e-mail não promete envio de novo');

-- ── M. Segundo vaivém ───────────────────────────────────────────────────────
select pg_temp.agora('2027-01-11 12:00:00');
select pg_temp.reanalisado('t', 38, 41);
select pg_temp.marca('t', 'em_analise');
select pg_temp.desfaz('t') \g /dev/null
select pg_temp.agora('2027-01-12 12:00:00');
insert into caso values ('t2', pg_temp.outra_denuncia(831, 't', 45, 41));
select pg_temp.marca('t2', 'em_analise');
select pg_temp.aceita('t2');
select pg_temp.marca('t2', 'em_analise');
create temp table antes_t as select id from pg_temp.avisos('t2');
select pg_temp.desfaz('t2') \g /dev/null
select is((select string_agg(coalesce(a.ocorrencia_id::text, 'publicou'), ',' order by a.lado) from pg_temp.avisos('t2') a
            where a.id not in (select id from antes_t)),
  pg_temp.id(831)::text || ',publicou', 'M1 só recebe quem ouviu que houve violação desta vez');

select * from finish();
rollback;
