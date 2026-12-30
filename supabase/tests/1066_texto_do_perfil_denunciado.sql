-- Guarda o texto do perfil denunciado quando há ordem de autoridade (20261225416000). Ids `10660000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1066';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = false where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
-- O envio do alerta sai na hora, e a função de e-mail o confirma (20261225410000).
create function pg_temp.envia() returns trigger language plpgsql as $$
begin
  perform privado.confirmar_aviso_de_apagamento(new.message ->> 'codigo');
  return null;
end $$;
create trigger envio_na_hora after insert on pgmq.q_email for each row
  when (new.message ->> 'codigo' like 'apagamento_em_7_dias_%') execute function pg_temp.envia();
select plan(84);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10660000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 3 é da equipe; 10 a 30 são denunciados (perfil 1NN); 31 a 49 denunciam.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1066.invalid', now(), now(), false, false
  from generate_series(3, 49) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || n,
       'p' || n || '@t1066.invalid', '+5561999066' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from generate_series(3, 49) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n from generate_series(10, 30) n;

create temp table funcoes as select row_number() over (order by nome) as n, id from public.funcao;
create function pg_temp.servico(prof int, f int, descricao text, inclui text) returns void language sql as $$
  insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(100 + prof), id from funcoes where n = f on conflict do nothing;
  insert into public.profissional_servico (profissional_id, funcao_id, unidade, descricao_pacote, inclui)
  select pg_temp.id(100 + prof), id, 'pacote', descricao, inclui from funcoes where n = f;
$$;

create temp table caso (k text primary key, oc uuid, ordem uuid);
create function pg_temp.denuncia(k text, quem int, alvo int, motivo text default 'outro') returns void language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(100 + alvo);
begin
  perform pg_temp.como(quem);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => 'profissional', alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => 'texto_perfil', parece_menor => 'nao',
    papel => case when motivo in ('conteudo_intimo', 'violencia_mulher') then 'outra_pessoa' end);
  reset role;
  perform pg_temp.como(null);
  insert into caso (k, oc) values (k, (r ->> 'ocorrencia_id')::uuid);
end $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.ordem(k text) returns uuid language sql as $$ select ordem from caso c where c.k = ordem.k $$;
create function pg_temp.marca_ordem(k text) returns void language sql as
  $$ update caso c set ordem = privado.operacao_marcar_ordem('ocorrencia', c.oc, 'oficio sintetico 1066', null, pg_temp.id(3)) where c.k = marca_ordem.k $$;
create function pg_temp.encerra_ordem(k text) returns void language sql as
  $$ select privado.operacao_encerrar_ordem(pg_temp.ordem(k), pg_temp.id(3)) $$;
create function pg_temp.fecha_denuncias() returns void language sql as
  $$ update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where tipo = 'denuncia' and resolvido_em is null and id in (select oc from caso) $$;
create function pg_temp.copia(k text) returns jsonb language sql as
  $$ select g.dados - 'profissional_id' from privado.guarda_da_apuracao g where g.origem = 'perfil' and g.origem_id = pg_temp.ordem(k) $$;
create function pg_temp.confere(k text) returns text language sql as $$ select privado.guardar_perfil_na_ordem(pg_temp.ordem(k)) $$;
create function pg_temp.marcas(k text) returns jsonb language sql as
  $$ select i.marcas from privado.impressao_do_perfil i where i.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.diz(k text) returns text language sql as
  $$ select privado.operacao_resumo_da_ordem(pg_temp.ordem(k), pg_temp.id(3)) ->> 'copia_do_perfil' $$;
create function pg_temp.apresenta(n int, texto text) returns void language sql as
  $$ update public.profissional set apresentacao = texto where id = pg_temp.id(100 + n) $$;

-- ── A. O código ──────────────────────────────────────────────────────────────
select pg_temp.denuncia('a', 31, 12);
select pg_temp.denuncia('b', 32, 12);
select is(jsonb_array_length(pg_temp.marcas('a')), 1, 'A1: a denúncia anota um código por trecho');
select ok(pg_temp.marcas('a')::text !~ 'Apresenta', 'A2: o que se anota é um código, não o trecho');
select isnt(pg_temp.marcas('a'), pg_temp.marcas('b'), 'A3: cada denúncia com o seu sal');
select ok(position(pg_temp.marcas('a') #>> '{0,m}' in privado.meus_dados(pg_temp.id(31))::text || privado.meus_dados(pg_temp.id(12))::text) = 0,
          'A4: o código não entra no arquivo de dados de nenhum dos dois');
select is((select coalesce(string_agg(r, ','), '') from unnest(array['anon', 'authenticated', 'service_role']) r
            where has_table_privilege(r, 'privado.impressao_do_perfil', 'select, insert, update, delete')), '', 'A5: a tabela não se alcança por fora');
select is((select count(*)::int from unnest(array['privado.texto_do_perfil(uuid)', 'privado.guardar_perfil_na_ordem(uuid)',
             'privado.copiar_perfil_e_avisar(uuid)', 'privado.marca_do_trecho(bytea,text)', 'privado.trechos_do_texto(jsonb)']) f,
             unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')), 0, 'A6: nem as funções pelo app');

-- ── B. Duas denúncias da mesma versão, ordens em momentos diferentes ─────────
select pg_temp.fecha_denuncias();
select pg_temp.marca_ordem('a');
select is(pg_temp.copia('a'), '{"apresentacao": "Apresentação sintética 12"}'::jsonb, 'B1: a ordem copia o trecho denunciado');
select pg_temp.apresenta(12, 'Segundo texto sintético');
select pg_temp.marca_ordem('b');
select is(pg_temp.copia('b'), '{"apresentacao": "Apresentação sintética 12"}'::jsonb, 'B2: a segunda ordem copia da cópia da primeira, em linha própria');
savepoint duas;
select pg_temp.agora('2027-01-12 12:00:00');
select pg_temp.encerra_ordem('a');
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is(pg_temp.copia('a'), null, 'B3: encerrada a primeira, a cópia dela sai');
select is(pg_temp.copia('b') ->> 'apresentacao', 'Apresentação sintética 12', 'B4: e a da segunda fica');
rollback to savepoint duas;

-- ── C. A cópia é só do que foi denunciado ─────────────────────────────────────
select pg_temp.denuncia('campo', 33, 13);
select pg_temp.fecha_denuncias();
update public.profissional set onde_trabalhei = 'Campo sintético' where id = pg_temp.id(113);
select pg_temp.marca_ordem('campo');
select is(pg_temp.copia('campo'), '{"apresentacao": "Apresentação sintética 13"}'::jsonb, 'C1: a cópia traz o campo denunciado');
select is(pg_temp.confere('campo'), 'completa', 'C2: e está completa');

update public.profissional set cursos = array['Curso denunciado'] where id = pg_temp.id(114);
select pg_temp.servico(14, 1, 'Pacote denunciado', 'Inclui denunciado');
select pg_temp.denuncia('incluido', 34, 14);
select pg_temp.fecha_denuncias();
update public.profissional set cursos = array['Curso denunciado', 'Curso novo'] where id = pg_temp.id(114);
select pg_temp.servico(14, 2, 'Pacote novo', 'Inclui novo');
select pg_temp.marca_ordem('incluido');
select is(pg_temp.copia('incluido') -> 'cursos', '["Curso denunciado"]'::jsonb, 'C3: a cópia traz o curso denunciado');
select is((select jsonb_agg(v) from jsonb_each(pg_temp.copia('incluido') -> 'servicos') s(k, v)),
          '[{"inclui": "Inclui denunciado", "descricao_pacote": "Pacote denunciado"}]'::jsonb, 'C4: e o serviço denunciado');

-- ── D. A cópia guardada pela ordem ────────────────────────────────────────────
update public.profissional set cursos = array['Curso apagado'] where id = pg_temp.id(115);
select pg_temp.servico(15, 1, 'Pacote apagado', 'Inclui apagado');
select pg_temp.denuncia('depois', 35, 15);
select pg_temp.fecha_denuncias();
select pg_temp.marca_ordem('depois');
delete from public.profissional_servico where profissional_id = pg_temp.id(115);
update public.profissional set cursos = null where id = pg_temp.id(115);
select is(pg_temp.copia('depois') -> 'cursos', '["Curso apagado"]'::jsonb, 'D1: a cópia da ordem guarda o curso denunciado');
select is((select count(*)::int from jsonb_each(pg_temp.copia('depois') -> 'servicos')), 1, 'D2: e o serviço denunciado');

select pg_temp.servico(16, 1, 'Pacote sumido', 'Inclui sumido');
select pg_temp.denuncia('antes', 36, 16);
select pg_temp.fecha_denuncias();
delete from public.profissional_servico where profissional_id = pg_temp.id(116);
select pg_temp.marca_ordem('antes');
select is(pg_temp.confere('antes'), 'parte', 'D3: o comando avisa quando a cópia não está completa');
select is(pg_temp.copia('antes'), '{"apresentacao": "Apresentação sintética 16"}'::jsonb, 'D4: e guarda o texto denunciado que há');

-- ── E. O texto denunciado ────────────────────────────────────────────────────
select pg_temp.denuncia('editado', 37, 17);
select pg_temp.fecha_denuncias();
select pg_temp.apresenta(17, 'Segundo texto sintético');
select pg_temp.marca_ordem('editado');
select is(pg_temp.copia('editado'), null, 'E1: a guarda só recebe texto que confere');
select is(pg_temp.confere('editado'), 'parte', 'E2: e o comando avisa');
select is(pg_temp.diz('editado'), 'parte', 'E3: o resumo repete o aviso');

select pg_temp.denuncia('volta', 38, 18);
select pg_temp.fecha_denuncias();
select pg_temp.apresenta(18, 'Outro texto');
select pg_temp.apresenta(18, 'Apresentação sintética 18');
select pg_temp.marca_ordem('volta');
select is(pg_temp.copia('volta'), '{"apresentacao": "Apresentação sintética 18"}'::jsonb, 'E4: o texto denunciado é copiado');
select is((select (r -> 'copias') || jsonb_build_object('falta', r -> 'copia_do_perfil')
             from (select privado.operacao_resumo_da_ordem(pg_temp.ordem('volta'), pg_temp.id(3)) as r) x),
          '{"perfil": 1, "falta": null}'::jsonb, 'E5: o resumo conta a cópia, sem dizer que falta');

-- ── F. Exclusão da conta depois da ordem ─────────────────────────────────────
select pg_temp.servico(19, 1, 'Pacote de quem saiu', 'Inclui de quem saiu');
select pg_temp.denuncia('exclui', 39, 19);
select pg_temp.fecha_denuncias();
select pg_temp.marca_ordem('exclui');
select privado.excluir_conta(pg_temp.id(19)) \g /dev/null
-- Os serviços da conta excluída saem na rotina, 15 dias depois.
select pg_temp.agora('2027-02-01 12:00:00');
select privado.limpar_foto_e_perfil_rico_de_contas_anonimizadas() \g /dev/null
select is((select count(*)::int from public.profissional_servico where profissional_id = pg_temp.id(119)), 0, 'F1: a conta excluída perde os serviços');
select is((select count(*)::int from jsonb_each(pg_temp.copia('exclui') -> 'servicos')), 1, 'F2: a cópia da ordem fica com o serviço');

-- ── G. Encerramento e limpeza ────────────────────────────────────────────────
select pg_temp.agora('2027-02-03 12:00:00');
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is(pg_temp.copia('exclui') ->> 'apresentacao', 'Apresentação sintética 19', 'G1: com a ordem, a limpeza não leva a cópia');
select pg_temp.encerra_ordem('exclui');
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is(pg_temp.copia('exclui'), null, 'G2: encerrada, a cópia sai');

-- ── H. O prazo do código ────────────────────────────────────────────────────
select pg_temp.denuncia('relato', 40, 20);
select pg_temp.denuncia('apagada', 41, 21);
select set_config('privado.retencao', 'on', true) \g /dev/null
update public.ocorrencia set relato = null where id = pg_temp.oc('relato');
select is(jsonb_array_length(pg_temp.marcas('relato')), 1, 'H1: o relato sair não leva o código');
delete from public.ocorrencia where id = pg_temp.oc('apagada');
select set_config('privado.retencao', 'off', true) \g /dev/null
select is((select count(*)::int from privado.impressao_do_perfil where ocorrencia_id = pg_temp.oc('apagada')), 0, 'H2: sem a denúncia, o código sai');

-- Quem denunciou exclui a conta: o código é de quem foi denunciado.
select pg_temp.denuncia('denunciante', 44, 25);
select privado.excluir_conta(pg_temp.id(44)) \g /dev/null
select pg_temp.agora('2027-02-20 12:00:00');
select privado.limpar_contas_anonimizadas() \g /dev/null
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(jsonb_array_length(pg_temp.marcas('denunciante')), 1, 'H3: a exclusão de quem denunciou não leva o código');

-- A conta denunciada é excluída, e o texto do perfil sai: o código sai junto.
select pg_temp.denuncia('denunciado', 45, 26);
select privado.excluir_conta(pg_temp.id(26)) \g /dev/null
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(jsonb_array_length(pg_temp.marcas('denunciado')), 1, 'H4: enquanto o texto não sai, o código fica');
select pg_temp.agora('2027-03-10 12:00:00');
select privado.limpar_contas_anonimizadas() \g /dev/null
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(pg_temp.marcas('denunciado'), null, 'H5: com o texto do perfil fora, o código sai');

-- Seis meses depois da decisão, e o que segura.
select pg_temp.denuncia('prazo', 46, 27);
select pg_temp.denuncia('ordem_segura', 47, 28);
select pg_temp.denuncia('aberta', 48, 29);
select pg_temp.denuncia('menor', 49, 27);
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste'
 where id in (pg_temp.oc('prazo'), pg_temp.oc('ordem_segura'), pg_temp.oc('menor'));
select pg_temp.marca_ordem('ordem_segura');
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('menor');
select pg_temp.denuncia('contestada', 38, 27);
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.oc('contestada');
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por)
values (pg_temp.id(300), 'texto_perfil', pg_temp.id(127), '{}', privado.agora(), 'manter', 'Motivo sintético', privado.agora(), pg_temp.id(3));
update privado.denuncia_detalhe set escondido_id = pg_temp.id(300) where ocorrencia_id = pg_temp.oc('contestada');
insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo)
values (pg_temp.id(300), privado.agora() + interval '30 days', privado.agora(), pg_temp.id(3), 'Contestação sintética');
select pg_temp.agora('2027-09-09 12:00:00');
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(jsonb_array_length(pg_temp.marcas('prazo')), 1, 'H6: antes dos 6 meses, o código fica');
select pg_temp.agora('2027-09-11 12:00:00');
select ok((select (privado.executar_retencao_diaria() ->> 'impressoes_do_perfil_vencidas')::int >= 1), 'H7: a rotina diária apaga o vencido');
select is(pg_temp.marcas('prazo'), null, 'H8: 6 meses depois da decisão, o código sai');
select is(array[jsonb_array_length(pg_temp.marcas('ordem_segura')), jsonb_array_length(pg_temp.marcas('menor')), jsonb_array_length(pg_temp.marcas('aberta'))],
          array[1, 1, 1], 'H9: ordem sobre a denúncia, apuração de menor e caso sem decisão seguram');
select is(jsonb_array_length(pg_temp.marcas('contestada')), 1, 'H10: a contestação em análise segura o código');
update privado.contestacao_da_retirada set respondida_em = privado.agora(), respondida_por = pg_temp.id(3) where escondido_id = pg_temp.id(300);
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(pg_temp.marcas('contestada'), null, 'H11: respondida, o código sai');

-- ── I. Denúncia sem código ────────────────────────────────────────────────────
select pg_temp.denuncia('sem_marca', 42, 22);
select pg_temp.fecha_denuncias();
delete from privado.impressao_do_perfil where ocorrencia_id = pg_temp.oc('sem_marca');
select pg_temp.marca_ordem('sem_marca');
select is(pg_temp.copia('sem_marca'), null, 'I1: sem o código, a decisão é da equipe');
select is(pg_temp.confere('sem_marca'), 'sem_conferencia', 'I2: o comando avisa que não dá para confirmar');
select is(pg_temp.diz('sem_marca'), 'sem_conferencia', 'I3: e o resumo, depois, continua dizendo');

-- ── J. Texto já escondido ────────────────────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('escondido', 43, 23, 'violencia_mulher');
select is((select apresentacao from public.profissional where id = pg_temp.id(123)), null, 'J1: o texto saiu do ar na denúncia');
select is(jsonb_array_length(pg_temp.marcas('escondido')), 1, 'J2: o código é anotado antes de ele sair');
select pg_temp.marca_ordem('escondido');
select is(pg_temp.confere('escondido'), 'completa', 'J3: o registro escondido serve de fonte, sem aviso');

delete from privado.impressao_do_perfil where ocorrencia_id = pg_temp.oc('escondido');
select is(pg_temp.confere('escondido'), 'completa', 'J4: sem o código, o registro escondido da própria denúncia segue preso, sem aviso');

-- ── K. Denúncia sem conta ────────────────────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = false where unica;
select privado.mudar_limite_do_aviso(100, 100, 100, 100, 100, 100, 100, pg_temp.id(3), 'valores de teste');
select privado.mudar_limite_do_recibo(100, 100, 100, pg_temp.id(3), 'valores de teste');
select privado.mudar_limite_dos_emails_do_aviso(100000, 100000, 100000, 1, pg_temp.id(3), 'valores de teste');
create temp table aviso as
  select (privado.notificar_conteudo(jsonb_build_object('nome', 'Quiteria Avisante', 'email', 'a1@aviso.invalid', 'papel', 'outra_pessoa',
            'motivo', 'conteudo_intimo', 'conteudo', 'texto_perfil', 'relato', 'Relato sintético do aviso', 'chave', pg_temp.id(9001),
            'perfil_nome', 'Ninguém Deste Nome'), '189.6.9.9') #>> '{corpo,protocolo}')::uuid as oc;
insert into caso (k, oc) select 'sem_conta', oc from aviso;
select is(pg_temp.marcas('sem_conta'), null, 'K1: sem perfil dito, não há código');
select privado.operacao_dizer_o_perfil(pg_temp.oc('sem_conta'), pg_temp.id(24), null, pg_temp.id(3), 'Respondeu com o link', null) \g /dev/null
select is(pg_temp.marcas('sem_conta'), null, 'K2: dito o perfil depois, a conferência fica com a equipe');
select pg_temp.marca_ordem('sem_conta');
select is(pg_temp.confere('sem_conta') || ' ' || coalesce(pg_temp.copia('sem_conta')::text, 'nada'), 'sem_conferencia nada', 'K3: e o comando chama a equipe');
-- Corrigido o perfil de uma denúncia que tinha código, o código do anterior sai.
select pg_temp.denuncia('corrigida', 31, 22);
update privado.denuncia_detalhe set conteudo = 'texto_perfil' where ocorrencia_id = pg_temp.oc('corrigida');
select is(pg_temp.marcas('corrigida'), null, 'K4: dito o perfil de novo, o código anterior sai');

-- ── M. A cópia à mão ─────────────────────────────────────────────────────────
select pg_temp.agora('2027-10-01 12:00:00');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(4)), (pg_temp.id(5));
create function pg_temp.mao(ordem uuid, motivo text default 'O oficio pede o perfil de hoje', codigo text default null, op int default 3) returns jsonb language sql as
  $$ select privado.operacao_copiar_perfil_na_ordem(ordem, motivo, pg_temp.id(op), codigo, 'perfil_de_hoje') $$;
create function pg_temp.recusa(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return 'ok';
exception when sqlstate 'PGRST' then
  return concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details');
end $$;
create temp table mo as select privado.operacao_marcar_ordem('conta', pg_temp.id(29), 'oficio sintetico 1066 conta', null, pg_temp.id(3), array['vaga', 'chamada', 'ocorrencia', 'estabelecimento']) as id;
create function pg_temp.mo() returns uuid language sql as $$ select id from mo $$;
create function pg_temp.na_guarda() returns int language sql as
  $$ select count(*)::int from privado.guarda_da_apuracao g where g.origem = 'perfil' and pg_temp.mo() = any (g.ordens) $$;
create temp table previa as select pg_temp.mao(pg_temp.mo()) as r;
select is((select (r - 'confirmacao') - 'ordem' from previa), '{"trechos": 1, "caracteres": 25, "confirmada": false}'::jsonb, 'M1: a prévia mostra só número e tamanho');
select is(pg_temp.na_guarda(), 0, 'M2: a prévia não copia');
select is(pg_temp.mao(pg_temp.mo(), 'O oficio pede o perfil de hoje', 'errado') ->> 'confirmada', 'false', 'M3: código errado não copia');
select is(pg_temp.recusa(format('select pg_temp.mao(%L, %L)', pg_temp.mo(), 'curto')), 'justificativa_insuficiente', 'M4: pede justificativa');
select pg_temp.apresenta(29, 'Texto de hoje do perfil');
select is(pg_temp.mao(pg_temp.mo(), 'O oficio pede o perfil de hoje', (select r ->> 'confirmacao' from previa)) ->> 'confirmada', 'false',
          'M5: o perfil mudou entre a prévia e a confirmação: não copia');
select is(pg_temp.mao(pg_temp.mo(), 'O oficio pede o perfil de hoje', pg_temp.mao(pg_temp.mo()) ->> 'confirmacao') ->> 'confirmada', 'true', 'M6: confirmado, copia');
select is((select g.dados ->> 'apresentacao' from privado.guarda_da_apuracao g where g.origem = 'perfil' and pg_temp.mo() = any (g.ordens)),
          'Texto de hoje do perfil', 'M7: o texto de hoje fica na guarda da ordem');
select is((select concat_ws(' ', operador_id = pg_temp.id(3), motivo, trechos, caracteres) from privado.copia_manual_do_perfil where ordem_id = pg_temp.mo()),
          't O oficio pede o perfil de hoje 1 23', 'M8: fica registrado quem, por quê e quanto');
select pg_temp.mao(pg_temp.mo(), 'O oficio pede o perfil de hoje', pg_temp.mao(pg_temp.mo()) ->> 'confirmacao') \g /dev/null
select is(array[pg_temp.na_guarda(), (select count(*)::int from privado.copia_manual_do_perfil where ordem_id = pg_temp.mo())], array[2, 2],
          'M16: cada confirmação grava a sua cópia e a sua anotação');
insert into privado.equipe_caso (ocorrencia_id) values (pg_temp.oc('aberta'));
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('aberta'), pg_temp.id(4), 'conheco');
select is(pg_temp.recusa(format('select pg_temp.mao(%L, %L, null, 4)', pg_temp.mo(), 'O oficio pede o perfil de hoje')), 'nao_encontrado ordem_id',
          'M9: quem conhece a parte de uma denúncia contra a conta recebe a resposta de ordem inexistente');
select is(pg_temp.recusa(format('select pg_temp.mao(%L)', pg_temp.ordem('antes'))), 'ok', 'M10: serve também à ordem sobre a denúncia');
select is((select count(*)::int from unnest(array['privado.operacao_copiar_perfil_na_ordem(uuid,text,uuid,text,text)', 'privado.limpar_impressoes_do_perfil()',
             'privado.impressoes_do_perfil_vencidas()']) f, unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute'))
          + (select count(*)::int from unnest(array['anon', 'authenticated', 'service_role']) r
              where has_table_privilege(r, 'privado.copia_manual_do_perfil', 'select, insert, update, delete')), 0, 'M11: nada disso se alcança pelo app');
select pg_temp.apresenta(29, 'Outro texto ainda');
update public.profissional set apresentacao = null where id = pg_temp.id(129);
select privado.excluir_conta(pg_temp.id(29)) \g /dev/null
select pg_temp.agora('2027-11-01 12:00:00');
select privado.limpar_contas_anonimizadas() \g /dev/null
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is(pg_temp.na_guarda(), 2, 'M12: a cópia continua depois de trocar, apagar e excluir a conta');
select privado.operacao_encerrar_ordem(pg_temp.mo(), pg_temp.id(3)) \g /dev/null
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is(pg_temp.na_guarda(), 0, 'M13: e sai quando a ordem termina');
select is(pg_temp.recusa(format('select pg_temp.mao(%L)', pg_temp.mo())), 'nao_encontrado ordem_id', 'M14: com a ordem encerrada, a cópia à mão é recusada');
create temp table vencida as
  select privado.operacao_marcar_ordem('conta', pg_temp.id(28), 'oficio sintetico 1066 prazo', '2027-11-05', pg_temp.id(3), array['vaga', 'chamada', 'ocorrencia', 'estabelecimento']) as id;
select pg_temp.agora('2027-11-06 12:00:00');
select is(pg_temp.recusa(format('select pg_temp.mao(%L)', (select id from vencida))), 'nao_encontrado ordem_id', 'M15: e com a ordem vencida também');

-- ── L. Duas denúncias do mesmo perfil ────────────────────────────────────────
select pg_temp.agora('2027-12-01 12:00:00');
select pg_temp.denuncia('velha', 36, 30);
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.oc('velha');
update public.profissional set onde_trabalhei = 'Outro campo sintético' where id = pg_temp.id(130);
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('urgente', 37, 30, 'violencia_mulher');
create function pg_temp.registro() returns privado.conteudo_escondido language sql as
  $$ select e.* from privado.conteudo_escondido e join privado.denuncia_detalhe d on d.escondido_id = e.id where d.ocorrencia_id = pg_temp.oc('urgente') $$;
select pg_temp.marca_ordem('velha');
select is(pg_temp.copia('velha'), '{"apresentacao": "Apresentação sintética 30"}'::jsonb, 'L1: a cópia da ordem traz o texto denunciado nela');
select ok(not privado.ordem_sobre_o_registro((pg_temp.registro()).id), 'L2: o registro da outra denúncia segue as regras dele');
set local frila.problema_no_endereco = 'nao';
select privado.aplicar_decisao(pg_temp.oc('urgente'), 'retirar', 'O texto não segue as regras', pg_temp.id(3), '{}', false, 'ofensa') \g /dev/null
select pg_temp.agora('2028-06-15 12:00:00');
select privado.vigiar_contestacoes() \g /dev/null
select pg_temp.agora('2028-07-01 12:00:00');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is((pg_temp.registro()).original ->> 'onde_trabalhei', null, 'L3: depois da rotina, o registro da outra está como as regras dele mandam');
select ok((pg_temp.registro()).apagado_em is not null, 'L4: e fica marcado como apagado');
select is(pg_temp.copia('velha') ->> 'apresentacao', 'Apresentação sintética 30', 'L5: a cópia da ordem continua');

-- ── O. O que a decisão sobre outra denúncia mantém fora da tela ───────────────
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.denuncia('primeira', 38, 10);
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.oc('primeira');
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('segunda', 39, 10, 'violencia_mulher');
select pg_temp.apresenta(10, 'Segundo texto sintético');
select privado.aplicar_decisao(pg_temp.oc('segunda'), 'manter', 'O texto segue as regras', pg_temp.id(3), '{}', false, null) \g /dev/null
create function pg_temp.mantido() returns privado.conteudo_escondido language sql as
  $$ select e.* from privado.conteudo_escondido e join privado.denuncia_detalhe d on d.escondido_id = e.id where d.ocorrencia_id = pg_temp.oc('segunda') $$;
select is((pg_temp.mantido()).nao_voltou ->> 'apresentacao', 'Apresentação sintética 10', 'O1: o registro mantém o que não voltou à tela');
select pg_temp.marca_ordem('primeira');
select is(pg_temp.copia('primeira') ->> 'apresentacao', 'Apresentação sintética 10', 'O2: a ordem busca o texto denunciado também ali');
select ok(not privado.ordem_sobre_o_registro((pg_temp.mantido()).id), 'O3: o registro da outra denúncia segue as regras dele');
select pg_temp.agora('2028-08-01 12:00:00');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is((pg_temp.mantido()).nao_voltou, null, 'O4: depois da rotina, o registro está como as regras dele mandam');
select is(pg_temp.copia('primeira') ->> 'apresentacao', 'Apresentação sintética 10', 'O5: a cópia da ordem continua');

-- ── P. Os 6 meses ────────────────────────────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.agora('2028-08-31 12:00:00');
select pg_temp.denuncia('fim_de_mes', 40, 11);
select pg_temp.denuncia('reanalise', 41, 11);
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id in (pg_temp.oc('fim_de_mes'), pg_temp.oc('reanalise'));
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por)
values (pg_temp.id(301), 'texto_perfil', pg_temp.id(111), '{}', privado.agora(), 'manter', 'Motivo sintético', privado.agora(), pg_temp.id(3));
update privado.denuncia_detalhe set escondido_id = pg_temp.id(301) where ocorrencia_id = pg_temp.oc('reanalise');
insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo)
values (pg_temp.id(301), privado.agora() + interval '30 days', privado.agora(), pg_temp.id(3), 'Contestação sintética');
select pg_temp.agora('2029-02-28 11:00:00');
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(jsonb_array_length(pg_temp.marcas('fim_de_mes')), 1, 'P1: antes de completar os 6 meses, o código fica');
select pg_temp.agora('2029-02-28 13:00:00');
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(pg_temp.marcas('fim_de_mes'), null, 'P2: completados os 6 meses, o código sai');
select is(jsonb_array_length(pg_temp.marcas('reanalise')), 1, 'P3: a contestação em análise segura depois dos 6 meses');
-- A contestação termina com nova decisão.
update privado.contestacao_da_retirada set respondida_em = privado.agora(), respondida_por = pg_temp.id(3) where escondido_id = pg_temp.id(301);
update privado.conteudo_escondido set decidido_em = privado.agora() where id = pg_temp.id(301);
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(jsonb_array_length(pg_temp.marcas('reanalise')), 1, 'P4: a nova decisão recomeça o prazo');
select pg_temp.agora('2029-08-29 12:00:00');
select privado.limpar_impressoes_do_perfil() \g /dev/null
select is(pg_temp.marcas('reanalise'), null, 'P5: 6 meses depois dela, o código sai');

-- ── Q. O calendário do prazo ─────────────────────────────────────────────────
-- Decidida em 01/03 à 01h em UTC, que em São Paulo ainda é 28/02: o prazo não depende do fuso da sessão.
select pg_temp.denuncia('fuso', 43, 11);
update public.ocorrencia set resolvido_em = '2027-03-01 01:00:00+00', resultado = 'Encerrada no teste' where id = pg_temp.oc('fuso');
create function pg_temp.vencida(fuso text, em text) returns boolean language plpgsql as $$
begin
  perform set_config('timezone', fuso, true);
  perform pg_temp.agora(em);
  return pg_temp.oc('fuso') in (select privado.impressoes_do_perfil_vencidas());
end $$;
select is(array[pg_temp.vencida('UTC', '2027-08-29 00:59:00'), pg_temp.vencida('America/Sao_Paulo', '2027-08-29 00:59:00')],
          array[false, false], 'Q1: um minuto antes, o código fica nos dois fusos');
select is(array[pg_temp.vencida('UTC', '2027-08-29 01:00:00'), pg_temp.vencida('America/Sao_Paulo', '2027-08-29 01:00:00')],
          array[true, true], 'Q2: no prazo, vence nos dois fusos');
set local timezone = 'UTC';

select throws_ok(
  $$ insert into privado.copia_do_perfil_incompleta (ordem_id, situacao) values (gen_random_uuid(), 'outra') $$,
  '23514', 'new row for relation "copia_do_perfil_incompleta" violates check constraint "copia_do_perfil_incompleta_situacao_check"',
  'O1: o aviso guardado é um dos dois conhecidos');

-- ── N. Quem lê o código ──────────────────────────────────────────────────────
-- A linha traz o sal junto: nenhuma outra função, comando ou relatório a lê.
select is((select string_agg(p.proname, ' ' order by p.proname) from pg_proc p
            where p.pronamespace in ('privado'::regnamespace, 'public'::regnamespace) and p.prosrc ~ 'privado\.impressao_do_perfil([^s]|$)'),
          'anotar_impressao_do_perfil comparacao_com_a_denuncia guardar_perfil_na_ordem impressoes_do_perfil_vencidas limpar_impressoes_do_perfil travar_ordens_para_apagar trechos_do_escondido',
          'N1: só quem anota, confere, compara, copia e apaga lê o código');

select * from finish();
rollback;
