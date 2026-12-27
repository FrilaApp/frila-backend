-- 1025_ver_a_foto_da_denuncia.sql
--
-- A equipe vê a foto de um caso com motivo, e cada abertura fica anotada (20261225376500). Ids `10250000`, só dados sintéticos.
begin;
-- O relógio de teste (frila.agora) só vale com o ambiente marcado como de teste.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1025';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = true where unica;
select plan(11);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10250000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return r;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;

-- 3 e 4 são da equipe (4 também é da casa 21), 5 não é; 12 e 13 são denunciados; 21 a 23 denunciam.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1025.invalid', now(), now(), false, false
  from unnest(array[3, 4, 5, 12, 13, 21, 22, 23]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1025.invalid', '+55619990025' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 4, 5, 12, 13, 21, 22, 23]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)), (pg_temp.id(4));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[12, 13, 21, 22, 23]) n;
update privado.configuracao_app set foto_de_perfil = true;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(31), 'Casa Sintética 1025', '99999999999900', 'food_service', 'Rua Sintética 1025', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(4), pg_temp.id(31), 'administrador');
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(52), pg_temp.id(12), null, 'profissional', 'foto_perfil', 'perfil/1025-52.jpg', 'image/jpeg', 1000, 'aprovada'),
       (pg_temp.id(53), pg_temp.id(13), null, 'profissional', 'foto_perfil', 'perfil/1025-53.jpg', 'image/jpeg', 1000, 'aprovada'),
       (pg_temp.id(54), pg_temp.id(4), pg_temp.id(31), 'estabelecimento', 'foto_perfil', 'perfil/1025-54.jpg', 'image/jpeg', 1000, 'aprovada');

create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int) returns uuid language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(alvo);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => v_alvo, motivo => 'violencia_mulher', relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => 'foto_perfil', parece_menor => 'nao');
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create temp table caso as
  select pg_temp.denuncia(21, 'profissional', 112) as aberta, pg_temp.denuncia(22, 'profissional', 113) as separada,
         pg_temp.denuncia(23, 'estabelecimento', 31) as da_casa;
update privado.denuncia_detalhe d set separada_em = privado.agora() from caso c where d.ocorrencia_id = c.separada;

create function pg_temp.ver(oc uuid, op int, motivo text default 'Conferir o caso antes de responder') returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_ver_foto_da_denuncia(%L, %L, %L)::text', oc, motivo, pg_temp.id(op))) $$;

select is(pg_temp.ver((select aberta from caso), 3, 'curto'), 'justificativa_insuficiente -', 'A1: sem motivo não abre');
select is(pg_temp.ver((select aberta from caso), 5), 'sem_permissao operador_id', 'A2: quem não é da equipe não abre');
select is(pg_temp.ver((select da_casa from caso), 4), 'sem_permissao operador_id', 'A3: quem tem relação com o caso não abre');
select is(pg_temp.ver((select separada from caso), 3), 'caso_separado -', 'A4: caso separado não se abre');
select is((select count(*)::int from privado.equipe_registro where acao = 'ver_foto'), 0, 'A5: e recusa não anota abertura');

create temp table link as select pg_temp.ver((select aberta from caso), 3)::jsonb as r;
create function pg_temp.resolve() returns text language sql as $$
  select privado.resolver_link_leitura_midia(pg_temp.id(52), (select split_part(r ->> 'url', 'token=', 2) from link))
$$;
select is(pg_temp.resolve(), 'equipe:perfil/1025-52.jpg', 'B1: o link entrega o arquivo à equipe');
select is((select count(*) || ' ' || min(motivo) || ' ' || bool_and(usuario_id = pg_temp.id(3) and ocorrencia_id = (select aberta from caso) and em is not null)
             from privado.equipe_registro where acao = 'ver_foto'), '1 Conferir o caso antes de responder true', 'B2: anotado quem, quando e por quê');
select pg_temp.ver((select aberta from caso), 3, 'Segunda conferência do mesmo caso');
select is((select count(*)::int from privado.equipe_registro where acao = 'ver_foto'), 2, 'B3: cada abertura é anotada');

savepoint depois;
update privado.denuncia_detalhe d set separada_em = privado.agora() from caso c where d.ocorrencia_id = c.aberta;
select is(pg_temp.resolve(), null, 'B4: separado depois, o link já dado não entrega');
rollback to savepoint depois;
select set_config('frila.agora', (privado.agora() + interval '11 minutes')::text, true);
select is(pg_temp.resolve(), null, 'B5: vencido, o link não entrega');

select ok(not exists (select 1 from unnest(array['anon', 'authenticated']) r,
    unnest(array['privado.operacao_ver_foto_da_denuncia(uuid,text,uuid)', 'privado.foto_do_caso(uuid)', 'privado.foto_de_acesso_restrito(uuid)']) f
    where has_function_privilege(r, f, 'execute')), 'as funções novas não se chamam de fora');

select * from finish();
rollback;
