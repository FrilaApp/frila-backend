-- A leitura da vaga guardada (20261225429000). A regra está no roteiro interno da equipe.
-- Ids `1078nnnn`, só dados sintéticos; os documentos são os que a suíte já usa.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1078';
select plan(106);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('1078' || lpad(n::text, 4, '0') || '-0000-4000-8000-000000000000')::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare v_msg text;
begin
  execute sql;
  return 'ok';
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_msg = message_text;
  return concat_ws(' ', v_msg::json ->> 'code', v_msg::json ->> 'details');
end $$;
select pg_temp.agora('2027-01-11 12:00:00');

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1078.invalid', now(), now(), false, false
  from unnest(array[3, 6, 21, 22, 23, 24, 31, 32, 33, 34, 35, 36, 37, 38, 39]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 30 then 'profissional' else 'contratante' end::perfil_conta, 'Conta Sintética', 'p' || n || '@t1078.invalid',
       '+5561999078' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 6, 21, 22, 23, 24, 31, 32, 33, 34, 35, 36, 37, 38, 39]) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[6, 21, 22, 23, 24]) n;
insert into privado.conta_equipe (usuario_id) select pg_temp.id(n) from unnest(array[3, 6]) n;
-- A base é a do teste, dentro desta transação.
update privado.ordem_de_autoridade set encerrada_em = privado.agora(), encerrada_por = pg_temp.id(3) where encerrada_em is null;

create function pg_temp.casa(n int, dono int, documento text, vagas int[]) returns void language sql as $$
  insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
  values (pg_temp.id(n), 'Casa Sintética', documento, 'food_service', 'Rua Sintética 1078', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
  insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(dono), pg_temp.id(n), 'administrador');
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
    inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
  select pg_temp.id(v), pg_temp.id(n), (select id from public.funcao where nome = 'garçom'), privado.agora() + interval '2 days',
         privado.agora() + interval '2 days 4 hours', 'Rua Sintética 1078, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1,
         true, false, false, 'Recebe ' || v, 'Traje ' || v, 'Observação ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(dono), privado.agora()
    from unnest(vagas) v $$;
create function pg_temp.linha(n int) returns text language sql as
  $$ select concat_ws('|', responsavel_local, coalesce(traje, '-'), coalesce(observacoes, '-'), local) from public.vaga where id = pg_temp.id(n) $$;
create function pg_temp.inteira(n int) returns text language sql immutable as
  $$ select 'Recebe ' || n || '|Traje ' || n || '|Observação ' || n || '|Rua Sintética 1078, sala ' || n $$;
create function pg_temp.no_ponto(n int) returns boolean language sql as
  $$ select extensions.st_equals(ponto::extensions.geometry, 'SRID=4326;POINT(-47.8822 -15.7942)'::extensions.geometry) from public.vaga where id = pg_temp.id(n) $$;
create function pg_temp.guardado(n int) returns text language sql as
  $$ select coalesce((select concat_ws('|', responsavel_local, coalesce(traje, '-'), coalesce(observacoes, '-'))
                        from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(n)), 'sem cópia') $$;
create function pg_temp.esconde(funcao text, n int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.%I(%L, %L, %L, %L)', funcao, pg_temp.id(n), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3))) $$;
create function pg_temp.classifica(n int) returns void language sql as $$
  update privado.regra_da_decisao set regra = 'crianca'
   where ocorrencia_id in (select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(n)
                           union all select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(n)) $$;
-- A correção, com a segunda pessoa, o aviso confirmado e a rotina depois dos prazos.
create function pg_temp.solta_e_roda() returns void language plpgsql as $$
declare r record;
begin
  for r in select o.ocorrencia_id from privado.regra_da_decisao o where o.regra = 'crianca'
              and privado.vaga_da_retirada(o.ocorrencia_id) in (select id from public.vaga where id::text like '1078%') loop
    perform privado.operacao_corrigir_classificacao(r.ocorrencia_id, 'contato', 'Correção sintética do teste', pg_temp.id(6));
    perform privado.operacao_corrigir_classificacao(r.ocorrencia_id, 'contato', 'Correção sintética do teste', pg_temp.id(3));
  end loop;
  perform privado.vigiar_guarda_do_classificado();
  for r in select msg_id, message ->> 'codigo' as codigo from pgmq.q_email where message ->> 'codigo' like 'apagamento_em_7_dias_guarda_%' loop
    perform privado.confirmar_aviso_de_apagamento(r.codigo);
    perform pgmq.delete('email', r.msg_id);
  end loop;
  perform pg_temp.agora('2029-01-10 12:00:00');
  update privado.vaga_ocultada set aviso_de_apagamento_em = privado.agora() - interval '8 days' where vaga_id::text like '1078%';
  update privado.texto_da_vaga_ocultado set aviso_de_apagamento_em = privado.agora() - interval '8 days' where vaga_id::text like '1078%';
  perform privado.executar_retencao_diaria();
end $$;

-- ── R. Cada leitura, por pessoa ──────────────────────────────────────────────
create function pg_temp.aparece(j text, n int) returns text language sql immutable as $$
  select concat(case when j like '%Rua Sintética 1078, sala ' || n || '%' then 'L' end,
                case when j like '%Recebe ' || n || '%' then 'R' end,
                case when j like '%Traje ' || n || '%' then 'T' end,
                case when j like '%Observação ' || n || '%' then 'O' end) $$;
create function pg_temp.le(quem int, comando text) returns text language plpgsql as $$
declare j text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(quem), 'role', 'authenticated')::text, true);
  execute comando into j;
  perform set_config('request.jwt.claims', '', true);
  return pg_temp.aparece(coalesce(j, ''), 511);
end $$;
create function pg_temp.detalhe(quem int) returns text language sql as
  $$ select pg_temp.le(quem, format('select public.detalhe_vaga(%L)::text', pg_temp.id(511))) $$;
create function pg_temp.turnos(quem int) returns text language sql as
  $$ select pg_temp.le(quem, 'select public.meus_turnos()::text') $$;
create function pg_temp.painel(quem int) returns text language sql as
  $$ select pg_temp.le(quem, format('select public.painel_estabelecimento(%L, %L, %L)::text', pg_temp.id(44),
                                    privado.agora() - interval '10 days', privado.agora() + interval '10 days')) $$;
create function pg_temp.arquivo(quem int) returns text language sql as
  $$ select pg_temp.aparece(privado.meus_dados_sem_documento(pg_temp.id(quem))::text, 511) $$;

select pg_temp.casa(44, 34, '99999999999943', array[511]);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(35), pg_temp.id(44), 'administrador');
update public.vaga set posicoes = 3 where id = pg_temp.id(511);
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(600 + n), pg_temp.id(511), case n when 21 then 'cumprida' when 22 then 'confirmada' else 'aberta' end::public.estado_posicao,
       case when n <> 23 then pg_temp.id(100 + n) end, case when n <> 23 then privado.agora() end,
       privado.agora() + interval '2 days', privado.agora() + interval '2 days 4 hours'
  from unnest(array[21, 22, 23]) n;
insert into public.turno (posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, verificacao, valor_acordado_centavos)
values (pg_temp.id(621), privado.agora(), 'geolocalizado', 50, 'verificado', 15000);
insert into public.turno (posicao_id, verificacao, valor_acordado_centavos) values (pg_temp.id(622), 'pendente', 15000);
insert into public.candidatura (posicao_id, profissional_id, estado) values (pg_temp.id(623), pg_temp.id(123), 'pendente');
select pg_temp.esconde('operacao_moderar_conteudo', 511) \g /dev/null
select pg_temp.classifica(511) \g /dev/null
-- Controle: estas leituras enxergam o dado.
select is(pg_temp.detalhe(21), 'LRTO', 'R1');
select is(pg_temp.painel(35), 'L', 'R2');

select privado.excluir_conta(pg_temp.id(34)) \g /dev/null
select pg_temp.agora('2027-01-12 12:00:00');
select is(pg_temp.detalhe(21) || '|' || pg_temp.detalhe(22) || '|' || pg_temp.detalhe(23), '||', 'R3');
select is(privado.vigiar_turno_a_resolver(), 1, 'R4');
select is(pg_temp.tenta(format('select privado.operacao_responder_sobre_a_vaga(%L, %L, %L, %L)', pg_temp.id(511), 'nao', 'nao', pg_temp.id(3))), 'ok', 'R5');
select is(pg_temp.detalhe(21), 'L', 'R6');
select is(pg_temp.detalhe(22), 'LR', 'R7');
select is(pg_temp.detalhe(23), '', 'R8');
select is(pg_temp.turnos(21) || '|' || pg_temp.turnos(22), 'L|L', 'R9');
select is(pg_temp.painel(35), '', 'R10');
select is(pg_temp.arquivo(21) || '|' || pg_temp.arquivo(23), 'L|', 'R11');
select pg_temp.agora('2027-01-12 14:00:00');
select is(privado.vigiar_turno_a_resolver(), 0, 'R12');
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(21), 'role', 'authenticated')::text, true) \g /dev/null
select pg_temp.id(511) as guardada \gset
set local role authenticated;
select count(*)::int as linhas from public.vaga where id = :'guardada' \gset
reset role;
select set_config('request.jwt.claims', '', true) \g /dev/null
select is(:linhas, 0, 'R13');
select is(pg_temp.tenta(format('select privado.operacao_responder_sobre_a_vaga(%L, %L, %L, %L)', pg_temp.id(511), 'sim', 'nao', pg_temp.id(3))), 'ok', 'R14');
select is(pg_temp.detalhe(21) || '|' || pg_temp.detalhe(22), '|R', 'R15');
-- Acabado o turno, quem não teve presença verificada deixa de ver.
select pg_temp.agora('2027-01-16 12:00:00');
select is(pg_temp.detalhe(22), '', 'R16');
-- Na lista de vagas o endereço também some, na casa que segue com gente.
select pg_temp.casa(45, 36, '99999999999962', array[451]);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(37), pg_temp.id(45), 'administrador');
update public.vaga set mostra_endereco = true where id = pg_temp.id(451);
select pg_temp.esconde('operacao_moderar_texto', 451) \g /dev/null
select pg_temp.classifica(451) \g /dev/null
create function pg_temp.na_lista(quem int) returns text language plpgsql as $$
declare j text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(quem), 'role', 'authenticated')::text, true);
  j := public.vagas_abertas()::text;
  perform set_config('request.jwt.claims', '', true);
  return concat(case when j like '%' || pg_temp.id(451) || '%' then 'vaga ' end,
                case when j like '%Rua Sintética 1078, sala 451%' then 'endereço' end);
end $$;
select is(pg_temp.na_lista(23), 'vaga endereço', 'R17');
select privado.excluir_conta(pg_temp.id(36)) \g /dev/null
-- Onde o endereço não aparece, nada que venha do ponto aparece: a vaga sai da lista, de onde quer que se consulte.
select is(pg_temp.na_lista(23), '', 'R18');
create function pg_temp.na_lista_de(quem int, lat numeric, lng numeric) returns boolean language plpgsql as $$
declare j text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(quem), 'role', 'authenticated')::text, true);
  j := public.vagas_abertas(latitude => lat, longitude => lng, distancia_max_km => 2)::text;
  perform set_config('request.jwt.claims', '', true);
  return j like '%' || pg_temp.id(451) || '%';
end $$;
select is(pg_temp.na_lista_de(23, -15.7942, -47.8822) or pg_temp.na_lista_de(23, -15.8300, -48.0500), false, 'R19');

-- ── A. A conta excluída ──────────────────────────────────────────────────────
select pg_temp.casa(41, 31, '99999999999900', array[411]);
select pg_temp.casa(42, 32, '99999999999901', array[421]);
select pg_temp.esconde('operacao_moderar_conteudo', 411) \g /dev/null
select pg_temp.esconde('operacao_moderar_texto', 421) \g /dev/null
select pg_temp.classifica(411), pg_temp.classifica(421) \g /dev/null
select privado.excluir_conta(pg_temp.id(31)), privado.excluir_conta(pg_temp.id(32)) \g /dev/null
select pg_temp.agora('2027-09-01 12:00:00');
select privado.executar_retencao_diaria() \g /dev/null
select is(pg_temp.linha(411), pg_temp.inteira(411), 'A1');
select is(pg_temp.no_ponto(411), true, 'A2');
select is(pg_temp.guardado(421), 'Recebe 421|Traje 421|Observação 421', 'A3');

-- ── B. A casa sem ninguém ────────────────────────────────────────────────────
select pg_temp.agora('2027-09-02 12:00:00');
select pg_temp.casa(43, 33, '99999999999902', array[431, 432]);
select pg_temp.esconde('operacao_moderar_conteudo', 431) \g /dev/null
select pg_temp.esconde('operacao_moderar_texto', 432) \g /dev/null
select pg_temp.classifica(431), pg_temp.classifica(432) \g /dev/null
delete from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(43);
select pg_temp.agora('2028-06-01 12:00:00');
select privado.executar_retencao_diaria() \g /dev/null
select is(pg_temp.linha(431), pg_temp.inteira(431), 'B1');
select is(pg_temp.no_ponto(431), true, 'B2');
select is(pg_temp.guardado(432), 'Recebe 432|Traje 432|Observação 432', 'B3');

-- ── C. No fim da guarda ──────────────────────────────────────────────────────
select pg_temp.solta_e_roda() \g /dev/null
select is(pg_temp.linha(411) like '%Sintética 1078%', false, 'C1');
select is(pg_temp.no_ponto(411), false, 'C2');
select is(pg_temp.guardado(421) like 'Recebe%', false, 'C3');
select is(pg_temp.linha(431) like '%Sintética 1078%', false, 'C5');
select is(pg_temp.no_ponto(431), false, 'C6');
select is(pg_temp.guardado(432) like 'Recebe%', false, 'C7');

-- ── L. As funções expostas que leem a vaga ──────────────────────────────────
-- Função nova que leia um dos cinco campos cai aqui: ela passa por `privado.vaga_como_se_ve` ou é conferida e entra na lista.
-- `cadastrar_estabelecimento`, `chamar_profissional`, `denunciar`, `publicar_escala` e `publicar_vaga` não devolvem nenhum dos
-- cinco de outra vaga; `republicar_vaga` e `republicar_posicoes_restantes` recusam a vaga guardada.
with recursive le (oid, proname) as (
  select p.oid, p.proname::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'privado') and p.prosrc ~ '(public\.vaga|vaga_como_se_ve)\M'
     and p.prosrc ~ '\m(local|ponto|responsavel_local|traje|observacoes)\M'
  union
  select p.oid, p.proname::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    join le on p.prosrc ~ ('(public|privado)\.' || le.proname || '\M\s*\(')
   where n.nspname in ('public', 'privado')
)
select is((select string_agg(distinct le.proname, ',' order by le.proname) from le join pg_proc p on p.oid = le.oid
            where p.pronamespace = 'public'::regnamespace
              and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))),
          'cadastrar_estabelecimento,chamar_profissional,denunciar,detalhe_chamada,detalhe_vaga,fazer_checkin,fazer_checkout,'
          || 'gerar_codigo_checkin,meus_turnos,minhas_candidaturas,painel_estabelecimento,publicar_a_partir_da_chamada,publicar_escala,publicar_vaga,'
          || 'republicar_posicoes_restantes,republicar_vaga,responder_chamada,retirar_candidatura,vagas_abertas,validar_codigo_checkin', 'L1');

-- ── T. Do texto classificado até ele sair ────────────────────────────────────
select pg_temp.agora('2029-02-01 12:00:00');
select pg_temp.casa(46, 38, '99999999999967', array[461, 462, 463, 464]);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(39), pg_temp.id(46), 'administrador');
insert into privado.recurso (chave, ligado) values ('chamada_direta', true) on conflict (chave) do update set ligado = true;
update public.vaga set origem = 'chamada_direta' where id = pg_temp.id(464);
insert into public.posicao (id, vaga_id, estado, inicio_em, fim_em)
select pg_temp.id(700 + v - 400), pg_temp.id(v), 'aberta', privado.agora() + interval '2 days', privado.agora() + interval '2 days 4 hours'
  from unnest(array[461, 462, 463]) v;
insert into public.candidatura (posicao_id, profissional_id, estado)
select pg_temp.id(300 + v), pg_temp.id(124), 'pendente' from unnest(array[461, 462, 463]) v;
-- Quem o despacho da vaga 463 alcança: 123 pela distância, 122 por ser da equipe de confiança da casa.
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(n), (select id from public.funcao where nome = 'garçom') from unnest(array[122, 123]) n on conflict do nothing;
insert into public.disponibilidade (profissional_id, dia_semana, hora_inicio, hora_fim)
select pg_temp.id(n), d, '00:00', '23:59' from unnest(array[122, 123]) n cross join generate_series(0, 6) d;
insert into public.equipe_confianca (estabelecimento_id, profissional_id) values (pg_temp.id(46), pg_temp.id(122));
create function pg_temp.alcanca() returns text language sql as $$
  select coalesce(string_agg(right(profissional_id::text, 3), ' ' order by 1), '') from privado.elegiveis(pg_temp.id(463))
   where profissional_id in (pg_temp.id(122), pg_temp.id(123)) $$;
select is(pg_temp.alcanca(), right(pg_temp.id(122)::text, 3) || ' ' || right(pg_temp.id(123)::text, 3), 'T0');
-- O nome da regra que recusa a gravação. O que passar é desfeito.
create function pg_temp.regra(comando text) returns text language plpgsql as $$
declare nome text;
begin
  execute comando;
  raise exception using errcode = 'P9999';
exception
  when sqlstate 'P9999' then return 'ok';
  when check_violation or unique_violation then
    get stacked diagnostics nome = constraint_name;
    return nome;
end $$;
create function pg_temp.responde_com(endereco text, quem_recebe text) returns text language sql as $$
  select format('insert into privado.resposta_sobre_a_vaga (vaga_id, sobre_o_endereco, sobre_quem_recebe, respondida_por, respondida_em) values (%L, %L, %L, %L, privado.agora())',
                pg_temp.id(461), endereco, quem_recebe, pg_temp.id(3)) $$;
select is(pg_temp.regra(pg_temp.responde_com('outro', 'nao')), 'resposta_sobre_a_vaga_sobre_o_endereco_check', 'K1');
select is(pg_temp.regra(pg_temp.responde_com('nao', 'outro')), 'resposta_sobre_a_vaga_sobre_quem_recebe_check', 'K2');
-- Uma resposta antiga, de antes da classificação.
insert into privado.resposta_sobre_a_vaga (vaga_id, sobre_o_endereco, sobre_quem_recebe, respondida_por, respondida_em)
values (pg_temp.id(463), 'nao', 'nao', pg_temp.id(3), privado.agora() - interval '1 day');
select pg_temp.esconde('operacao_moderar_conteudo', v), pg_temp.classifica(v) from unnest(array[461, 462, 463, 464]) v \g /dev/null
select is(privado.duvida_na_vaga(pg_temp.id(463), 'endereco'), true, 'T1: resposta de antes não vale');
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, origem)
select pg_temp.id(400 + v), 'denuncia', pg_temp.id(21), pg_temp.id(46), 'outro', 'Relato sintético', 'app' from unnest(array[461, 462, 463]) v;
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, separada_em, email_decisao_em)
select pg_temp.id(400 + v), 'texto_vaga', pg_temp.id(v), privado.agora(), privado.agora() from unnest(array[461, 462, 463]) v;

create function pg_temp.ve(quem int, n int) returns text language plpgsql as $$
declare j text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(quem), 'role', 'authenticated')::text, true);
  j := public.detalhe_vaga(pg_temp.id(n))::text || public.minhas_candidaturas()::text;
  perform set_config('request.jwt.claims', '', true);
  return pg_temp.aparece(j, n);
end $$;
create function pg_temp.as_tres() returns text language sql as
  $$ select pg_temp.ve(24, 461) || '|' || pg_temp.ve(24, 462) || '|' || pg_temp.ve(24, 463) $$;
create function pg_temp.responde(n int, quem int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_responder_sobre_a_vaga(%L, %L, %L, %L)', pg_temp.id(n), 'nao', 'nao', pg_temp.id(quem))) $$;

-- A resposta de antes: a vaga volta à lista da equipe, e o nome não herda a resposta antiga.
savepoint antiga;
create function pg_temp.falta_responder(n int) returns boolean language sql as
  $$ select exists (select 1 from privado.vagas_sem_resposta() x where x like '%' || pg_temp.id(n) || '%') $$;
select is(pg_temp.falta_responder(463), true, 'T1b');
select privado.operacao_marcar_endereco_da_vaga(pg_temp.id(463), 'Motivo sintético do teste', pg_temp.id(3), false) \g /dev/null
select is((select sobre_o_endereco || ' ' || sobre_quem_recebe from privado.resposta_sobre_a_vaga where vaga_id = pg_temp.id(463)), 'nao duvida', 'T1c');
select is(pg_temp.falta_responder(463), false, 'T1d');
rollback to savepoint antiga;

-- Os três comandos que respondem pela vaga, por cada relação com ela.
create function pg_temp.tres(n int, quem int) returns text language sql as $$
  select string_agg(r, '|') from unnest(array[
    pg_temp.tenta(format('select privado.operacao_responder_sobre_a_vaga(%L, %L, %L, %L)', pg_temp.id(n), 'nao', 'nao', pg_temp.id(quem))),
    pg_temp.tenta(format('select privado.operacao_marcar_endereco_da_vaga(%L, %L, %L, false)', pg_temp.id(n), 'Motivo sintético do teste', pg_temp.id(quem))),
    pg_temp.tenta(format('select privado.operacao_marcar_endereco_da_vaga(%L, %L, %L, true)', pg_temp.id(n), 'Motivo sintético do teste', pg_temp.id(quem)))]) r $$;
savepoint sem_relacao;
select is(pg_temp.tres(461, 6), 'ok|ok|ok', 'W0');
rollback to savepoint sem_relacao;
savepoint posicao;
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(771), id, 'confirmada', pg_temp.id(106), privado.agora(), inicio_em, fim_em from public.vaga where id = pg_temp.id(461);
select is(pg_temp.tres(461, 6), repeat('sem_permissao operador_id|', 2) || 'sem_permissao operador_id', 'W1');
rollback to savepoint posicao;
savepoint candidatura;
insert into public.candidatura (posicao_id, profissional_id, estado) values (pg_temp.id(761), pg_temp.id(106), 'pendente');
select is(pg_temp.tres(461, 6), repeat('sem_permissao operador_id|', 2) || 'sem_permissao operador_id', 'W2');
rollback to savepoint candidatura;
savepoint chamada;
insert into public.chamada (vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(461), pg_temp.id(106), pg_temp.id(46), pg_temp.id(38), privado.agora() + interval '1 day', gen_random_uuid());
select is(pg_temp.tres(461, 6), repeat('sem_permissao operador_id|', 2) || 'sem_permissao operador_id', 'W3');
rollback to savepoint chamada;
savepoint criou_a_chamada;
insert into public.chamada (vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(461), pg_temp.id(124), pg_temp.id(46), pg_temp.id(6), privado.agora() + interval '1 day', gen_random_uuid());
select is(pg_temp.tres(461, 6), repeat('sem_permissao operador_id|', 2) || 'sem_permissao operador_id', 'W6');
rollback to savepoint criou_a_chamada;
savepoint publicou;
update public.vaga set publicado_por = pg_temp.id(6) where id = pg_temp.id(421);
select is(privado.relacao_com_a_vaga(pg_temp.id(421), pg_temp.id(6))::text || ' '
          || pg_temp.tenta(format('select privado.exigir_sem_relacao_com_a_vaga(%L, %L)', pg_temp.id(421), pg_temp.id(6))),
          'false sem_permissao operador_id', 'W7');
rollback to savepoint publicou;
-- Denúncia feita por quem opera, ligada à vaga só pelo turno ou só pela chamada.
savepoint pelo_turno;
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(772), id, 'confirmada', pg_temp.id(124), privado.agora(), inicio_em, fim_em from public.vaga where id = pg_temp.id(461);
insert into public.turno (id, posicao_id, verificacao, valor_acordado_centavos) values (pg_temp.id(972), pg_temp.id(772), 'pendente', 15000);
insert into public.ocorrencia (tipo, autor_id, turno_id, motivo, relato, origem)
values ('denuncia', pg_temp.id(6), pg_temp.id(972), 'outro', 'Relato sintético', 'app');
select is(pg_temp.tres(461, 6), repeat('sem_permissao operador_id|', 2) || 'sem_permissao operador_id', 'W4');
rollback to savepoint pelo_turno;
savepoint pela_chamada;
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(973), pg_temp.id(461), pg_temp.id(124), pg_temp.id(46), pg_temp.id(38), privado.agora() + interval '1 day', gen_random_uuid());
insert into public.ocorrencia (tipo, autor_id, chamada_id, motivo, relato, origem)
values ('denuncia', pg_temp.id(6), pg_temp.id(973), 'outro', 'Relato sintético', 'app');
select is(pg_temp.tres(461, 6), repeat('sem_permissao operador_id|', 2) || 'sem_permissao operador_id', 'W5');
rollback to savepoint pela_chamada;

-- Quem tem relação com a vaga não responde.
savepoint relacao;
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.id(861), pg_temp.id(6), 'conheco');
select is(pg_temp.responde(461, 6), 'sem_permissao operador_id', 'T2');
rollback to savepoint relacao;
savepoint candidatou;
insert into public.candidatura (posicao_id, profissional_id, estado) values (pg_temp.id(762), pg_temp.id(106), 'pendente');
select is(pg_temp.responde(462, 6), 'sem_permissao operador_id', 'T3');
rollback to savepoint candidatou;

select privado.excluir_conta(pg_temp.id(38)) \g /dev/null
select is(pg_temp.as_tres(), '||', 'T4: conta excluída');
select is(pg_temp.alcanca(), right(pg_temp.id(122)::text, 3), 'T4b: o raio não se aplica sem endereço na tela');
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(39), 'role', 'authenticated')::text, true) \g /dev/null
select is(pg_temp.tenta(format('select public.publicar_a_partir_da_chamada(%L, gen_random_uuid(), %L)', pg_temp.id(464), 'urgencia')),
          'vaga_encerrada', 'T5');
select set_config('request.jwt.claims', '', true) \g /dev/null
select privado.operacao_marcar_menor(pg_temp.id(861), 'indicio', 'Marca sintética do teste', pg_temp.id(3)) \g /dev/null
select privado.operacao_marcar_menor(pg_temp.id(862), 'sem_indicio', 'Marca sintética do teste', pg_temp.id(3), 'dados') \g /dev/null
select is(pg_temp.as_tres(), '||', 'T6: marcada');

-- O aviso da guarda confirmado e os prazos dela passados.
create function pg_temp.passa_a_guarda(ate text) returns void language plpgsql as $$
declare r record;
begin
  perform privado.vigiar_guarda_do_classificado();
  for r in select msg_id, message ->> 'codigo' as codigo from pgmq.q_email where message ->> 'codigo' like 'apagamento_em_7_dias_%' loop
    perform privado.confirmar_aviso_de_apagamento(r.codigo);
    perform pgmq.delete('email', r.msg_id);
  end loop;
  perform pg_temp.agora(ate);
  perform privado.executar_retencao_diaria();
end $$;
select pg_temp.passa_a_guarda('2029-05-01 12:00:00') \g /dev/null
select is(privado.guarda_do_registro_vale('texto_vaga', (select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(461))),
          false, 'T7: a guarda acabou');
select is(pg_temp.linha(461) || pg_temp.linha(462) || pg_temp.linha(463), pg_temp.inteira(461) || pg_temp.inteira(462) || pg_temp.inteira(463),
          'T8: e o texto segue na linha');
select is(pg_temp.as_tres(), '||', 'T9: guarda encerrada');
select is(pg_temp.responde(461, 3), 'ok', 'T10: a equipe ainda responde');
select is(pg_temp.ve(24, 461), '', 'T11');

-- O caso termina, e o texto sai.
select privado.operacao_decidir_aviso_menor(pg_temp.id(862), 'nao_comunicar', 'Decisão sintética do teste', pg_temp.id(3)) \g /dev/null
select privado.operacao_encerrar_denuncia(pg_temp.id(862), 'Justificativa sintética do teste', pg_temp.id(3)) \g /dev/null
-- Vencido o prazo do texto oculto, o aviso sai num dia e o apagamento vem depois de confirmado.
select pg_temp.passa_a_guarda('2029-08-10 12:00:00') \g /dev/null
select pg_temp.passa_a_guarda('2029-08-20 12:00:00') \g /dev/null
select is(pg_temp.linha(462) like '%sala 462%' or pg_temp.linha(462) like '%Recebe 462%', false, 'T12: caso encerrado, texto apagado');
select is(pg_temp.ve(24, 462), '', 'T13');
select is(pg_temp.linha(461) || '#' || pg_temp.ve(24, 461), pg_temp.inteira(461) || '#', 'T14: com o caso em aberto, o texto fica e não aparece');

-- ── V. A chegada, o código e a saída ─────────────────────────────────────────
select pg_temp.agora('2030-01-10 12:00:00');
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1078.invalid', now(), now(), false, false
  from unnest(array[17, 18, 19, 25, 26, 27, 28, 29, 40, 41, 42]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 30 then 'profissional' else 'contratante' end::perfil_conta, 'Conta Sintética', 'p' || n || '@t1078.invalid',
       '+5561999078' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[17, 18, 19, 25, 26, 27, 28, 29, 40, 41, 42]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[17, 18, 19, 25, 26, 27, 28, 29]) n;
select pg_temp.casa(48, 40, '99999999999942', array[481]);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(41), pg_temp.id(48), 'administrador');
select pg_temp.casa(47, 42, '99999999999999', array[471]);
update public.vaga set posicoes = 6 where id in (pg_temp.id(481), pg_temp.id(471));
-- Posição 8NN e turno 9NN são da pessoa NN.
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(800 + n), g.id, 'confirmada', pg_temp.id(100 + n), privado.agora(), g.inicio_em, g.fim_em
  from unnest(array[17, 18, 19, 25, 26, 27, 28, 29]) n
  join public.vaga g on g.id = pg_temp.id(case when n in (19, 29) then 471 else 481 end);
insert into public.turno (id, posicao_id, verificacao, valor_acordado_centavos)
select pg_temp.id(900 + n), pg_temp.id(800 + n), 'pendente', 15000 from unnest(array[17, 18, 19, 25, 26, 27, 28, 29]) n;
select pg_temp.esconde('operacao_moderar_conteudo', 481), pg_temp.classifica(481) \g /dev/null
select privado.excluir_conta(pg_temp.id(40)) \g /dev/null
select pg_temp.agora('2030-01-12 12:00:00');
update privado.recurso set ligado = true where chave = 'checkin_por_codigo';

create function pg_temp.como(quem int, comando text) returns text language plpgsql as $$
declare j text; v_msg text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(quem), 'role', 'authenticated')::text, true);
  execute comando into j;
  perform set_config('request.jwt.claims', '', true);
  return j;
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_msg = message_text;
  return v_msg::json ->> 'code';
end $$;
create function pg_temp.chega(quem int, m text) returns text language sql as
  $$ select pg_temp.como(quem, format('select public.fazer_checkin(%L, %s, privado.agora())::text', pg_temp.id(900 + quem), m)) $$;
create function pg_temp.digita(quem int, codigo text, m text) returns text language sql as
  $$ select pg_temp.como(quem, format('select public.validar_codigo_checkin(%L, %L, %s)::text', pg_temp.id(900 + quem), codigo, m)) $$;
create function pg_temp.sai(quem int, m text) returns text language sql as
  $$ select pg_temp.como(quem, format('select public.fazer_checkout(%L, %s, privado.agora())::text', pg_temp.id(900 + quem), m)) $$;
create function pg_temp.gera(casa int, quem int) returns text language sql as $$
  select case when r like '{%' then 'ok' else r end
    from (select pg_temp.como(casa, format('select public.gerar_codigo_checkin(%L)::text', pg_temp.id(900 + quem))) as r) x $$;
create function pg_temp.codigo(quem int) returns text language sql as
  $$ select codigo from privado.checkin_codigo where turno_id = pg_temp.id(900 + quem) $$;
create function pg_temp.errado(quem int) returns text language sql as
  $$ select lpad(((pg_temp.codigo(quem)::int + 1) % 1000000)::text, 6, '0') $$;
create function pg_temp.gravado(quem int) returns text language sql as $$
  select concat_ws(' ', t.checkin_tipo, t.verificacao, 'd=' || coalesce(t.checkin_distancia_m::text, '-'), 's=' || coalesce(t.checkout_distancia_m::text, '-'),
         t.checkin_recebido_em, c.erros,
         (select string_agg(faixa || ':' || resultado, ',' order by faixa, resultado) from privado.checkin_codigo_tentativa where turno_id = t.id))
    from public.turno t left join privado.checkin_codigo c on c.turno_id = t.id where t.id = pg_temp.id(900 + quem) $$;
-- Faz, olha a resposta e a linha, e desfaz.
create function pg_temp.e_se(quem int, feito text) returns text language plpgsql as $$
declare v text;
begin
  execute 'select ' || feito into v;
  v := coalesce(v, '') || ' # ' || pg_temp.gravado(quem);
  raise exception using errcode = 'P0999', message = v;
exception when sqlstate 'P0999' then
  get stacked diagnostics v = message_text;
  return v;
end $$;
create function pg_temp.quatro(quem int, feito text) returns text language sql as $$
  select count(distinct r) || ' ' || min(r)
    from (select pg_temp.e_se(quem, format(feito, d)) as r from unnest(array['null', '0', '30', '5000']) d) x $$;

select is(pg_temp.como(3, format('select privado.endereco_fora_da_tela(%L, %L)::text', pg_temp.id(481), pg_temp.id(25)))
          || '|' || pg_temp.como(3, format('select privado.endereco_fora_da_tela(%L, %L)::text', pg_temp.id(471), pg_temp.id(29))), 'true|false', 'V0');
select matches(pg_temp.quatro(25, 'pg_temp.chega(25, %L)'), '^1 .*"distancia_m": null.* # manual pendente d=- ', 'V1');
select pg_temp.chega(25, '5000') as r25 \gset
select is((:'r25'::jsonb ->> 'codigo_disponivel') || ' ' || coalesce(:'r25'::jsonb ->> 'distancia_m', '-'), 'true -', 'V2');
select is((select count(*)::int from public.notificacao where tipo = 'checkin_manual_pendente' and referencia_id = pg_temp.id(925) and usuario_id = pg_temp.id(41)), 1, 'V3');
select is(pg_temp.gera(41, 25), 'ok', 'V4');
select matches(pg_temp.quatro(25, 'pg_temp.digita(25, pg_temp.errado(25), %L)'), '^1 .*codigo_invalido.*sem_posicao:recusada$', 'V5');
-- V30 a V33: o bloqueio depois da terceira e da sexta tentativa, com o estado trocando no meio.
savepoint viradas;
create function pg_temp.recusa_do_codigo(quem int, codigo text, m int) returns text language plpgsql as $$
declare j jsonb; v_msg text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(quem), 'role', 'authenticated')::text, true);
  j := public.validar_codigo_checkin(pg_temp.id(900 + quem), codigo, m);
  perform set_config('request.jwt.claims', '', true);
  return concat_ws(' ', j ->> 'code', j ->> 'details');
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_msg = message_text;
  return concat_ws(' ', v_msg::json ->> 'code', v_msg::json ->> 'details');
end $$;
create function pg_temp.responde_agora(valor text) returns void language sql as
  $$ select privado.operacao_responder_sobre_a_vaga(pg_temp.id(481), valor, valor, pg_temp.id(3)) $$;
select pg_temp.digita(25, pg_temp.errado(25), '5000'), pg_temp.digita(25, pg_temp.errado(25), 'null') \g /dev/null
select is(pg_temp.recusa_do_codigo(25, pg_temp.errado(25), 30), 'codigo_bloqueado temporario', 'V30');
select pg_temp.responde_agora('nao') \g /dev/null
select is(pg_temp.recusa_do_codigo(25, coalesce(pg_temp.codigo(25), '000000'), 5), 'codigo_bloqueado temporario', 'V31');
select pg_temp.agora('2030-01-12 12:06:00');
select pg_temp.chega(25, '5') \g /dev/null
select pg_temp.gera(41, 25) \g /dev/null
select pg_temp.responde_agora('duvida') \g /dev/null
select pg_temp.digita(25, pg_temp.errado(25), '0'), pg_temp.digita(25, pg_temp.errado(25), '30') \g /dev/null
select is(pg_temp.recusa_do_codigo(25, pg_temp.errado(25), 5000), 'codigo_bloqueado encerrado', 'V32');
select pg_temp.responde_agora('nao') \g /dev/null
select is(pg_temp.recusa_do_codigo(25, coalesce(pg_temp.codigo(25), '000000'), 5) || ' ' || pg_temp.gera(41, 25), 'codigo_bloqueado encerrado codigo_bloqueado', 'V33');
rollback to savepoint viradas;

savepoint tentativas;
select pg_temp.digita(25, pg_temp.errado(25), '5000'), pg_temp.digita(25, pg_temp.errado(25), '30') \g /dev/null
select is(pg_temp.digita(25, pg_temp.errado(25), '0')::jsonb ->> 'code', 'codigo_bloqueado', 'V5b');
rollback to savepoint tentativas;
select is(pg_temp.digita(25, pg_temp.codigo(25), '5000')::jsonb ->> 'verificacao', 'verificado', 'V6');
select is(split_part(pg_temp.gravado(25), ' d=', 2) like '- s=-%', true, 'V7');
select matches(pg_temp.quatro(25, 'pg_temp.sai(25, %L)'), '^1 .*"distancia_m": null.* s=- ', 'V8');

select pg_temp.chega(26, '30') \g /dev/null
select is(pg_temp.gera(41, 26), 'ok', 'V9');
select pg_temp.agora('2030-01-12 12:16:00');
select is(pg_temp.gera(41, 26) || ' ' || pg_temp.digita(26, pg_temp.errado(26), '30') || ' ' ||
          (select erros from privado.checkin_codigo where turno_id = pg_temp.id(926)), 'checkin_pendente checkin_pendente 0', 'V10');
select pg_temp.chega(26, 'null') \g /dev/null
select is(pg_temp.gera(41, 26), 'ok', 'V11');

-- V12 a V15
savepoint volta;
select privado.operacao_responder_sobre_a_vaga(pg_temp.id(481), 'nao', 'nao', pg_temp.id(3)) \g /dev/null
select is(pg_temp.gera(41, 26), 'ok', 'V12');
select is(pg_temp.digita(26, pg_temp.codigo(26), '5000')::jsonb ->> 'code', 'fora_do_raio', 'V13');
select pg_temp.chega(26, '5000') \g /dev/null
select is(pg_temp.gera(41, 26), 'ok', 'V14');
select is(pg_temp.digita(26, pg_temp.codigo(26), '30')::jsonb ->> 'verificacao', 'verificado', 'V15');
rollback to savepoint volta;

-- V16 a V18
savepoint sai_da_tela;
select privado.operacao_responder_sobre_a_vaga(pg_temp.id(481), 'nao', 'nao', pg_temp.id(3)) \g /dev/null
select pg_temp.chega(27, '10') \g /dev/null
select is(split_part(pg_temp.gravado(27), ' s=', 1), 'manual pendente d=10', 'V16');
select privado.operacao_responder_sobre_a_vaga(pg_temp.id(481), 'duvida', 'duvida', pg_temp.id(3)) \g /dev/null
select is(pg_temp.gera(41, 27), 'ok', 'V17');
select is(pg_temp.digita(27, pg_temp.codigo(27), 'null')::jsonb ->> 'verificacao', 'verificado', 'V18');
rollback to savepoint sai_da_tela;

-- V34 e V35: a saída vale pelo estado da hora dela, qualquer que tenha sido o da chegada.
savepoint saida_escondida;
select privado.operacao_responder_sobre_a_vaga(pg_temp.id(481), 'nao', 'nao', pg_temp.id(3)) \g /dev/null
select pg_temp.chega(27, '10') \g /dev/null
select privado.operacao_responder_sobre_a_vaga(pg_temp.id(481), 'duvida', 'duvida', pg_temp.id(3)) \g /dev/null
select is(coalesce(pg_temp.sai(27, '30')::jsonb ->> 'distancia_m', '-') || ' ' || split_part(pg_temp.gravado(27), ' ', 3) || ' ' || split_part(pg_temp.gravado(27), ' ', 4),
          '- d=10 s=-', 'V34');
rollback to savepoint saida_escondida;
savepoint saida_a_vista;
select pg_temp.chega(27, '10') \g /dev/null
select privado.operacao_responder_sobre_a_vaga(pg_temp.id(481), 'nao', 'nao', pg_temp.id(3)) \g /dev/null
select is(coalesce(pg_temp.sai(27, '30')::jsonb ->> 'distancia_m', '-') || ' ' || split_part(pg_temp.gravado(27), ' ', 3) || ' ' || split_part(pg_temp.gravado(27), ' ', 4),
          '30 d=- s=30', 'V35');
rollback to savepoint saida_a_vista;

-- V19
select pg_temp.agora('2030-01-12 12:20:00');
select is(pg_temp.como(41, format('select public.reabrir_por_atraso(%L)::text', pg_temp.id(826))), 'posicao_nao_cancelavel', 'V19');

-- V20 e V21
savepoint desligada;
update privado.recurso set ligado = false where chave = 'checkin_por_codigo';
select matches(pg_temp.quatro(28, 'pg_temp.chega(28, %L)'), '^1 .*"distancia_m": null.* # manual pendente d=- ', 'V20');
select pg_temp.chega(28, '30') \g /dev/null
select is(pg_temp.como(41, format('select public.confirmar_checkin_manual(%L)::text', pg_temp.id(928)))::jsonb ->> 'verificacao', 'verificado', 'V21');
rollback to savepoint desligada;

-- V22 a V29
select is(pg_temp.chega(29, '5000')::jsonb ->> 'codigo_disponivel' || ' ' || split_part(pg_temp.gravado(29), ' s=', 1), 'false manual pendente d=5000', 'V22');
select is(pg_temp.gera(42, 29), 'checkin_pendente', 'V23');
select is(pg_temp.chega(29, 'null')::jsonb ->> 'codigo_disponivel', 'false', 'V24');
select is(pg_temp.chega(29, '50')::jsonb ->> 'codigo_disponivel', 'true', 'V25');
select is(pg_temp.gera(42, 29), 'ok', 'V26');
select is((pg_temp.digita(29, pg_temp.codigo(29), 'null')::jsonb ->> 'code') || ' ' || (pg_temp.digita(29, pg_temp.codigo(29), '5000')::jsonb ->> 'code'),
          'sem_localizacao fora_do_raio', 'V27');
select is(pg_temp.sai(29, '5000')::jsonb ->> 'distancia_m', '5000', 'V28');
savepoint comum;
update privado.recurso set ligado = false where chave = 'checkin_por_codigo';
select is(pg_temp.chega(19, '200')::jsonb ->> 'verificacao', 'verificado', 'V29');
rollback to savepoint comum;

-- ── X ────────────────────────────────────────────────────────────────────────
select privado.excluir_conta(pg_temp.id(41)) \g /dev/null
create function pg_temp.taxa(n int) returns text language sql as
  $$ select coalesce(taxa_comparecimento::text, '-') || '/' || coalesce(turnos_realizados, 0) from public.profissional where id = pg_temp.id(100 + n) $$;
create function pg_temp.pos(n int) returns text language sql as
  $$ select estado || ' ' || coalesce(falta, false) from public.posicao where id = pg_temp.id(800 + n) $$;
select pg_temp.taxa(18) as antes \gset
select is(pg_temp.pos(18) || ' · ' || pg_temp.pos(17), 'confirmada false · confirmada false', 'X1');
select is(pg_temp.chega(18, '30')::jsonb ->> 'verificacao', 'pendente', 'X2');
select is(pg_temp.sai(18, '30')::jsonb ->> 'turno_id', pg_temp.id(918)::text, 'X3');
select is(pg_temp.como(17, 'select public.meus_turnos()::text') like '%' || pg_temp.id(917) || '%', true, 'X4');
select is(privado.vigiar_turno_a_resolver(), 1, 'X5');
select pg_temp.agora('2030-01-12 15:50:00');
select is(pg_temp.chega(17, '30')::jsonb ->> 'verificacao', 'pendente', 'X6');
select pg_temp.agora('2030-01-14 12:00:00');
select privado.fechar_turnos_passados() \g /dev/null
select is(pg_temp.pos(18) || ' ' || pg_temp.taxa(18), 'cumprida false ' || :'antes', 'X7');
-- Quem não tocou segue a regra de sempre.
select is(pg_temp.pos(27), 'cancelada true', 'X8');

select * from finish();
rollback;
