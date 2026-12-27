-- 1020_manter_confere_todo_conteudo.sql
--
-- `manter` confere os casos separados sobre o mesmo conteúdo ou a mesma peça do perfil, em qualquer tipo, e o nome do evento
-- confere todas as vagas dele (20261225373000 e 20261225374000). Ids próprios (`e1020000`). Só dados sintéticos.
begin;
-- A resposta sobre o endereço, que a retirada de texto de vaga exige (20261225376000).
set local frila.problema_no_endereco = 'nao';
set local frila.agendador_secret = 'segredo-de-teste-1020';
select plan(9);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('e1020000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r ->> 'decisao';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code');
end $$;

-- 1 é da casa, 3 é da equipe, 11 denuncia, 12 e 13 foram denunciados.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'c1020-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 3, 11, 12, 13]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', case when n > 11 then 'Apresentação sintética que expõe' end
  from unnest(array[11, 12, 13]) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(51), pg_temp.id(12), null, 'profissional', 'foto_perfil', 'perfil/1020-51.jpg', 'image/jpeg', 1000, 'aprovada');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1020', '99999999999900', 'food_service', 'Rua Sintética 1020', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
-- 31 e 32 são do mesmo evento, com textos diferentes. 33 e 34 têm as chamadas com recado.
insert into public.evento (id, estabelecimento_id, nome, data, local, chave, vagas)
values (pg_temp.id(90), pg_temp.id(21), 'Evento Sintético', (now() + interval '3 days')::date, 'Rua Sintética 1020', gen_random_uuid(),
        array[pg_temp.id(31), pg_temp.id(32)]);
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
  posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente,
  publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), pg_temp.id(e), (select id from public.funcao where nome = 'garçom'), now() + interval '3 days',
       now() + interval '3 days 5 hours', 'Rua Sintética 1020', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       'Recebe Sintético', 'Observação sintética ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), now()
  from (values (31, 90), (32, 90), (33, null), (34, null)) x (v, e);
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, recado, expira_em, chave)
select pg_temp.id(n + 40), pg_temp.id(n), pg_temp.id(n + 79), pg_temp.id(21), pg_temp.id(1), 'Recado sintético que expõe', now() + interval '1 day', gen_random_uuid()
  from unnest(array[33, 34]) n;

-- Uma denúncia: `quem` é a conta denunciada (nulo: a casa). `fora` esconde o conteúdo; senão o caso entra separado.
create function pg_temp.denuncia(n int, conteudo text, quem int default null, vaga int default null, chamada int default null,
  fora boolean default true) returns void language plpgsql as $$
begin
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, estabelecimento_id, chamada_id, motivo, relato)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(11), pg_temp.id(quem), case when quem is null then pg_temp.id(21) end, pg_temp.id(chamada),
          'violencia_mulher', 'relato sintético');
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, separada_em)
  values (pg_temp.id(n), conteudo, pg_temp.id(vaga), case when not fora then now() end);
  if fora then
    update privado.denuncia_detalhe set escondido_id = privado.esconder_conteudo(pg_temp.id(n)) where ocorrencia_id = pg_temp.id(n);
  end if;
end $$;
create function pg_temp.manter(n int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.aplicar_decisao(%L, %L, %L, %L, %L, false, null)', pg_temp.id(n), 'manter',
    'O conteúdo está dentro das regras', pg_temp.id(3), '{}'))
$$;

select pg_temp.denuncia(101, 'recado_chamada', chamada => 73), pg_temp.denuncia(102, 'recado_chamada', chamada => 74),
       pg_temp.denuncia(103, 'texto_perfil', quem => 12), pg_temp.denuncia(104, 'foto_perfil', quem => 12),
       pg_temp.denuncia(105, 'texto_vaga', vaga => 31);

-- ── Recado ───────────────────────────────────────────────────────────────────
select pg_temp.denuncia(201, 'recado_chamada', chamada => 73, fora => false);
select is(pg_temp.manter(101), 'conteudo_em_denuncia', 'recado: outro caso separado sobre o mesmo recado segura');
-- Sobre a foto de outra peça, o recado da outra chamada não é segurado.
select pg_temp.denuncia(202, 'foto_perfil', quem => 12, fora => false);
select is(pg_temp.manter(102), 'manter', 'recado sem relação com o caso separado volta');

-- ── Foto ─────────────────────────────────────────────────────────────────────
select is(pg_temp.manter(104), 'conteudo_em_denuncia', 'foto: outro caso separado sobre a foto da mesma conta segura');
select is((select estado::text from privado.midia where id = pg_temp.id(51)), 'ocultada', 'e a foto segue fora do ar');

-- ── Texto do perfil ──────────────────────────────────────────────────────────
select pg_temp.denuncia(203, 'texto_perfil', quem => 12, fora => false);
select is(pg_temp.manter(103), 'conteudo_em_denuncia', 'texto do perfil: outro caso separado sobre a mesma peça segura');
select is((select apresentacao from public.profissional where id = pg_temp.id(112)), null, 'e o texto segue fora do ar');

-- ── Caso separado sem conteúdo dito ──────────────────────────────────────────
-- Decisão: não segura texto de perfil nem foto. Segurar a pessoa inteira deixaria outra denúncia sem decisão.
select pg_temp.denuncia(106, 'texto_perfil', quem => 13), pg_temp.denuncia(205, null, quem => 13, fora => false);
select is(pg_temp.manter(106), 'manter', 'caso separado que não diz o conteúdo não segura o texto do perfil');

-- ── Nome do evento ───────────────────────────────────────────────────────────
select pg_temp.denuncia(204, 'texto_vaga', vaga => 32, fora => false);
select is(pg_temp.manter(105), 'manter', 'vaga 31: o texto dela volta, o caso separado é de outra vaga do evento');
select is((select v.observacoes || ' / ' || e.nome from public.vaga v join public.evento e on e.id = v.evento_id where v.id = pg_temp.id(31)),
  'Observação sintética 31 / Nome do evento não disponível', 'e o nome do evento não volta');

select * from finish();
rollback;
