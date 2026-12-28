-- 1037_foto_parecida_se_compara.sql
--
-- A barrada só parecida com a foto de um caso separado (20261225384500): a equipe compara, o aviso é diário, "fora" solta,
-- "do caso" sai com a validação, e o repetido que solta apagamento avisa. Ids `10370000`, só dados sintéticos.
--   Conta 3: operação da equipe. 11 a 18: fotos de casos. 30: outra conta, que envia a parecida. 31: fora da equipe.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1037';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(35);
alter table public.ocorrencia alter column criada_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10370000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-11 12:00:00');

create function pg_temp.nome(n int) returns text language sql immutable as
  $$ select (array['Alfa', 'Bravo', 'Charlie', 'Delta', 'Eco', 'Foxtrote', 'Golfe', 'Hotel', 'India', 'Julieta', 'Quilo', 'Lima', 'Mike', 'Novembro', 'Oscar', 'Papa', 'Romeu', 'Sierra', 'Tango', 'Uniforme', 'Victor', 'Whisky', 'Xingu', 'Yankee', 'Zulu', 'Amora', 'Brisa', 'Cedro', 'Duna', 'Faisca', 'Gralha', 'Hera', 'Ipe', 'Jade', 'Kiwi', 'Lirio', 'Manga', 'Nuvem', 'Orvalho', 'Pinho'])[n - 10] || ' Sintetico' $$;
create temp table aviso (k int primary key, r jsonb);
create function pg_temp.avisar(k int, alvo int, extra jsonb default '{}', ip text default '189.6.9.9') returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.notificar_conteudo(jsonb_build_object(
         'nome', 'Quiteria Avisante', 'email', 'a' || k || '@aviso.invalid', 'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo',
         'conteudo', 'foto_perfil', 'relato', 'Relato sintético do aviso ' || k, 'chave', pg_temp.id(9000 + k),
         'perfil_nome', case when alvo is null then 'Ninguém Deste Nome' else pg_temp.nome(alvo) end) || extra, ip);
  insert into aviso values (k, r);
  return r ->> 'status';
end $$;
create function pg_temp.oc(k int) returns uuid language sql stable as $$ select (r #>> '{corpo,protocolo}')::uuid from aviso where aviso.k = oc.k $$;
create function pg_temp.escondido(k int) returns uuid language sql stable as
  $$ select escondido_id from privado.denuncia_detalhe where ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r::text;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1037.invalid',
       now(), now(), false, false
  from unnest(array[3] || array(select generate_series(11, 50))) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', case when n = 3 then 'Operadora Sintética' else pg_temp.nome(n) end, 'p' || n || '@t1037.invalid',
       '1990-01-01', '2026-11-13', now()
  from unnest(array[3] || array(select generate_series(11, 50))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(1070), 'Casa Sintética 1037', '10370000001070', 'food_service', 'Rua Sintética 1037', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 50) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(500 + n), pg_temp.id(n), null, 'profissional', 'foto_perfil', 'perfil/1037-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from generate_series(11, 50) n;
update privado.denuncia_urgente_chave set ligada = true;
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 100, 100, 100, pg_temp.id(3), 'valores de teste');
-- A quem publicou: o que sairia agora, dos pedidos que estão na fila. "-" é nada.
create function pg_temp.a_quem_publicou(k int) returns text language sql as $$
  select coalesce(string_agg(distinct x.modelo, ',' order by x.modelo), '-')
    from (select privado.dados_do_email_da_decisao(m.message ->> 'tipo', pg_temp.escondido(k)) ->> 'modelo' as modelo
            from pgmq.q_email m where m.message ->> 'escondido_id' = pg_temp.escondido(k)::text) x
$$;
create function pg_temp.marcar(k int, marca text, aviso text default null) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_marcar_menor(%L, %L, %L, %L, %L)', pg_temp.oc(k), marca, 'Olhado pela equipe', pg_temp.id(3),
                                 coalesce(aviso, case when marca = 'sem_indicio' then 'foto' end))) $$;
create function pg_temp.avisado(k int, decisao text) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_decidir_aviso_menor(%L, %L, %L, %L)', pg_temp.oc(k), decisao, 'Decisão registrada pela equipe', pg_temp.id(3))) $$;
create function pg_temp.separada(k int) returns boolean language sql as $$ select privado.denuncia_separada(pg_temp.oc(k)) $$;

create function pg_temp.hoje() returns date language sql as $$ select (privado.agora() at time zone 'America/Sao_Paulo')::date $$;
create function pg_temp.comunicar(k int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_registrar_comunicacao(%L, %L, %L, %L)', pg_temp.oc(k), pg_temp.hoje(), 'Canal sintético', pg_temp.id(3))) $$;
create function pg_temp.validar(k int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_registrar_validacao(%L, %L, %L)', pg_temp.oc(k), pg_temp.hoje(), pg_temp.id(3))) $$;
create function pg_temp.com_arquivo(caminho text) returns void language sql as
  $$ insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/1037-' || caminho || '.jpg') on conflict do nothing $$;
-- A foto que outra conta enviou e foi barrada: 'a' é o arquivo idêntico ao do caso; outra letra, só parecido.
create function pg_temp.barrada(midia int, dono int, codigo int, exato text, ha interval) returns void language sql as $$
  insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, motivo_codigo)
  values (pg_temp.id(midia), pg_temp.id(dono), 'profissional', 'foto_perfil', 'perfil/1037-b' || midia || '.jpg', 'image/jpeg', 1000, 'recusada', 'conteudo_retirado');
  insert into privado.foto_conferida (midia_id, exatos, marca) values (pg_temp.id(midia), array[repeat(exato, 64)], null);
  insert into privado.foto_barrada (midia_id, codigo_id, barrada_em) values (pg_temp.id(midia), pg_temp.id(codigo), privado.agora() - ha);
$$;
create function pg_temp.lista() returns text language sql as
  $$ select coalesce(string_agg(right(s.midia_id::text, 3), ' ' order by s.midia_id), 'nenhuma') from privado.parecidas_sem_comparar() s $$;
create function pg_temp.alertas() returns int language sql as
  $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' like 'foto_parecida_sem_comparar_%' $$;
create function pg_temp.abrir(midia int, op int default 3) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_abrir_parecida(%L, %L)', pg_temp.id(midia), pg_temp.id(op))) $$;
create function pg_temp.comparar(midia int, resposta text, motivo text default 'Olhada pela equipe, caso sintético') returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_comparar_parecida(%L, %L, %L, %L)', pg_temp.id(midia), resposta, motivo, pg_temp.id(3))) $$;
-- O que a ler-midia faz com o link: resolve e, com o arquivo carregado, anota.
create temp table link (n int primary key, token text);
create function pg_temp.abre_link(midia int, op int default 3) returns text language plpgsql as $$
declare r text := pg_temp.abrir(midia, op);
begin
  insert into link values (midia, substring(r from 'token=([0-9a-f]{64})')) on conflict (n) do update set token = excluded.token;
  return r;
end $$;
create function pg_temp.carrega(midia int) returns text language plpgsql as $$
declare
  v_token text := (select l.token from link l where l.n = carrega.midia);
  v_caminho text := privado.resolver_link_leitura_midia(pg_temp.id(midia), v_token);
begin
  perform privado.anotar_leitura_da_equipe(pg_temp.id(midia), v_token);
  return v_caminho;
end $$;
create function pg_temp.presa(midia int) returns boolean language sql as $$ select privado.foto_presa_a_caso(pg_temp.id(midia)) $$;
create function pg_temp.caminho(midia int, op int default 3) returns boolean language sql as
  $$ select privado.caminho_para_a_equipe(pg_temp.id(midia), pg_temp.id(op)) is not null $$;

select pg_temp.com_arquivo('11');
select pg_temp.avisar(1, 11, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(1, 'indicio');
insert into privado.codigo_de_reenvio (id, exato) values (pg_temp.id(7001), repeat('a', 64));
insert into privado.codigo_do_caso (escondido_id, codigo_id) values (pg_temp.escondido(1), pg_temp.id(7001))
  on conflict (escondido_id) do update set codigo_id = excluded.codigo_id;
-- 560 idêntica; 561, 562 e 564 só parecidas; 563 parecida cujo arquivo já saiu.
select pg_temp.barrada(560, 30, 7001, 'a', interval '4 days');
select pg_temp.barrada(561, 30, 7001, 'b', interval '4 days');
select pg_temp.barrada(562, 30, 7001, 'c', interval '1 hour');
select pg_temp.barrada(563, 30, 7001, 'd', interval '4 days');
select pg_temp.barrada(564, 30, 7001, 'e', interval '4 days');
select pg_temp.com_arquivo(x) from unnest(array['b560', 'b561', 'b562', 'b564']) x;

-- ── A. O que espera, e o aviso de cada dia ───────────────────────────────────
select is(pg_temp.lista(), '561 562 564', 'A1: só as parecidas com arquivo: nem a idêntica, nem a que já saiu');
delete from pgmq.q_email;
select is(privado.vigiar_parecidas(), 2, 'A2: às 24 horas, um aviso por foto; a de uma hora ainda não');
select pg_temp.agora('2027-02-11 14:00:00');
select is(privado.vigiar_parecidas(), 0, 'A3: não repete no mesmo dia');
select pg_temp.agora('2027-02-12 13:00:00');
select is(privado.vigiar_parecidas(), 3, 'A4: no dia seguinte, avisa de novo, agora das três');
delete from privado.alerta_emitido where codigo like 'foto_parecida_%';
delete from pgmq.q_email;
select privado.verificar_saude();
select is(pg_temp.alertas(), 3, 'A5: a rotina de saúde chama o aviso');
select pg_temp.agora('2027-02-11 12:00:00');

-- ── B. Abrir e comparar ──────────────────────────────────────────────────────
select ok(pg_temp.presa(561), 'B1: antes de comparar, a parecida fica com o caso');
select is(pg_temp.comparar(561, 'fora'), 'falta_abrir_a_foto midia_id', 'B2: sem abrir, não se diz o que é');
select is(pg_temp.abrir(561, 31), 'sem_permissao operador_id', 'B3: só a equipe abre');
select is(pg_temp.abrir(560), 'nao_espera_comparacao midia_id', 'B4: a idêntica não se compara');
select ok(not pg_temp.caminho(561), 'B5: sem abrir, o arquivo não sai');
select ok(pg_temp.abre_link(561) like '%protocolo_do_caso%' and pg_temp.abre_link(561) like '%"url"%', 'B6: a equipe abre, com o protocolo do caso');
select is(pg_temp.comparar(561, 'fora'), 'falta_abrir_a_foto midia_id', 'B6b: gerar o link não é ter olhado');
select ok(pg_temp.caminho(561) and not pg_temp.caminho(562), 'B7: o link vale para a que foi aberta');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(29));
select ok(not pg_temp.caminho(561, 29), 'B7b: e só para quem abriu');
select is(pg_temp.carrega(561), 'equipe:perfil/1037-b561.jpg', 'B7c: o link serve o arquivo da barrada');
select is(pg_temp.tenta(format('select privado.operacao_comparar_parecida(%L, %L, %L, %L)', pg_temp.id(561), 'fora', 'Olhada por outra pessoa', pg_temp.id(29))),
  'falta_abrir_a_foto midia_id', 'B7d: a leitura de uma pessoa não vale para outra');
select pg_temp.agora('2027-02-11 12:11:00');
select ok(not pg_temp.caminho(561), 'B8: e por 10 minutos');
select is((select count(*)::int from privado.comparacao_de_parecida where midia_id = pg_temp.id(561) and acao = 'abriu' and operador_id = pg_temp.id(3)),
  2, 'B9: cada abertura fica anotada');
select is(pg_temp.comparar(561, 'talvez'), 'campo_invalido resposta', 'B10: só do caso ou fora');
select is(pg_temp.comparar(561, 'fora', 'curto'), 'justificativa_insuficiente -', 'B11: com o que a pessoa viu');

-- ── C. Fora do caso, e do caso ───────────────────────────────────────────────
select ok(pg_temp.comparar(561, 'fora') like '%sai na próxima limpeza%', 'C1: fora, passadas 72 horas, sai na limpeza');
select ok(not pg_temp.presa(561) and not privado.foto_de_acesso_restrito(pg_temp.id(561)), 'C2: e deixa de seguir o caso');
select ok(pg_temp.comparar(561, 'do_caso') like '%"ja_estava_comparada": true%', 'C3: a resposta não se troca');
select pg_temp.abre_link(562);
select pg_temp.carrega(562);
select ok(pg_temp.comparar(562, 'do_caso') like '%"outra_conta": true%', 'C4: do caso e de outra conta: a equipe fica sabendo');
select ok(pg_temp.presa(562), 'C5: segue o prazo do caso');
select is(pg_temp.lista(), '564', 'C6: a comparada sai da lista');

-- ── D. A validação apaga a que é do caso, e só ela ───────────────────────────
select pg_temp.comunicar(1);
select pg_temp.agora('2027-02-16 12:00:00');
delete from pgmq.q_expurgo_midia;
select ok(pg_temp.validar(1) like '%"apaga": true%', 'D1: validado, apaga');
select is((select string_agg(right(c.midia_id::text, 3), ' ' order by c.midia_id) from privado.copias_identicas(pg_temp.escondido(1)) c), '560 562',
  'D2: a marcada como do caso sai como a idêntica');
select ok(privado.copia_sai_na_validacao(pg_temp.id(562), pg_temp.escondido(1))
          and not privado.copia_sai_na_validacao(pg_temp.id(564), pg_temp.escondido(1)) and pg_temp.presa(564),
  'D3: a que ninguém comparou não sai');

-- ── E. "Não é menor" solta a parecida ────────────────────────────────────────
select pg_temp.avisar(2, 12, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
insert into privado.codigo_de_reenvio (id, exato) values (pg_temp.id(7002), repeat('f', 64));
insert into privado.codigo_do_caso (escondido_id, codigo_id) values (pg_temp.escondido(2), pg_temp.id(7002))
  on conflict (escondido_id) do update set codigo_id = excluded.codigo_id;
select pg_temp.barrada(570, 30, 7002, 'b', interval '1 hour');
select pg_temp.com_arquivo('b570');
select ok(pg_temp.presa(570), 'E1: partida: a parecida segue o caso');
select pg_temp.marcar(2, 'nao_menor');
select ok(not pg_temp.presa(570), 'E2: o caso que termina como "não é menor" a solta');

-- ── F. O repetido que solta o apagamento avisa ───────────────────────────────
select pg_temp.com_arquivo('13');
select pg_temp.avisar(3, 13, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select pg_temp.marcar(3, 'indicio');
select pg_temp.comunicar(3);
select pg_temp.validar(3);
-- O repetido chega com o original ainda no armazenamento: aberto, ele segura o apagamento.
select pg_temp.avisar(4, 13, '{"motivo":"violencia_mulher","parece_menor":"sim"}');
select ok(pg_temp.tenta(format('select privado.operacao_encerrar_repetido(%L, %L, %L, %L)', pg_temp.oc(4), pg_temp.oc(3), 'Mesmo conteúdo, caso sintético', pg_temp.id(3)))
          like '%"apaga_depois": true%', 'F1: quem encerra o último repetido fica sabendo');

select ok(not exists (select 1 from unnest(array['anon', 'authenticated']) r,
    unnest(array['privado.parecidas_sem_comparar()', 'privado.operacao_abrir_parecida(uuid,uuid)', 'privado.operacao_comparar_parecida(uuid,text,text,uuid)',
                 'privado.vigiar_parecidas()', 'privado.aviso_de_apagamento(uuid)', 'privado.anotar_leitura_da_equipe(uuid,text)']) f
    where has_function_privilege(r, f, 'execute')), 'G1: as funções novas não se chamam de fora');

-- As duas colunas só aceitam os valores conhecidos (a mutação tira cada restrição e roda este arquivo).
select throws_ok($$ insert into privado.comparacao_de_parecida (midia_id, acao) values (pg_temp.id(511), 'talvez') $$, '23514',
  'new row for relation "comparacao_de_parecida" violates check constraint "comparacao_de_parecida_acao"', 'R1: a comparação só anota as ações conhecidas');
select throws_ok($$ update privado.foto_barrada set comparada = 'talvez' $$, '23514',
  'new row for relation "foto_barrada" violates check constraint "foto_barrada_comparada"', 'R2: a resposta da comparação é do caso ou fora');

select * from finish();
rollback;
