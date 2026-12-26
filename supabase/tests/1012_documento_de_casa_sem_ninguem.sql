-- 1012_documento_de_casa_sem_ninguem.sql
--
-- O documento de estabelecimento sem ninguém na equipe passa para um cadastro novo (20261225300000).
-- Só a família reservada de noves, que não passa na validação e por isso não é de ninguém.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
-- Fora dos primeiros minutos da hora, para a janela do limite não se confundir com a hora cheia.
select set_config('frila.agora', '2027-02-10 12:35:00+00', true);
select plan(160);

insert into privado.documento_de_teste (documento) values ('99999999999900'), ('99999999999901'), ('99999999999902'), ('99999999999');

create function pg_temp.id(n integer) returns uuid language sql immutable as
  $$ select ('e1012000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated',
       'casa1012-' || n || '@example.test', now(), '{"provider":"email"}', '{}', now(), now(), false, false
  from generate_series(1, 80) n;
-- 1 a 69: contratantes. 70 a 75: profissionais. 80: a equipe Frila.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_aceite_em, termos_versao)
select pg_temp.id(n), (case when n between 70 and 75 then 'profissional' else 'contratante' end)::public.perfil_conta,
       'Pessoa Inventada ' || n, 'casa1012-' || n || '@example.test', '1990-01-01', now(), '2026-12-16'
  from generate_series(1, 80) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(n + 100), pg_temp.id(n), extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography
  from generate_series(70, 75) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(80));

-- A chamada como o app: {status, corpo}, da recusa por exceção e da que responde por response.status.
create function pg_temp.chama(n integer, comando text, rota text default '') returns jsonb language plpgsql as $$
declare r jsonb; msg text; det text;
begin
  perform set_config('response.status', '', true);
  perform set_config('request.path', rota, true);
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pg_temp.id(n)::text, true);
  begin
    set local role authenticated;
    execute comando into r;
    reset role;
    return jsonb_build_object('status', coalesce(nullif(current_setting('response.status', true), ''), '200')::int, 'corpo', r);
  exception when others then
    get stacked diagnostics msg = message_text, det = pg_exception_detail;
    reset role;
    if msg !~ '^\s*\{' then return jsonb_build_object('status', sqlstate, 'corpo', msg); end if;
    return jsonb_build_object('status', (det::jsonb ->> 'status')::int, 'corpo', msg::jsonb);
  end;
end $$;
create function pg_temp.cadastro(n integer, doc text) returns jsonb language sql as
  $$ select pg_temp.chama(n, format('select public.cadastrar_estabelecimento(%L, %L, ''food_service'', ''Endereço inventado'', ''{"latitude":-15.78,"longitude":-47.88}'')',
                                    'Casa de ' || n, doc)) $$;
create function pg_temp.status(n integer, doc text) returns integer language sql as
  $$ select (pg_temp.cadastro(n, doc) ->> 'status')::int $$;
-- A recusa inteira, como o app a lê. É a mesma por qualquer motivo.
create function pg_temp.recusa() returns jsonb language sql as
  $$ select '{"status":409,"corpo":{"code":"documento_ja_cadastrado","message":"documento_ja_cadastrado","details":null,"hint":null}}'::jsonb $$;
create function pg_temp.casa(doc text) returns uuid language sql as $$ select id from public.estabelecimento where documento = doc $$;
create function pg_temp.casa_de(n integer) returns uuid language sql as
  $$ select id from public.estabelecimento where nome = 'Casa de ' || n $$;
create function pg_temp.sair(n integer) returns void language sql as $$ select privado.excluir_conta(pg_temp.id(n)); $$;
create function pg_temp.suspender(n integer) returns void language sql as
  $$ select privado.operacao_suspender_conta(pg_temp.id(n), 'Motivo sintético do teste', pg_temp.id(80)); $$;
create function pg_temp.avancar(quanto interval) returns void language sql as
  $$ select set_config('frila.agora', (privado.agora() + quanto)::text, true); $$;
-- Devolve o número ao teste seguinte sem inventar outro: o estabelecimento passa ao estado de quem já o soltou.
create function pg_temp.zerar(doc text) returns void language sql as $$
  delete from privado.trava_de_documento;
  update public.estabelecimento
     set documento = null, documento_liberado_em = privado.agora(), documento_liberado_tipo = case when length(doc) = 11 then 'cpf' else 'cnpj' end,
         sem_membros_em = coalesce(sem_membros_em, privado.agora())
   where documento = doc;
$$;
-- Quantas linhas cada tabela ganhou, mudou ou perdeu nesta transação.
create function pg_temp.escritas() returns table (tabela text, total bigint) language sql as $$
  select schemaname || '.' || relname, n_tup_ins + n_tup_upd + n_tup_del from pg_stat_xact_user_tables
$$;
create function pg_temp.escreve(n integer, doc text) returns text language plpgsql as $$
declare v_st integer; r text;
begin
  create temp table antes_1012 on commit drop as select * from pg_temp.escritas();
  v_st := pg_temp.status(n, doc);
  select v_st || ' ' || coalesce(string_agg(d.tabela || '+' || (d.total - coalesce(a.total, 0)), ',' order by d.tabela), '') into r
    from pg_temp.escritas() d left join antes_1012 a using (tabela)
   where d.total <> coalesce(a.total, 0) and d.tabela !~ '^pg_temp';
  drop table antes_1012;
  return r;
end $$;

-- ── A. Permissões e restrições ───────────────────────────────────────────────
select is_empty(
  $$ select t || ' ' || r from unnest(array['privado.casa_saida', 'privado.casa_conferida', 'privado.trava_de_documento',
                                            'privado.documento_retirado', 'privado.recusa_de_cadastro',
                                            'privado.casa_com_saida', 'privado.troca_de_documento']) t,
          unnest(array['anon', 'authenticated']) r
      where has_table_privilege(r, t, 'select') or has_table_privilege(r, t, 'insert') or has_table_privilege(r, t, 'update')
         or has_table_privilege(r, t, 'delete') $$,
  'A1 o app não lê nem escreve nas tabelas novas');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'privado' and c.relname in ('casa_saida', 'casa_conferida', 'trava_de_documento', 'documento_retirado', 'recusa_de_cadastro', 'casa_com_saida', 'troca_de_documento')
              and c.relrowsecurity), 7, 'A2 todas com RLS');
create temp table novas as select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'privado' and p.proname in ('registrar_saida_da_casa', 'marcar_suspensao_na_saida', 'casa_com_denuncia_aberta', 'casa_travada',
    'casa_pode_soltar_documento', 'soltar_documento', 'documento_travado', 'preparar_cadastro_de_casa', 'recusar_cadastro_de_casa',
    'guardar_trava_de_documento', 'limpar_documentos_de_casa', 'casas_sem_ninguem', 'exigir_operacao_na_casa', 'registrar_operacao_na_casa',
    'operacao_conferir_casa', 'operacao_marcar_suspensao_na_casa', 'operacao_desfazer_troca_de_documento',
    'registrar_troca_de_documento', 'trava_vence_em');
select is((select count(*)::int from novas), 19, 'A3 as 19 funções novas');
select is_empty($$ select proname from novas, unnest(array['anon', 'authenticated']) r where has_function_privilege(r, oid, 'execute') $$,
  'A4 o app não executa nenhuma');
select set_eq($$ select proname::text from novas where has_function_privilege('service_role', oid, 'execute') $$,
  array['limpar_documentos_de_casa', 'casas_sem_ninguem', 'operacao_conferir_casa', 'operacao_marcar_suspensao_na_casa',
        'operacao_desfazer_troca_de_documento'],
  'A5 o serviço só executa a rotina e as operações da equipe');

-- ── B. Sem CPF nem chave ainda: a troca com CNPJ ─────────────────────────────
select is(pg_temp.status(1, '99999999999900'), 200, 'B1 o primeiro cadastro');
create temp table casa_b as select pg_temp.casa('99999999999900') as id;
select is(pg_temp.escreve(2, '99999999999900'), '409 privado.recusa_de_cadastro+1',
  'B2 com gente na equipe: 409, e só a contagem é gravada');
select is(pg_temp.cadastro(2, '99999999999900'), pg_temp.recusa(), 'B3 o corpo é o de sempre');
-- O tempo se mede do mesmo marco que o piso usa: o início do comando.
create function pg_temp.demora(n integer, doc text) returns double precision language plpgsql as $$
begin
  perform pg_temp.status(n, doc);
  return extract(epoch from clock_timestamp() - statement_timestamp()) * 1000;
end $$;
select ok(pg_temp.demora(2, '99999999999900') >= 50, 'B3a a recusa completa o mesmo tempo mínimo, qualquer que seja o motivo');
select is(pg_temp.cadastro(1, '99999999999900') -> 'corpo' ->> 'id', (select id::text from casa_b), 'B4 repetir o próprio cadastro devolve a mesma casa');
select is((select count(*)::int from privado.recusa_de_cadastro where usuario_id = pg_temp.id(1)), 0, 'B5 e não conta como recusa');
-- Alguém saiu, mas a equipe continua: a marca de saída não basta.
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(40), id, 'administrador' from casa_b;
delete from public.membro_estabelecimento where usuario_id = pg_temp.id(40);
select is(pg_temp.status(41, '99999999999900'), 409, 'B5a quem saiu não solta o número de quem ficou');
insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em)
select id, 'casa1012-9@example.test', 'operador', pg_temp.id(1), 'h1012b', privado.agora() + interval '7 days' from casa_b;
select pg_temp.sair(1);
select ok(exists (select 1 from privado.casa_saida where estabelecimento_id = (select id from casa_b) and usuario_id = pg_temp.id(1)), 'B6 a exclusão grava quem saiu');
select is((select suspensa_em from privado.casa_saida where estabelecimento_id = (select id from casa_b) and usuario_id = pg_temp.id(1)), null, 'B7 sem suspensão, sem marca');
-- Um convite que tivesse sobrado vivo morre na troca.
update privado.convite_membro set expira_em = privado.agora() + interval '7 days' where token_hash = 'h1012b';
select is(pg_temp.status(2, '99999999999900'), 200, 'B8 sem ninguém na equipe, o cadastro novo passa');
select isnt(pg_temp.casa('99999999999900'), (select id from casa_b), 'B9 é uma casa nova');
select ok((select e.documento is null and e.documento_liberado_tipo = 'cnpj' and e.documento_liberado_em = privado.agora()
                  and e.nome = 'Casa de 1' and e.anonimizado_em is null and e.ponto is not null
             from public.estabelecimento e join casa_b b on b.id = e.id), 'B10 a antiga fica sem o número, e o resto dela não muda');
select is((select string_agg(m.usuario_id::text, ',') from public.membro_estabelecimento m where m.estabelecimento_id = pg_temp.casa('99999999999900')),
  pg_temp.id(2)::text, 'B11 a nova só tem quem cadastrou');
select is((select count(*)::int from privado.convite_membro where estabelecimento_id = (select id from casa_b)), 0, 'B12 o convite da antiga sai');
select is((select count(*)::int from privado.documento_retirado where estabelecimento_id = (select id from casa_b)), 0,
  'B13 sem turno feito, o CNPJ não fica registrado');

-- ── C. CNPJ com turno feito ──────────────────────────────────────────────────
insert into public.vaga (id, estabelecimento_id, funcao_id, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, modo,
                         chave_cliente, local, ponto, regiao_administrativa, inicio_em, fim_em, valor_centavos, responsavel_local, estado, publicado_por)
select pg_temp.id(300), pg_temp.casa('99999999999900'), (select id from public.funcao limit 1), 1, false, false, false, 'urgencia', pg_temp.id(301),
       'Endereço inventado', extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, 'Plano Piloto',
       privado.agora() - interval '3 days', privado.agora() - interval '3 days' + interval '6 hours', 20000, 'Responsável', 'encerrada', pg_temp.id(2);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(302), pg_temp.id(300), privado.agora() - interval '3 days', privado.agora() - interval '3 days' + interval '6 hours',
        'cumprida', pg_temp.id(170), privado.agora() - interval '4 days');
insert into public.turno (id, posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, verificacao, valor_acordado_centavos)
values (pg_temp.id(303), pg_temp.id(302), privado.agora() - interval '3 days', 'geolocalizado', 15, 'verificado', 20000);
create temp table casa_c as select pg_temp.casa('99999999999900') as id;
select pg_temp.sair(2);
select is(pg_temp.status(3, '99999999999900'), 200, 'C1 a troca com turno feito');
select results_eq(
  $$ select documento, apagar_em from privado.documento_retirado where estabelecimento_id = (select id from casa_c) $$,
  $$ values ('99999999999900'::text, ((privado.agora() - interval '3 days' + interval '6 hours' + interval '5 years') at time zone 'America/Sao_Paulo')::date) $$,
  'C2 o CNPJ fica num registro fechado, 5 anos a contar do fim do último turno');
select ok((select mostra_endereco from public.vaga where id = pg_temp.id(300)), 'C3 o endereço dos turnos da antiga continua como o de CNPJ');
select ok(privado.casa_mostra_endereco((select id from casa_c)), 'C4 e a casa antiga continua contando como CNPJ');
select is((select estado from public.posicao where id = pg_temp.id(302))::text, 'cumprida', 'C5 o turno fica na antiga');
select throws_ok(
  $$ insert into privado.documento_retirado (estabelecimento_id, documento, retirado_em, apagar_em)
     values (pg_temp.casa('99999999999900'), '99999999999', privado.agora(), '2030-01-01') $$,
  '23514', null, 'C6 CPF não entra no registro');
select throws_ok($$ update public.estabelecimento set documento_liberado_em = privado.agora() where documento = '99999999999900' $$,
  '23514', null, 'C7 número presente e data de saída não convivem');
select throws_ok($$ update public.estabelecimento set documento = null, documento_liberado_em = privado.agora(), sem_membros_em = privado.agora()
                    where documento = '99999999999900' $$, '23514', null, 'C8 sem o tipo, o número não sai');
select throws_ok($$ update public.estabelecimento set documento = null where documento = '99999999999900' $$,
  '23514', null, 'C9 número não some sem a data da saída');
select pg_temp.zerar('99999999999900');

-- ── D. Suspensão ─────────────────────────────────────────────────────────────
select is(pg_temp.status(4, '99999999999900'), 200, 'D0');
create temp table casa_d as select pg_temp.casa('99999999999900') as id;
select pg_temp.suspender(4);
select pg_temp.avancar('2 days');
select pg_temp.sair(4);
select is((select suspensa_em from privado.casa_saida where estabelecimento_id = (select id from casa_d)), privado.agora() - interval '2 days',
  'D1 a exclusão de conta suspensa deixa a marca na casa, com a data da suspensão');
select is(pg_temp.escreve(5, '99999999999900'), '409 privado.recusa_de_cadastro+1', 'D2 com a trava: 409, e só a contagem');
select is(pg_temp.cadastro(5, '99999999999900'), pg_temp.recusa(), 'D3 com o mesmo corpo de quem tem equipe');
select pg_temp.avancar('5 years - 3 days');
select is(pg_temp.status(6, '99999999999900'), 409, 'D4 um dia antes dos 5 anos, ainda segura');
select pg_temp.avancar('1 day 1 second');
select is(pg_temp.status(6, '99999999999900'), 200, 'D5 passados 5 anos da suspensão, sai');
select pg_temp.zerar('99999999999900');

-- Suspenso removido da equipe por outro administrador: segura enquanto a suspensão valer.
select is(pg_temp.status(7, '99999999999900'), 200, 'D6');
create temp table casa_d2 as select pg_temp.casa('99999999999900') as id;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(8), id, 'administrador' from casa_d2;
select pg_temp.suspender(8);
select is(pg_temp.chama(7, format('select public.remover_membro(%L, %L)', (select id from casa_d2), pg_temp.id(8))) ->> 'status', '200', 'D7 removido');
select is((select suspensa_em from privado.casa_saida where estabelecimento_id = (select id from casa_d2) and usuario_id = pg_temp.id(8)), null,
  'D8 a conta ainda existe: a resposta vem do estado dela');
select pg_temp.sair(7);
select is(pg_temp.status(9, '99999999999900'), 409, 'D9 suspensão em vigor de quem estava na equipe segura');
-- A contestação da própria pessoa não segura por si: quem segura é a suspensão em vigor.
select is(pg_temp.chama(8, $x$ select public.contestar_suspensao('Contestação sintética do teste, com texto suficiente.') $x$) ->> 'status', '200', 'D10');
select pg_temp.avancar('1 minute');
select privado.operacao_conferir_casa((select id from casa_d2), 'Conferência sintética', pg_temp.id(80));
select is((select count(*)::int from public.ocorrencia where tipo = 'contestacao' and autor_id = pg_temp.id(8) and resolvido_em is null), 1,
  'D11 a contestação segue aberta');
select is(pg_temp.status(9, '99999999999900'), 200, 'D12 liberada a suspensão, a contestação aberta não segura');
select pg_temp.zerar('99999999999900');

-- Reativada a conta, a suspensão deixa de segurar.
select is(pg_temp.status(28, '99999999999900'), 200, 'D12a');
create temp table casa_d4 as select pg_temp.casa('99999999999900') as id;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(29), id, 'administrador' from casa_d4;
select pg_temp.suspender(29);
select pg_temp.chama(28, format('select public.remover_membro(%L, %L)', (select id from casa_d4), pg_temp.id(29)));
select pg_temp.sair(28);
select is(pg_temp.status(30, '99999999999900'), 409, 'D12b');
select privado.reativar(pg_temp.id(29), 'Reativação sintética', pg_temp.id(80));
select is(pg_temp.status(30, '99999999999900'), 200, 'D12c sem suspensão em vigor, sai');
select pg_temp.zerar('99999999999900');

-- A equipe confere: a suspensão anterior deixa de segurar, e uma posterior volta a segurar.
select is(pg_temp.status(10, '99999999999900'), 200, 'D13');
create temp table casa_d3 as select pg_temp.casa('99999999999900') as id;
select pg_temp.suspender(10);
select pg_temp.sair(10);
select is(pg_temp.status(11, '99999999999900'), 409, 'D14');
select pg_temp.avancar('1 minute');
select is(privado.operacao_conferir_casa((select id from casa_d3), 'Conferência sintética', pg_temp.id(80)) ->> 'situacao', 'liberada', 'D15 a equipe confere');
select is(pg_temp.status(11, '99999999999900'), 200, 'D16 conferida, sai');
select pg_temp.zerar('99999999999900');

-- ── E. Denúncias ─────────────────────────────────────────────────────────────
select is(pg_temp.status(12, '99999999999900'), 200, 'E0');
create temp table casa_e as select pg_temp.casa('99999999999900') as id;
select pg_temp.sair(12);
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, criada_em)
select pg_temp.id(400), 'denuncia', id, pg_temp.id(70), 'ofensa_ou_assedio', privado.agora() from casa_e;
select is(pg_temp.status(13, '99999999999900'), 409, 'E1 denúncia aberta contra a casa segura');
select is(pg_temp.cadastro(13, '99999999999900'), pg_temp.recusa(), 'E2 com o mesmo corpo');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where id = pg_temp.id(400);
select is(pg_temp.status(13, '99999999999900'), 200, 'E3 encerrada sem suspensão, sai');
select pg_temp.zerar('99999999999900');

select is(pg_temp.status(14, '99999999999900'), 200, 'E4');
create temp table casa_e2 as select pg_temp.casa('99999999999900') as id;
select pg_temp.sair(14);
insert into public.ocorrencia (id, tipo, usuario_id, autor_id, motivo, criada_em)
values (pg_temp.id(401), 'denuncia', pg_temp.id(14), pg_temp.id(70), 'ofensa_ou_assedio', privado.agora() - interval '6 years');
-- Com o número no cadastro, a denúncia aberta segura mesmo passados 5 anos.
select is(pg_temp.status(15, '99999999999900'), 409, 'E5 denúncia aberta contra quem era da equipe segura');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where id = pg_temp.id(401);
-- A que a casa ou a equipe dela fez não segura: quem denunciou não é prejudicado.
insert into public.ocorrencia (tipo, usuario_id, autor_id, motivo, criada_em)
values ('denuncia', pg_temp.id(70), pg_temp.id(14), 'ofensa_ou_assedio', privado.agora());
select is(pg_temp.status(15, '99999999999900'), 200, 'E6 a denúncia feita por quem era da equipe não segura');
select pg_temp.zerar('99999999999900');

-- ── F. Quem já estava sem ninguém ────────────────────────────────────────────
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(500), 'Casa antiga', '99999999999901', 'food_service', 'Endereço inventado',
        extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, 'Plano Piloto');
select is(pg_temp.escreve(16, '99999999999901'), '409 privado.recusa_de_cadastro+1', 'F1 sem a marca de saída, fica presa: 409');
select is(pg_temp.cadastro(16, '99999999999901'), pg_temp.recusa(), 'F2 com o mesmo corpo');
select is((select situacao || ' ' || documento from privado.casas_sem_ninguem() where casa_id = pg_temp.id(500)), 'falta conferir CNPJ',
  'F3 a lista da equipe diz que falta conferir');
select is_empty($$ select 1 from privado.casas_sem_ninguem() t where t::text ~ '999999999' $$, 'F4 a lista nunca traz o número');
select throws_ok($$ select privado.operacao_conferir_casa(pg_temp.id(500), 'Conferência sintética', pg_temp.id(16)) $$,
  'PGRST', '{"code" : "sem_permissao", "message" : "sem_permissao", "details" : "operador_id", "hint" : null}', 'F5 só a equipe confere');
select throws_ok($$ select privado.operacao_conferir_casa(pg_temp.id(500), 'curta', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "justificativa_insuficiente", "message" : "justificativa_insuficiente", "details" : null, "hint" : null}', 'F6 com justificativa');
select throws_ok($$ select privado.operacao_conferir_casa(pg_temp.id(500), '   ', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "justificativa", "hint" : null}', 'F7');
select throws_ok($$ select privado.operacao_conferir_casa(null, 'Conferência sintética', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "casa_id", "hint" : null}', 'F8');
select throws_ok($$ select privado.operacao_conferir_casa(pg_temp.id(999), 'Conferência sintética', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "nao_encontrado", "message" : "nao_encontrado", "details" : "casa_id", "hint" : null}', 'F9 casa que não existe');
select throws_ok($$ select privado.operacao_conferir_casa(pg_temp.casa_de(3), 'Conferência sintética', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "casa_com_equipe", "message" : "casa_com_equipe", "details" : null, "hint" : null}', 'F10 casa com equipe não se confere');
select throws_ok($$ select privado.operacao_marcar_suspensao_na_casa(pg_temp.id(500), pg_temp.id(16), 'Marca sintética', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "conta_sem_suspensao", "message" : "conta_sem_suspensao", "details" : null, "hint" : null}', 'F11 marca só conta que teve suspensão');
select privado.operacao_conferir_casa(pg_temp.id(500), 'Conferência sintética', pg_temp.id(80));
select pg_temp.suspender(17);
select pg_temp.sair(17);
select is(privado.operacao_marcar_suspensao_na_casa(pg_temp.id(500), pg_temp.id(17), 'Marca sintética', pg_temp.id(80)) ->> 'situacao', 'travada',
  'F12 a suspensão marcada prende, e desfaz a conferência');
select is(pg_temp.status(18, '99999999999901'), 409, 'F13');
select ok((select conta_ja_suspensa and conferida_em is null from privado.casas_sem_ninguem() where casa_id = pg_temp.id(500)), 'F14 e a lista mostra');
select privado.operacao_conferir_casa(pg_temp.id(500), 'Conferência sintética de novo', pg_temp.id(80));
select is(pg_temp.status(18, '99999999999901'), 200, 'F15 conferida, sai');
select is((select conferida_por from privado.casa_conferida where estabelecimento_id = pg_temp.id(500)), pg_temp.id(80), 'F16 fica quem conferiu');
select ok(exists (select 1 from public.ocorrencia where tipo = 'suporte' and autor_id = pg_temp.id(80)
                   and motivo like 'Conferência do estabelecimento ' || pg_temp.id(500) || '%'), 'F17 e a linha de auditoria');
select pg_temp.zerar('99999999999901');

-- ── G. A troca indevida ──────────────────────────────────────────────────────
select is(pg_temp.status(42, '99999999999901'), 200, 'G0a');
select pg_temp.sair(42);
select is(pg_temp.status(19, '99999999999901'), 200, 'G0');
create temp table casa_g as select pg_temp.casa('99999999999901') as id;
select ok(exists (select 1 from privado.troca_de_documento where casa_nova = (select id from casa_g)), 'G0b a troca fica registrada, sem o número');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(44), id, 'administrador' from casa_g;
insert into public.vaga (id, estabelecimento_id, funcao_id, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, modo,
                         chave_cliente, local, ponto, regiao_administrativa, inicio_em, fim_em, valor_centavos, responsavel_local, estado, publicado_por)
select pg_temp.id(320), id, (select id from public.funcao limit 1), 1, false, false, false, 'urgencia', pg_temp.id(321),
       'Endereço inventado', extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, 'Plano Piloto',
       privado.agora() + interval '3 days', privado.agora() + interval '3 days 6 hours', 20000, 'Responsável', 'publicada', pg_temp.id(19)
  from casa_g;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(322), pg_temp.id(320), privado.agora() + interval '3 days', privado.agora() + interval '3 days 6 hours',
        'confirmada', pg_temp.id(172), privado.agora());
select throws_ok($$ select privado.operacao_desfazer_troca_de_documento((select id from casa_g), 'Troca sintética indevida', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "equipe_sem_suspensao", "message" : "equipe_sem_suspensao", "details" : null, "hint" : null}', 'G1 só com a equipe suspensa');
select pg_temp.suspender(19);
select pg_temp.suspender(44);
select is((select estado::text from public.vaga where id = pg_temp.id(320)), 'publicada', 'G1a com duas contas, a suspensão não cancela a vaga');
create function pg_temp.desfazer(casa uuid) returns text language plpgsql as $$
declare msg text;
begin
  perform privado.operacao_desfazer_troca_de_documento(casa, 'Troca sintética indevida', pg_temp.id(80));
  return 'feito';
exception when others then
  get stacked diagnostics msg = message_text;
  return (msg::jsonb ->> 'code') || coalesce(': ' || (msg::jsonb ->> 'details'), '');
end $$;
select is(pg_temp.desfazer((select id from casa_g)),
  'ha_vaga_ou_turno_por_acontecer: 1 vaga(s) publicada(s) ou preenchida(s) e 1 turno(s) confirmado(s), o último até '
  || to_char((privado.agora() + interval '3 days 6 hours') at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'),
  'G1b com vaga por acontecer, recusa e diz o que falta');
-- Encerrada, e não cancelada: cancelar recolheria as posições confirmadas pelo gatilho.
update public.vaga set estado = 'encerrada' where id = pg_temp.id(320);
select alike(pg_temp.desfazer((select id from casa_g)), 'ha_vaga_ou_turno_por_acontecer: 0 vaga%1 turno%', 'G1c só o turno confirmado também segura');
update public.vaga set estado = 'publicada' where id = pg_temp.id(320);
update public.posicao set estado = 'cancelada' where id = pg_temp.id(322);
select alike(pg_temp.desfazer((select id from casa_g)), 'ha_vaga_ou_turno_por_acontecer: 1 vaga%0 turno%', 'G1d só a vaga também');
update public.vaga set estado = 'encerrada' where id = pg_temp.id(320);
select is(privado.operacao_desfazer_troca_de_documento((select id from casa_g), 'Troca sintética indevida', pg_temp.id(80)) - 'casa_id',
  '{"documento":"cnpj","contas_retiradas":2}'::jsonb, 'G2 tira a equipe e o número');
select is(pg_temp.status(20, '99999999999901'), 200, 'G3 o dono cadastra');
select throws_ok($$ select privado.operacao_desfazer_troca_de_documento((select id from casa_g), 'Troca sintética indevida', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "casa_sem_documento", "message" : "casa_sem_documento", "details" : null, "hint" : null}', 'G4 repetir é recusado');
select throws_ok($$ select privado.operacao_desfazer_troca_de_documento(pg_temp.id(500), 'Troca sintética indevida', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "casa_sem_documento", "message" : "casa_sem_documento", "details" : null, "hint" : null}', 'G5');

select throws_ok($$ select privado.operacao_marcar_suspensao_na_casa(pg_temp.casa_de(20), pg_temp.id(19), 'Marca sintética', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "casa_com_equipe", "message" : "casa_com_equipe", "details" : null, "hint" : null}', 'G6 marca só em casa sem equipe');
select is_empty($$ select 1 from privado.casas_sem_ninguem() t join public.membro_estabelecimento m on m.estabelecimento_id = t.casa_id $$,
  'G7 a lista não traz quem tem equipe');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(501), 'Casa vazia com número', '99999999999902', 'food_service', 'Endereço inventado',
        extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, 'Plano Piloto');
select throws_ok($$ select privado.operacao_desfazer_troca_de_documento(pg_temp.id(501), 'Troca sintética indevida', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "casa_sem_equipe", "message" : "casa_sem_equipe", "details" : null, "hint" : null}', 'G8 desfazer é para quem tem equipe');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(80), pg_temp.id(501), 'administrador');
delete from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(501);
select throws_ok($$ select privado.operacao_conferir_casa(pg_temp.id(501), 'Conferência sintética', pg_temp.id(80)) $$,
  'PGRST', '{"code" : "sem_permissao", "message" : "sem_permissao", "details" : "operador_id", "hint" : null}', 'G9 quem foi da equipe não opera sobre a casa');
delete from public.estabelecimento where id = pg_temp.id(501);
-- Sem marca de saída, a conferência sozinha basta.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(503), 'Casa antiga só conferida', '99999999999902', 'food_service', 'Endereço inventado',
        extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, 'Plano Piloto');
select privado.operacao_conferir_casa(pg_temp.id(503), 'Conferência sintética', pg_temp.id(80));
select is(pg_temp.status(36, '99999999999902'), 200, 'G9a conferida, sem marca de saída, sai');
select pg_temp.zerar('99999999999902');

-- Um cadastro comum não se desfaz por este caminho.
select is(pg_temp.status(43, '99999999999902'), 200, 'G9b');
select is(pg_temp.desfazer(pg_temp.casa('99999999999902')), 'sem_troca', 'G9c sem troca, não há o que desfazer');
select pg_temp.zerar('99999999999902');

-- ── K. O que um caso prende vai para a guarda antes de o número sair ──────────
-- A denúncia que a própria casa fez não segura o número, mas é um caso em apuração sobre ela.
select is(pg_temp.status(45, '99999999999'), 200, 'K0');
create temp table casa_k as select pg_temp.casa('99999999999') as id;
insert into public.vaga (id, estabelecimento_id, funcao_id, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, modo,
                         chave_cliente, local, ponto, regiao_administrativa, inicio_em, fim_em, valor_centavos, responsavel_local, estado, publicado_por)
select pg_temp.id(330), id, (select id from public.funcao limit 1), 1, false, false, false, 'urgencia', pg_temp.id(331),
       'Endereço inventado', extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, 'Plano Piloto',
       privado.agora() - interval '3 days', privado.agora() - interval '3 days' + interval '6 hours', 20000, 'Responsável', 'encerrada', pg_temp.id(45)
  from casa_k;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(332), pg_temp.id(330), privado.agora() - interval '3 days', privado.agora() - interval '3 days' + interval '6 hours',
        'cumprida', pg_temp.id(173), privado.agora() - interval '4 days');
insert into public.turno (id, posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, verificacao, valor_acordado_centavos)
values (pg_temp.id(333), pg_temp.id(332), privado.agora() - interval '3 days', 'geolocalizado', 15, 'verificado', 20000);
insert into public.ocorrencia (tipo, turno_id, usuario_id, autor_id, motivo, criada_em)
values ('denuncia', pg_temp.id(333), pg_temp.id(73), pg_temp.id(45), 'ofensa_ou_assedio', privado.agora());
-- Um convite vencido há 20 dias, que a limpeza diária apagaria antes dos 15 dias da casa.
insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em)
select id, 'convite1012-k@example.test', 'operador', pg_temp.id(45), 'h1012k', privado.agora() - interval '20 days' from casa_k;
select pg_temp.sair(45);
select is(pg_temp.status(46, '99999999999'), 200, 'K1 a denúncia que a casa fez não segura');
select is((select dados ->> 'documento' from privado.guarda_da_apuracao where origem = 'estabelecimento' and origem_id = (select id from casa_k)),
  '99999999999', 'K2 o número vai para a guarda antes de sair do cadastro');
select ok(exists (select 1 from privado.guarda_da_apuracao where origem = 'convite' and dados ->> 'email' = 'convite1012-k@example.test'),
  'K3 e o convite da casa do caso também');
select is((select count(*)::int from privado.convite_membro where estabelecimento_id = (select id from casa_k)), 0, 'K4 o convite sai do cadastro');
select pg_temp.zerar('99999999999');

-- Suspensão antiga de conta que voltou a ficar ativa: nem a casa nem o CPF guardado ficam presos por ela.
select is(pg_temp.status(55, '99999999999'), 200, 'K5');
create temp table casa_k5 as select pg_temp.casa('99999999999') as id;
select pg_temp.sair(55);
select pg_temp.suspender(56);
select privado.reativar(pg_temp.id(56), 'Reativação sintética', pg_temp.id(80));
select privado.operacao_marcar_suspensao_na_casa((select id from casa_k5), pg_temp.id(56), 'Marca sintética', pg_temp.id(80));
select ok(privado.trava_vence_em((select id from casa_k5)) is null, 'K6 conta reativada não dá prazo à trava');
select pg_temp.zerar('99999999999');

-- Turno sem check-in não é turno feito.
select is(pg_temp.status(31, '99999999999902'), 200, 'G10');
insert into public.vaga (id, estabelecimento_id, funcao_id, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, modo,
                         chave_cliente, local, ponto, regiao_administrativa, inicio_em, fim_em, valor_centavos, responsavel_local, estado, publicado_por)
select pg_temp.id(310), pg_temp.casa('99999999999902'), (select id from public.funcao limit 1), 1, false, false, false, 'urgencia', pg_temp.id(311),
       'Endereço inventado', extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, 'Plano Piloto',
       privado.agora() - interval '3 days', privado.agora() - interval '3 days' + interval '6 hours', 20000, 'Responsável', 'encerrada', pg_temp.id(31);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(312), pg_temp.id(310), privado.agora() - interval '3 days', privado.agora() - interval '3 days' + interval '6 hours',
        'cancelada', pg_temp.id(171), privado.agora() - interval '4 days');
insert into public.turno (id, posicao_id, valor_acordado_centavos) values (pg_temp.id(313), pg_temp.id(312), 20000);
create temp table casa_g10 as select pg_temp.casa('99999999999902') as id;
select pg_temp.sair(31);
select is(pg_temp.status(32, '99999999999902'), 200, 'G11');
select is((select count(*)::int from privado.documento_retirado where estabelecimento_id = (select id from casa_g10)), 0,
  'G12 turno sem check-in não deixa registro');
select pg_temp.zerar('99999999999902');
-- A lista não mostra quem já não tem o que passar.
select is((select count(*)::int from privado.casas_sem_ninguem() where casa_id = (select id from casa_g10)), 0, 'G13 sem número e sem trava, sai da lista');

-- ── H. O limite ──────────────────────────────────────────────────────────────
select is(pg_temp.status(21, '99999999999902'), 200, 'H0');
select pg_temp.status(22, '99999999999901') from generate_series(1, 4);
select is(pg_temp.status(22, '99999999999901'), 409, 'H1 a 5ª recusa da hora ainda é 409');
select is(pg_temp.cadastro(22, '99999999999901'), '{"status":429,"corpo":{"code":"limite_excedido","message":"limite_excedido","details":null,"hint":null}}'::jsonb,
  'H2 a 6ª é 429, no formato dos outros');
select is(pg_temp.status(22, '99999999999900'), 429, 'H3 também com um número livre');
select pg_temp.status(21, '99999999999901') from generate_series(1, 6);
select is(pg_temp.status(21, '99999999999902'), 200, 'H4 acima do limite, repetir o cadastro da própria casa continua 200');
select pg_temp.avancar('1 hour 1 second');
select is(pg_temp.status(22, '99999999999901'), 409, 'H5 passada a hora, volta a responder');
select is(pg_temp.chama(23, $x$ select public.cadastrar_estabelecimento('X', '99999999999901', 'food_service', 'Y', '{"latitude":-15.78,"longitude":-47.88}') $x$,
                        '/rpc/outra_rota') ->> 'status', '422', 'H6 fora da própria rota, recusa: um filtro não desfaz a contagem');
select is(pg_temp.chama(23, $x$ select public.cadastrar_estabelecimento('X', '99999999999901', 'food_service', 'Y', '{"latitude":-15.78,"longitude":-47.88}') $x$,
                        '/rpc/cadastrar_estabelecimento') ->> 'status', '409', 'H7 na rota dela, responde');

-- ── I. A limpeza dos 15 dias e o CPF ─────────────────────────────────────────
select is(pg_temp.status(24, '99999999999'), 200, 'I0');
create temp table casa_i as select pg_temp.casa('99999999999') as id;
select pg_temp.suspender(24);
select pg_temp.sair(24);
select pg_temp.avancar('15 days 1 second');
select privado.limpar_casas_pf_sem_membros(15);
select ok((select anonimizado_em is null and documento is not null from public.estabelecimento where id = (select id from casa_i)),
  'I1 sem a chave do Vault, a casa com trava não é anonimizada: fica para o dia seguinte');
select vault.create_secret('chave-inventada-1012', 'documento_pepper');
select privado.limpar_casas_pf_sem_membros(15);
select ok((select anonimizado_em is not null and documento is null from public.estabelecimento where id = (select id from casa_i)),
  'I2 com a chave, anonimiza');
select ok(exists (select 1 from privado.trava_de_documento where estabelecimento_id = (select id from casa_i))
          and privado.trava_vence_em((select id from casa_i))
              = (select suspensa_em + interval '5 years' from privado.casa_saida where estabelecimento_id = (select id from casa_i)),
  'I3 fica só o CPF embaralhado, por 5 anos da suspensão');
select is(pg_temp.cadastro(25, '99999999999'), pg_temp.recusa(), 'I4 o mesmo 409 pelo CPF embaralhado');
select privado.operacao_conferir_casa((select id from casa_i), 'Conferência sintética', pg_temp.id(80));
select is(pg_temp.status(25, '99999999999'), 200, 'I5 conferida, sai');
select pg_temp.zerar('99999999999');

select is(pg_temp.status(26, '99999999999'), 200, 'I6');
create temp table casa_i2 as select pg_temp.casa('99999999999') as id;
select pg_temp.sair(26);
select is(pg_temp.status(27, '99999999999'), 200, 'I7 sem trava, o CPF sai antes dos 15 dias');
select pg_temp.zerar('99999999999');
select pg_temp.avancar('15 days 1 second');
select privado.limpar_casas_pf_sem_membros(15);
select ok((select anonimizado_em is not null and documento_liberado_tipo = 'cpf' and endereco = '[removido por exclusão de conta]'
             from public.estabelecimento where id = (select id from casa_i2)), 'I8 e a antiga é anonimizada no prazo');
select is((select count(*)::int from privado.trava_de_documento where estabelecimento_id = (select id from casa_i2)), 0, 'I9 sem trava guardada');

select pg_temp.zerar('99999999999');
select is(pg_temp.status(33, '99999999999'), 200, 'I10');
create temp table casa_i3 as select pg_temp.casa('99999999999') as id;
select pg_temp.sair(33);
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, criada_em)
select pg_temp.id(402), 'denuncia', id, pg_temp.id(70), 'ofensa_ou_assedio', privado.agora() from casa_i3;
create temp table quando_i3 as select privado.agora() as t;
select pg_temp.avancar('15 days 1 second');
select privado.limpar_casas_pf_sem_membros(15);
select is(privado.trava_vence_em((select id from casa_i3)),
  (select t + interval '5 years' from quando_i3), 'I11 com denúncia aberta, o CPF embaralhado fica por até 5 anos da denúncia');
select is(pg_temp.status(34, '99999999999'), 409, 'I12');
insert into privado.documento_retirado values (pg_temp.id(500), '99999999999900', privado.agora(), (privado.agora() + interval '1 year')::date);
select privado.limpar_documentos_de_casa();
select is((select count(*)::int from privado.trava_de_documento where estabelecimento_id = (select id from casa_i3)), 1,
  'I13 a rotina não tira a trava em vigor');
select ok(exists (select 1 from privado.documento_retirado where estabelecimento_id = pg_temp.id(500))
          and exists (select 1 from privado.recusa_de_cadastro where usuario_id = pg_temp.id(34)),
  'I14 nem o registro que não venceu, nem a recusa de hoje');
select pg_temp.avancar('5 years');
select is(pg_temp.status(35, '99999999999'), 200, 'I15 vencido o prazo, o CPF passa, mesmo com a denúncia aberta');

-- ── L. Suspensão vigente não vence ─────────────────────────────────────────
select pg_temp.zerar('99999999999');
select is(pg_temp.status(47, '99999999999'), 200, 'L0');
create temp table casa_l as select pg_temp.casa('99999999999') as id;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(48), id, 'administrador' from casa_l;
select pg_temp.chama(47, format('select public.remover_membro(%L, %L)', (select id from casa_l), pg_temp.id(48)));
select pg_temp.suspender(47);
select pg_temp.sair(47);
insert into public.ocorrencia (tipo, estabelecimento_id, autor_id, motivo, criada_em)
select 'denuncia', id, pg_temp.id(70), 'ofensa_ou_assedio', privado.agora() from casa_l;
select pg_temp.avancar('15 days 1 second');
select privado.limpar_casas_pf_sem_membros(15);
-- Quem saiu é suspenso depois de a trava estar guardada: o prazo é refeito.
select pg_temp.suspender(48);
select pg_temp.avancar('6 years');
select is(pg_temp.status(49, '99999999999'), 409, 'L1 com alguém da equipe suspenso, o CPF não se solta pelo prazo dos outros');
select privado.limpar_documentos_de_casa();
select is((select count(*)::int from privado.trava_de_documento where estabelecimento_id = (select id from casa_l)), 1,
  'L2 e a rotina não tira a trava');
select privado.reativar(pg_temp.id(48), 'Reativação sintética', pg_temp.id(80));
select is(pg_temp.status(49, '99999999999'), 200, 'L3 acabada a suspensão e passados os prazos, sai');

-- ── M. A marca de quem saiu não fica para sempre ─────────────────────────────
select is(pg_temp.status(51, '99999999999900'), 200, 'M0');
create temp table casa_m as select pg_temp.casa('99999999999900') as id;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.id(n), id, 'administrador' from casa_m, (values (52), (53)) v(n);
select pg_temp.suspender(52);
select pg_temp.chama(51, format('select public.remover_membro(%L, %L)', (select id from casa_m), pg_temp.id(52)));
select pg_temp.chama(51, format('select public.remover_membro(%L, %L)', (select id from casa_m), pg_temp.id(53)));
select pg_temp.sair(51);
create function pg_temp.saidas(casa uuid) returns text language sql as
  $$ select coalesce(string_agg(right(usuario_id::text, 2), ',' order by usuario_id), '') from privado.casa_saida where estabelecimento_id = casa $$;
select privado.limpar_documentos_de_casa();
select is(pg_temp.saidas((select id from casa_m)), '52,53',
  'M1 sai na hora a de conta excluída sem suspensão; fica a de suspenso e a de quem saiu há pouco');
select pg_temp.avancar('5 years 1 day');
select privado.limpar_documentos_de_casa();
select is(pg_temp.saidas((select id from casa_m)), '52', 'M2 em 5 anos sai a de conta ativa; a suspensão vigente segura a dela');
select privado.reativar(pg_temp.id(52), 'Reativação sintética', pg_temp.id(80));
select privado.limpar_documentos_de_casa();
select is(pg_temp.saidas((select id from casa_m)), '', 'M3 reativada há muito fora da equipe, a linha sai');
select is(pg_temp.status(54, '99999999999900'), 200, 'M4 sem as linhas, a casa continua podendo soltar o número');

-- ── N. Uma fonte só ──────────────────────────────────────────────────────────
select pg_temp.zerar('99999999999');
select pg_temp.zerar('99999999999900');
select pg_temp.zerar('99999999999901');
select pg_temp.zerar('99999999999902');
select is(pg_temp.status(57, '99999999999'), 200, 'N0');
create temp table casa_n as select pg_temp.casa('99999999999') as id;
select pg_temp.sair(57);
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, criada_em)
select pg_temp.id(403), 'denuncia', id, pg_temp.id(70), 'ofensa_ou_assedio', privado.agora() - interval '6 years' from casa_n;
select ok(privado.casa_travada(id) and privado.trava_vence_em(id) = 'infinity' and privado.trava_vence_em(id, true) <= privado.agora(),
  'N1 com o número no cadastro, a denúncia aberta segura sem teto; o embaralhado já teria vencido') from casa_n;
select is(pg_temp.status(58, '99999999999'), 409, 'N2');
select pg_temp.avancar('15 days 1 second');
select privado.limpar_casas_pf_sem_membros(15);
select ok(not exists (select 1 from privado.trava_de_documento t where t.estabelecimento_id = casa_n.id) and not privado.casa_travada(id),
  'N3 sem o número no cadastro, passado o teto, sai sem trava e a casa não consta travada') from casa_n;
select is(pg_temp.status(58, '99999999999'), 200, 'N4');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where id = pg_temp.id(403);

-- ── Uma data que não anda ────────────────────────────────────────────────────
select is(pg_temp.status(59, '99999999999900'), 200, 'N5');
create temp table casa_n2 as select pg_temp.casa('99999999999900') as id;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(60), id, 'administrador' from casa_n2;
select pg_temp.chama(59, format('select public.remover_membro(%L, %L)', (select id from casa_n2), pg_temp.id(60)));
update public.usuario set estado = 'suspensa' where id = pg_temp.id(60);
select pg_temp.sair(59);
select is(pg_temp.status(61, '99999999999900'), 409, 'N6 conta suspensa sem registro de suspensão segura');
select is(privado.operacao_conferir_casa((select id from casa_n2), 'Conferência sintética', pg_temp.id(80)) ->> 'situacao', 'liberada', 'N7');
select pg_temp.avancar('1 minute');
select is(pg_temp.status(61, '99999999999900'), 200, 'N8 conferida depois, continua liberada');

-- ── A cópia que falha não aparece para quem cadastra ─────────────────────────
select is(pg_temp.status(62, '99999999999901'), 200, 'N9');
create temp table casa_n3 as select pg_temp.casa('99999999999901') as id;
insert into public.vaga (id, estabelecimento_id, funcao_id, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, modo,
                         chave_cliente, local, ponto, regiao_administrativa, inicio_em, fim_em, valor_centavos, responsavel_local, estado, publicado_por)
select pg_temp.id(340), id, (select id from public.funcao limit 1), 1, false, false, false, 'urgencia', pg_temp.id(341),
       'Endereço inventado', extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, 'Plano Piloto',
       privado.agora() - interval '3 days', privado.agora() - interval '3 days' + interval '6 hours', 20000, 'Responsável', 'encerrada', pg_temp.id(62)
  from casa_n3;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(342), pg_temp.id(340), privado.agora() - interval '3 days', privado.agora() - interval '3 days' + interval '6 hours',
        'cumprida', pg_temp.id(174), privado.agora() - interval '4 days');
insert into public.turno (id, posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, verificacao, valor_acordado_centavos)
values (pg_temp.id(343), pg_temp.id(342), privado.agora() - interval '3 days', 'geolocalizado', 15, 'verificado', 20000);
insert into public.ocorrencia (tipo, turno_id, usuario_id, autor_id, motivo, criada_em)
values ('denuncia', pg_temp.id(343), pg_temp.id(74), pg_temp.id(62), 'ofensa_ou_assedio', privado.agora());
select pg_temp.sair(62);
create function privado.quebra_1012() returns trigger language plpgsql as $$ begin raise exception 'texto interno da guarda'; end $$;
create trigger quebra_1012 before insert on privado.guarda_da_apuracao for each row execute function privado.quebra_1012();
select is(pg_temp.cadastro(63, '99999999999901'), pg_temp.recusa(), 'N10 é a recusa de sempre, sem texto interno');
select ok(e.documento = '99999999999901' and e.documento_liberado_em is null, 'N11 nada de soltar fica') from public.estabelecimento e join casa_n3 c on c.id = e.id;
select is((select count(*)::int from privado.troca_de_documento where casa_antiga = (select id from casa_n3)), 0, 'N11a nem a ligação da troca');
select is((select count(*)::int from privado.falha_execucao where origem = 'cadastrar_estabelecimento' and codigo = 'documento_nao_solto'
             and detalhes = '{"sqlstate":"P0001"}'::jsonb), 1, 'N11b a falha fica registrada, só com o código do erro');
drop trigger quebra_1012 on privado.guarda_da_apuracao;
select is(pg_temp.status(63, '99999999999901'), 200, 'N12 sem a falha, passa');

-- ── A ligação da troca tem prazo ─────────────────────────────────────────────
select is(pg_temp.status(64, '99999999999902'), 200, 'N13');
select pg_temp.sair(64);
select is(pg_temp.status(65, '99999999999902'), 200, 'N14');
create temp table casa_n5 as select pg_temp.casa('99999999999902') as id;
select privado.limpar_documentos_de_casa();
select ok(exists (select 1 from privado.troca_de_documento where casa_nova = (select id from casa_n5)), 'N15 a ligação recente fica');
select pg_temp.avancar('5 years 1 day');
select privado.limpar_documentos_de_casa();
select ok(not exists (select 1 from privado.troca_de_documento where casa_nova = (select id from casa_n5)), 'N16 passados 5 anos, sai');
select is(pg_temp.desfazer((select id from casa_n5)), 'sem_troca', 'N17 e a troca já não se desfaz por aqui');

-- ── J. A rotina dos prazos ───────────────────────────────────────────────────
insert into privado.trava_de_documento values (pg_temp.id(500), '\x01');
select pg_temp.avancar('6 years');
select ok(privado.limpar_documentos_de_casa() > 0, 'J1 a rotina apaga o que venceu');
select is((select count(*)::int from privado.documento_retirado) + (select count(*)::int from privado.trava_de_documento)
          + (select count(*)::int from privado.recusa_de_cadastro), 0, 'J2 registro, trava e recusas');
select is((select count(*)::int from privado.casa_saida s join public.estabelecimento e on e.id = s.estabelecimento_id where e.documento is null), 0,
  'J3 e as saídas das casas já sem documento');
select ok(privado.executar_retencao_diaria() ? 'documentos_de_casa_vencidos', 'J4 o passo está na rotina diária');

select * from finish();
rollback;
