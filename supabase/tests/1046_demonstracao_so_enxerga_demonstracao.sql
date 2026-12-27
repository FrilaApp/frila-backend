-- 1046_demonstracao_so_enxerga_demonstracao.sql
--
-- Contas de demonstração só enxergam contas de demonstração (20261225393000). Ids `10460000`, só dados sintéticos.
begin;
select plan(26);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10460000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- 1, 3 e 5 são contratantes; 11, 12 e 14 são profissionais. De demonstração: 3, 5, 12 e 14.
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1046.invalid', now(), now(), now(), false, false
  from unnest(array[1, 3, 4, 5, 7, 8, 11, 12, 14]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em, demonstracao)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1046.invalid', '+55619990046' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now(), n in (3, 5, 8, 12, 14)
  from unnest(array[1, 3, 4, 5, 7, 8, 11, 12, 14]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 14]) n;
-- 21 é a casa comum (do 1); 23 é a casa de demonstração (do 3); 25 tem um membro de cada (7 e 8).
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(20 + n), 'Casa Sintética 1046', '999999999999' || lpad(n::text, 2, '0'), 'food_service', 'Rua Sintética 1046',
       'POINT(-47.8822 -15.7942)', 'Plano Piloto' from unnest(array[1, 3, 5]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(3), pg_temp.id(23), 'administrador'),
       (pg_temp.id(7), pg_temp.id(25), 'administrador'), (pg_temp.id(8), pg_temp.id(25), 'operador');

create function pg_temp.como(conta int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
end $$;
create function pg_temp.perfil(conta int, alvo int) returns jsonb language plpgsql as $$
declare r jsonb; v uuid := pg_temp.id(alvo);
begin
  perform pg_temp.como(conta);
  set local role authenticated;
  r := public.perfil_publico(v);
  reset role;
  return r;
end $$;
create function pg_temp.denuncia(conta int, tipo text, alvo int) returns jsonb language plpgsql as $$
declare r jsonb; v uuid := pg_temp.id(alvo);
begin
  perform pg_temp.como(conta);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => tipo, alvo_id => v, motivo => 'outro', relato => 'Relato sintético do caso de teste', chave => gen_random_uuid());
  reset role;
  return r;
end $$;
create function pg_temp.convite(token text, casa int, para int, por int) returns void language sql as $$
  insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em, criado_em)
  values (pg_temp.id(casa), 'p' || para || '@t1046.invalid', 'operador', pg_temp.id(por),
          encode(sha256(convert_to(token, 'UTF8')), 'hex'), now() + interval '1 day', now())
$$;
create function pg_temp.aceitar(conta int, token text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.como(conta);
  set local role authenticated;
  r := public.aceitar_convite_membro(token);
  reset role;
  return r;
end $$;

-- ── A. Perfil ────────────────────────────────────────────────────────────────
select ok(pg_temp.perfil(1, 111) is not null, 'A1: fora da demonstração, o perfil de profissional abre como antes');
select ok(pg_temp.perfil(11, 21) is not null, 'A2: e o de estabelecimento também');
select ok(pg_temp.perfil(3, 112) is not null, 'A3: demonstração vê profissional de demonstração');
select ok(pg_temp.perfil(12, 23) is not null, 'A4: e o profissional de demonstração vê o estabelecimento de demonstração');
select throws_like($$ select pg_temp.perfil(1, 112) $$, '%nao_encontrado%', 'A5: conta comum não abre profissional de demonstração');
select throws_like($$ select pg_temp.perfil(3, 111) $$, '%nao_encontrado%', 'A6: demonstração não abre profissional de fora');
select throws_like($$ select pg_temp.perfil(11, 23) $$, '%nao_encontrado%', 'A7: conta comum não abre estabelecimento de demonstração');
select throws_like($$ select pg_temp.perfil(12, 21) $$, '%nao_encontrado%', 'A8: demonstração não abre estabelecimento de fora');

-- ── B. Convite de membro ─────────────────────────────────────────────────────
select pg_temp.convite('convite-1046-comum-na-demo', 23, 4, 3);
select throws_like($$ select pg_temp.aceitar(4, 'convite-1046-comum-na-demo') $$, '%convite_invalido%',
  'B1: conta comum não entra em estabelecimento de demonstração');
reset role;
select is((select count(*)::int from privado.convite_membro where estabelecimento_id = pg_temp.id(23) and usado_em is null), 1,
  'B2: e o convite recusado não é gasto');
select pg_temp.convite('convite-1046-demo-na-comum', 21, 5, 1);
select throws_like($$ select pg_temp.aceitar(5, 'convite-1046-demo-na-comum') $$, '%convite_invalido%',
  'B3: demonstração não entra em estabelecimento de fora');
reset role;
select pg_temp.convite('convite-1046-demo-na-demo', 23, 5, 3);
select lives_ok($$ select pg_temp.aceitar(5, 'convite-1046-demo-na-demo') $$, 'B4: demonstração entra em estabelecimento de demonstração');
reset role;
select pg_temp.convite('convite-1046-comum-na-comum', 21, 4, 1);
select lives_ok($$ select pg_temp.aceitar(4, 'convite-1046-comum-na-comum') $$, 'B5: e fora da demonstração o convite segue como antes');
reset role;

-- ── C. Denúncia ──────────────────────────────────────────────────────────────
select ok(pg_temp.denuncia(11, 'estabelecimento', 21) ? 'ocorrencia_id', 'C1: fora da demonstração, denuncia-se como antes');
select ok(pg_temp.denuncia(12, 'estabelecimento', 23) ? 'ocorrencia_id', 'C2: demonstração denuncia estabelecimento de demonstração');
select ok(pg_temp.denuncia(3, 'profissional', 112) ? 'ocorrencia_id', 'C3: e profissional de demonstração');
select throws_like($$ select pg_temp.denuncia(14, 'profissional', 111) $$, '%nao_encontrado%',
  'C4: demonstração não denuncia profissional de fora');
reset role;
select throws_like($$ select pg_temp.denuncia(14, 'estabelecimento', 21) $$, '%nao_encontrado%', 'C5: nem estabelecimento de fora');
reset role;
select throws_like($$ select pg_temp.denuncia(11, 'profissional', 112) $$, '%nao_encontrado%',
  'C6: conta comum não denuncia profissional de demonstração');
reset role;
select throws_like($$ select pg_temp.denuncia(11, 'estabelecimento', 23) $$, '%nao_encontrado%', 'C7: nem estabelecimento de demonstração');
reset role;

-- ── E. Estabelecimento com membro dos dois tipos ─────────────────────────────
select ok(pg_temp.perfil(11, 25) is not null, 'E1: com um membro de fora, o estabelecimento abre para quem é de fora');
select ok(pg_temp.denuncia(11, 'estabelecimento', 25) ? 'ocorrencia_id', 'E2: e pode ser denunciado');
select throws_like($$ select pg_temp.perfil(12, 25) $$, '%nao_encontrado%', 'E3: demonstração não o abre');
reset role;
select throws_like($$ select pg_temp.denuncia(14, 'estabelecimento', 25) $$, '%nao_encontrado%', 'E4: nem o denuncia');
reset role;

-- ── D. Permissões ────────────────────────────────────────────────────────────
select ok(not has_function_privilege('authenticated', 'privado.casa_da_mesma_populacao(uuid)', 'execute'), 'D1: a conferência é interna');
select ok(not has_function_privilege('anon', 'privado.casa_da_mesma_populacao(uuid)', 'execute'), 'D2: também para anônimo');

select * from finish();
rollback;
