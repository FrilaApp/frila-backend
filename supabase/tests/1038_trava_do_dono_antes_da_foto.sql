-- 1038_trava_do_dono_antes_da_foto.sql
--
-- A denúncia com foto trava o dono antes da linha da foto (20261225385100). A disputa entre duas sessões é de
-- scripts/corrida-denuncia-urgente.sh; aqui se vê que o gatilho pega a trava. Ids `10380000`, só dados sintéticos.
begin;
select plan(3);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10380000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1038.invalid', now(), now(), false, false
  from unnest(array[1, 11]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1038.invalid', '+55619990038' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1038', '99999999999900', 'food_service', 'Rua Sintética 1038', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(50), pg_temp.id(1), pg_temp.id(21), 'estabelecimento', 'foto_perfil', 'perfil/1038.jpg', 'image/jpeg', 1000, 'aprovada');

-- A trava do dono é a de transação com este número.
create function pg_temp.tem_a_trava_do_dono() returns boolean language sql as $$
  select exists (select 1 from pg_catalog.pg_locks l
                  where l.locktype = 'advisory' and l.pid = pg_catalog.pg_backend_pid() and l.granted and l.objsubid = 1
                    and ((l.classid::bigint << 32) | l.objid::bigint) = hashtextextended('foto ' || pg_temp.id(21), 0))
$$;
select ok(not pg_temp.tem_a_trava_do_dono(), 'partida: a sessão não tem a trava do dono');
insert into public.ocorrencia (tipo, autor_id, estabelecimento_id, midia_id, motivo, relato)
values ('denuncia', pg_temp.id(11), pg_temp.id(21), pg_temp.id(50), 'outro', 'Relato sintético');
select ok(pg_temp.tem_a_trava_do_dono(), 'a denúncia com a foto trava o dono');
select is((select denuncias_distintas::int from privado.midia where id = pg_temp.id(50)), 1, 'e a contagem de denúncias segue como antes');

select * from finish();
rollback;
