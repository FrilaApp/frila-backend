-- 1002_reenvio_de_texto_alcance.sql
--
-- A regra do alcance (20261225200000): o código barra todos só se nenhuma outra conta ou casa usa o texto, no ar ou escondido, ou
-- quando duas retiradas confirmadas e marcadas, de autores diferentes, o têm. A tabela: o outro uso (no ar, escondido em análise,
-- devolvido, retirado sem marca, retirado e marcado) × quem (profissional, casa) × a ordem das decisões × um terceiro. Só dados
-- sintéticos. As disputas estão em scripts/corrida-texto-retirado.sh.
begin;
-- A resposta sobre o endereço, que a retirada de texto de vaga exige (20261225376000).
set local frila.problema_no_endereco = 'nao';
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1002';
select plan(53);
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return r;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;

-- A equipe (8) e quem denuncia (16).
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select ('10020000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'profissional', 'Conta sintética zq', 'c1002-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[8, 16]) n;
insert into privado.conta_equipe (usuario_id) values ('10020000-0000-4000-8000-000000000008');

-- Um autor é uma conta de profissional, com o perfil, ou uma casa, com quem a administra e uma vaga.
create temp table autor (k text primary key, tipo text, usuario uuid, casa uuid, ref uuid);
create function pg_temp.novo(k text, tipo text) returns void language plpgsql as $$
#variable_conflict use_column
declare
  v_u uuid := gen_random_uuid();
  v_casa uuid := case when tipo = 'casa' then gen_random_uuid() end;
  v_ref uuid := gen_random_uuid();
begin
  insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
  values (v_u, (case when tipo = 'casa' then 'contratante' else 'profissional' end)::public.perfil_conta, 'Conta sintética zq', 'c1002-' || v_u || '@frila.test',
          '1990-01-01', '2026-11-13', now());
  if tipo = 'casa' then
    insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
    values (v_casa, 'Casa Sintética', '1002' || lpad((select (count(*) + 1)::text from public.estabelecimento), 10, '0'), 'food_service', 'Rua Sintética 1002',
            'POINT(-47.8822 -15.7942)', 'Plano Piloto');
    insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (v_u, v_casa, 'administrador');
    insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                             inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
    select v_ref, v_casa, f.id, '2027-01-20 21:00+00', '2027-01-21 02:00+00', 'Rua Sintética 1002', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false,
           false, 'Recebe Sintético', 'urgencia', gen_random_uuid(), v_u, '2027-01-10 12:00+00', 'publicada' from public.funcao f where f.nome = 'garçom';
  else
    insert into public.profissional (id, usuario_id, ponto_base) values (v_ref, v_u, 'POINT(-47.8822 -15.7852)');
  end if;
  insert into autor values (novo.k, novo.tipo, v_u, v_casa, v_ref) on conflict (k) do update set tipo = excluded.tipo, usuario = excluded.usuario, casa = excluded.casa, ref = excluded.ref;
end $$;
create function pg_temp.usa(k text, t text) returns void language sql as $$
  update public.profissional p set apresentacao = t from autor a where a.k = usa.k and a.tipo = 'prof' and p.id = a.ref;
  update public.vaga v set observacoes = t from autor a where a.k = usa.k and a.tipo = 'casa' and v.id = a.ref;
$$;
create temp table caso (k text primary key, oc uuid, registro uuid);
create function pg_temp.esconde(k text) returns void language plpgsql as $$
#variable_conflict use_column
declare a autor; v_o uuid; v_e uuid;
begin
  select * into a from autor x where x.k = esconde.k;
  insert into public.ocorrencia (tipo, autor_id, usuario_id, estabelecimento_id, motivo)
  values ('denuncia', '10020000-0000-4000-8000-000000000016', case when a.tipo = 'prof' then a.usuario end, a.casa, 'violencia_mulher') returning id into v_o;
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id)
  values (v_o, case when a.tipo = 'prof' then 'texto_perfil' else 'texto_vaga' end, case when a.tipo = 'casa' then a.ref end);
  v_e := privado.esconder_conteudo(v_o);
  update privado.denuncia_detalhe set escondido_id = v_e where ocorrencia_id = v_o;
  insert into caso values (esconde.k, v_o, v_e) on conflict (k) do update set oc = excluded.oc, registro = excluded.registro;
end $$;
create function pg_temp.pedir(k text, decisao text, campos text[], codigo text) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, %L, %L, false, %L, %L)::text', (select oc from caso c where c.k = pedir.k), decisao,
    'O texto foi lido pela equipe', '10020000-0000-4000-8000-000000000008', '{}'::uuid[], codigo, case when decisao = 'retirar' then 'ofensa' end, campos))
$$;
create function pg_temp.decide(k text, decisao text, marcar boolean default false) returns jsonb language plpgsql as $$
declare
  v_campos text[] := case when marcar then array[case (select tipo from autor a where a.k = decide.k) when 'prof' then 'apresentacao' else 'observacoes' end] end;
  v jsonb := pg_temp.pedir(k, decisao, v_campos, null)::jsonb;
begin
  return pg_temp.pedir(k, decisao, v_campos, v ->> 'confirmacao')::jsonb;
end $$;
-- Se quem escreve agora, em nome próprio ou da casa, seria recusado.
create function pg_temp.barrado(k text, t text) returns text language plpgsql as $$
declare a autor; r boolean;
begin
  select * into a from autor x where x.k = barrado.k;
  perform set_config('request.jwt.claims', json_build_object('sub', a.usuario, 'role', 'authenticated')::text, true);
  r := privado.texto_retirado(t, a.casa);
  perform set_config('request.jwt.claims', '{}', true);
  return case when r then 'não' else 'sim' end;
end $$;
create function pg_temp.alcance(t text) returns text language sql as $$
  select case when count(*) = 0 then 'nenhum' when bool_and(so_do_autor) then 'autor' when bool_or(so_do_autor) then 'misto' else 'geral' end
    from privado.codigo_de_texto k where k.codigo = privado.codigo_do_texto(t)
$$;
create function pg_temp.ligar() returns void language sql as
  $$ select privado.chave_do_reenvio(); select privado.mudar_denuncia_urgente(true, 'teste sintetico'); $$;
create function pg_temp.desligar() returns void language sql as $$ select privado.mudar_denuncia_urgente(false, 'teste sintetico'); select privado.limpar_depois_de_desligar(); $$;

-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select privado.chave_do_reenvio() \g /dev/null
-- Valores de teste, que não são os do servidor.
insert into privado.reenvio_limite (distancia, texto_minimo) values (11, 20);
select pg_temp.ligar();

-- ── A tabela ─────────────────────────────────────────────────────────────────
-- A primeira retirada marcada é de `a`. `b` usa o mesmo texto, e a decisão sobre ele vem antes ou depois. `c` nunca usou.
create function pg_temp.cenario(tipo_a text, tipo_b text, estado text, ordem text) returns text language plpgsql as $$
declare
  t text := format('Frase sintética repetida %s %s %s %s', tipo_a, tipo_b, estado, ordem);
begin
  perform pg_temp.novo('a', tipo_a); perform pg_temp.novo('b', tipo_b); perform pg_temp.novo('c', 'prof');
  perform pg_temp.usa('a', t); perform pg_temp.usa('b', t);
  if ordem = 'depois' then
    perform pg_temp.esconde('a'); perform pg_temp.decide('a', 'retirar', true);
  end if;
  if estado = 'escondido' then perform pg_temp.esconde('b');
  elsif estado = 'devolvido' then perform pg_temp.esconde('b'); perform pg_temp.decide('b', 'manter');
  elsif estado = 'sem marca' then perform pg_temp.esconde('b'); perform pg_temp.decide('b', 'retirar');
  elsif estado = 'marcado' then perform pg_temp.esconde('b'); perform pg_temp.decide('b', 'retirar', true);
  end if;
  if ordem = 'antes' then
    perform pg_temp.esconde('a'); perform pg_temp.decide('a', 'retirar', true);
  end if;
  return format('%s a:%s b:%s c:%s', pg_temp.alcance(t), pg_temp.barrado('a', t), pg_temp.barrado('b', t), pg_temp.barrado('c', t));
end $$;
-- `sim`: pode escrever. `não`: seria recusado.
select is(pg_temp.cenario(x.a, x.b, e.estado, o.ordem),
          case when e.estado = 'marcado' then 'geral a:não b:não c:não' else 'autor a:não b:sim c:sim' end,
          format('%s × %s · o outro %s, decidido %s', x.a, x.b, e.estado, o.ordem))
  from (values ('prof', 'prof'), ('casa', 'casa'), ('prof', 'casa'), ('casa', 'prof')) x (a, b),
       unnest(array['no ar', 'escondido', 'devolvido', 'sem marca', 'marcado']) e (estado),
       unnest(array['antes', 'depois']) o (ordem);

-- ── O terceiro ───────────────────────────────────────────────────────────────
create function pg_temp.tres(t text) returns void language sql as $$
  select pg_temp.novo('a', 'prof'); select pg_temp.novo('b', 'casa'); select pg_temp.novo('c', 'prof');
  select pg_temp.usa('a', t); select pg_temp.usa('b', t); select pg_temp.usa('c', t);
  select pg_temp.esconde('a'); select pg_temp.decide('a', 'retirar', true);
$$;
select pg_temp.tres('Terceiro uso no ar quando a segunda confirma');
select is(pg_temp.alcance('Terceiro uso no ar quando a segunda confirma'), 'autor', 'T1 com outros no ar, só quem publicou');
select pg_temp.esconde('b');
create temp table segunda as select pg_temp.decide('b', 'retirar', true) as r;
select is(pg_temp.alcance('Terceiro uso no ar quando a segunda confirma'), 'geral', 'T2 a segunda confirmada e marcada torna geral, com o terceiro ainda no ar');
select is((select r -> 'codigo_de_texto' -> 'outros_usos' from segunda), (select jsonb_build_array(jsonb_build_object('conteudo', 'texto_perfil', 'referencia', ref)) from autor where k = 'c'),
  'T3 e a equipe lê o terceiro uso');
select pg_temp.esconde('c'); select pg_temp.decide('c', 'manter');
select is(pg_temp.alcance('Terceiro uso no ar quando a segunda confirma'), 'geral', 'T4 devolvido o terceiro, duas confirmadas seguem gerais');
select pg_temp.tres('Terceiro escondido e o segundo devolvido');
select pg_temp.esconde('b'); select pg_temp.esconde('c');
select pg_temp.decide('b', 'manter');
select is(pg_temp.alcance('Terceiro escondido e o segundo devolvido'), 'autor', 'T5 devolvido o segundo, com o terceiro em análise');
select pg_temp.decide('c', 'retirar', true);
select is(pg_temp.alcance('Terceiro escondido e o segundo devolvido'), 'geral', 'T6 o terceiro confirma e marca: geral');
select pg_temp.tres('Três retiradas confirmadas em sequência');
select pg_temp.esconde('c'); select pg_temp.decide('c', 'retirar', true);
select pg_temp.esconde('b'); select pg_temp.decide('b', 'retirar', true);
select is(pg_temp.alcance('Três retiradas confirmadas em sequência'), 'geral', 'T7 três confirmadas');
-- Quem marca depois, e não na decisão, segue a mesma regra.
select pg_temp.tres('Marcação feita depois da decisão');
select pg_temp.esconde('b'); select pg_temp.decide('b', 'retirar');
select is(pg_temp.alcance('Marcação feita depois da decisão'), 'autor', 'T8 retirada sem marca não muda o alcance');
select privado.operacao_marcar_texto((select registro from caso where k = 'b'), array['observacoes'], '10020000-0000-4000-8000-000000000008') \g /dev/null
select is(pg_temp.alcance('Marcação feita depois da decisão'), 'geral', 'T9 marcada depois, vira geral');

-- ── O que é devolvido não fica impedido ──────────────────────────────────────
-- `b` é retirado quando ninguém mais usa o texto: geral. `a` o escreve com a chave desligada, é escondido e devolvido.
create function pg_temp.devolvido_depois(t text, apagar_caso boolean) returns text language plpgsql as $$
begin
  perform pg_temp.novo('a', 'prof'); perform pg_temp.novo('b', 'casa');
  perform pg_temp.usa('b', t); perform pg_temp.esconde('b'); perform pg_temp.decide('b', 'retirar', true);
  if apagar_caso then
    delete from privado.conteudo_escondido where id = (select registro from caso where k = 'b');
  end if;
  perform pg_temp.desligar(); perform pg_temp.usa('a', t); perform pg_temp.ligar();
  perform pg_temp.esconde('a'); perform pg_temp.decide('a', 'manter');
  return format('%s a:%s b:%s', pg_temp.alcance(t), pg_temp.barrado('a', t), pg_temp.barrado('b', t));
end $$;
select is(pg_temp.devolvido_depois('Frase devolvida depois da retirada de outro', false), 'autor a:sim b:não', 'D1 devolvido, escreve; quem teve retirado, não');
select is(pg_temp.devolvido_depois('Frase devolvida depois de o caso sair', true), 'nenhum a:sim b:sim', 'D2 sem o caso, o código que impediria o devolvido sai');

-- ── O motivo é de quem escreveu ──────────────────────────────────────────────
create function pg_temp.motivo_no_turno(p_casa text, p_quem text, t text) returns void language plpgsql as $$
declare v_p uuid := gen_random_uuid(); v_t uuid := gen_random_uuid(); a autor; c autor;
begin
  select * into a from autor x where x.k = p_quem;
  select * into c from autor x where x.k = p_casa;
  insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
  select v_p, c.ref, '2027-01-20 21:00+00', '2027-01-21 02:00+00', 'confirmada', coalesce((select ref from autor where k = p_quem and tipo = 'prof'),
         (select p.id from public.profissional p limit 1)), '2027-01-10 13:00+00';
  insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (v_t, v_p, 15000, 'pendente');
  insert into public.ocorrencia (tipo, autor_id, posicao_id, turno_id, motivo) values ('cancelamento', a.usuario, v_p, v_t, t);
end $$;
select pg_temp.novo('a', 'casa'); select pg_temp.novo('p', 'prof');
select pg_temp.usa('a', 'Motivo do profissional no turno da casa');
select pg_temp.motivo_no_turno('a', 'p', 'Motivo do profissional no turno da casa');
select pg_temp.esconde('a'); select pg_temp.decide('a', 'retirar', true);
select is(format('%s a:%s p:%s', pg_temp.alcance('Motivo do profissional no turno da casa'), pg_temp.barrado('a', 'Motivo do profissional no turno da casa'),
                 pg_temp.barrado('p', 'Motivo do profissional no turno da casa')), 'autor a:não p:sim', 'M1 o motivo do profissional não é uso da casa');
select pg_temp.novo('a', 'casa');
select pg_temp.usa('a', 'Motivo escrito por quem é da casa');
select pg_temp.motivo_no_turno('a', 'a', 'Motivo escrito por quem é da casa');
select pg_temp.esconde('a'); select pg_temp.decide('a', 'retirar', true);
select is(pg_temp.alcance('Motivo escrito por quem é da casa'), 'geral', 'M2 o motivo escrito por quem é da casa é da casa: não é outro uso');

select * from finish();
rollback;
