-- 1004_vagas_abertas_corte_selecao.sql
--
-- OiL8roRZ (20261225220000_vagas_abertas_corte_selecao.sql): `vagas_abertas` aplica o corte
-- de 24 h do modo seleção (RN24), em paridade com `candidatar`, sem esperar o cron
-- `fechar_selecoes`. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(10);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10040000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as
  $$ select set_config('frila.agora', em || '+00', true) $$;

select pg_temp.agora('2027-04-01 12:00:00');

-- Contas sintéticas: 1 = contratante, 2 = profissional.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em) values
  (pg_temp.id(1), 'contratante', 'Contratante Sintético 1003', 'c1003-1@frila.test', '1990-01-01', '2026-11-13', now()),
  (pg_temp.id(2), 'profissional', 'Profissional Sintético 1003', 'c1003-2@frila.test', '1990-01-01', '2026-11-13', now());

insert into public.profissional (id, usuario_id, ponto_base) values
  (pg_temp.id(102), pg_temp.id(2), 'POINT(-47.8822 -15.7852)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  (pg_temp.id(201), 'Casa Sintética 1003', '99999999999900', 'food_service', 'Rua Sintética 1003', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
  (pg_temp.id(1), pg_temp.id(201), 'administrador');

-- Função para o profissional e para as vagas.
create function pg_temp.funcao() returns uuid language sql stable as
  $$ select id from public.funcao order by id limit 1 $$;

insert into public.profissional_funcao (profissional_id, funcao_id) values
  (pg_temp.id(102), pg_temp.funcao());

-- Duas vagas publicadas com início em 2027-04-02 12:00:00+00 (corte de 24 h = 2027-04-01 12:00:00+00):
--   vaga 301 = modo 'selecao'
--   vaga 302 = modo 'urgencia'
insert into public.vaga (
  id, estabelecimento_id, chave_cliente, publicado_por, funcao_id,
  inicio_em, fim_em, local, regiao_administrativa, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, estado, origem
) values
  (
    pg_temp.id(301), pg_temp.id(201), pg_temp.id(501), pg_temp.id(1), pg_temp.funcao(),
    '2027-04-02 12:00:00+00', '2027-04-02 18:00:00+00',
    'Rua Sintética 1003', 'Plano Piloto', 'POINT(-47.8822 -15.7942)',
    15000, 1, false, false, false,
    'Gerente Sintético', 'selecao', 'publicada', 'publicacao'
  ),
  (
    pg_temp.id(302), pg_temp.id(201), pg_temp.id(502), pg_temp.id(1), pg_temp.funcao(),
    '2027-04-02 12:00:00+00', '2027-04-02 18:00:00+00',
    'Rua Sintética 1003', 'Plano Piloto', 'POINT(-47.8822 -15.7942)',
    15000, 1, false, false, false,
    'Gerente Sintético', 'urgencia', 'publicada', 'publicacao'
  );

insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado) values
  (pg_temp.id(401), pg_temp.id(301), '2027-04-02 12:00:00+00', '2027-04-02 18:00:00+00', 'aberta'),
  (pg_temp.id(402), pg_temp.id(302), '2027-04-02 12:00:00+00', '2027-04-02 18:00:00+00', 'aberta');

create function pg_temp.na_lista(vaga uuid) returns boolean language plpgsql as $$
declare
  fid uuid := pg_temp.funcao();
  r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(2), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := public.vagas_abertas(funcao_id => fid, limite => 100);
  reset role;
  return exists (select 1 from jsonb_array_elements(r) elem where (elem ->> 'id')::uuid = vaga);
end $$;

create function pg_temp.candidatar_como_prof(vaga uuid) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(2), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := public.candidatar(vaga);
  reset role;
  return r;
end $$;

-- 1) Um pouco antes das 24 h (24 h e 1 s antes do início): seleção e urgência aparecem na lista.
select pg_temp.agora('2027-04-01 11:59:59');
select ok(pg_temp.na_lista(pg_temp.id(301)), '1s antes do corte de 24h: vaga em seleção aparece em vagas_abertas');
select ok(pg_temp.na_lista(pg_temp.id(302)), '1s antes do corte de 24h: vaga em urgência aparece em vagas_abertas');

-- 2) Exatamente no corte de 24 h (sem o cron fechar_selecoes ter rodado; estado segue publicada):
--    seleção sai da lista (mesmo critério de candidatar); urgência continua.
select pg_temp.agora('2027-04-01 12:00:00');
select ok(not pg_temp.na_lista(pg_temp.id(301)), 'exatamente em 24h: vaga em seleção sai de vagas_abertas mesmo com estado=publicada');
select ok(pg_temp.na_lista(pg_temp.id(302)), 'exatamente em 24h: vaga em urgência continua em vagas_abertas');
select throws_ok(
  $$ select pg_temp.candidatar_como_prof(pg_temp.id(301)) $$,
  'PGRST',
  '{"code" : "vaga_encerrada", "message" : "vaga_encerrada", "details" : null, "hint" : null}',
  'exatamente em 24h: candidatar na vaga em seleção também recusa (vaga_encerrada)'
);

-- 3) Um pouco depois do corte de 24 h (23 h 59 m 59 s antes do início):
--    seleção segue fora da lista; urgência segue na lista.
select pg_temp.agora('2027-04-01 12:00:01');
select ok(not pg_temp.na_lista(pg_temp.id(301)), '1s depois do corte de 24h: vaga em seleção continua fora de vagas_abertas');
select ok(pg_temp.na_lista(pg_temp.id(302)), '1s depois do corte de 24h: vaga em urgência continua em vagas_abertas');

-- 4) Vaga de seleção convertida para urgência (reposição em urgência, D4/D5) volta a aparecer a < 24 h.
update public.vaga set modo = 'urgencia' where id = pg_temp.id(301);
select ok(pg_temp.na_lista(pg_temp.id(301)), 'vaga convertida de seleção para urgência aparece em vagas_abertas a < 24h');

-- 5) Permissões de privado.vaga_na_lista permanecem revogadas de public, anon e authenticated.
select ok(
  not has_function_privilege('authenticated', 'privado.vaga_na_lista(public.vaga, uuid, boolean, timestamptz)', 'execute'),
  'authenticated não pode chamar privado.vaga_na_lista diretamente'
);
select ok(
  not has_function_privilege('anon', 'privado.vaga_na_lista(public.vaga, uuid, boolean, timestamptz)', 'execute'),
  'anon não pode chamar privado.vaga_na_lista diretamente'
);

select * from finish();
rollback;
