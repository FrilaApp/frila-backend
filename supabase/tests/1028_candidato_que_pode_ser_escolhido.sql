-- Só aparece para a casa quem pode ser escolhido.
begin;
select plan(9);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2026-11-15 12:00:00+00', true);

create function pg_temp.como(conta uuid, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute 'set local role authenticated';
  execute format('set local "request.jwt.claims" = %L', json_build_object('sub', conta, 'role', 'authenticated')::text);
  execute format('set local "request.jwt.claim.sub" = %L', conta::text);
  execute sql into r;
  reset role;
  execute 'reset "request.jwt.claims"';
  execute 'reset "request.jwt.claim.sub"';
  return r;
end $$;

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-4000-8000-000000000000', x.id, 'authenticated', 'authenticated', x.email, now(),
       '{"provider":"email"}'::jsonb, '{}'::jsonb, now(), now(), false, false
  from (values ('10280000-0000-4000-8000-0000000000a1'::uuid, 'dono-1028@t.test'),
               ('10280000-0000-4000-8000-0000000000b1'::uuid, 'um-1028@t.test'),
               ('10280000-0000-4000-8000-0000000000b2'::uuid, 'dois-1028@t.test')) x(id, email);

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, estado, termos_versao, termos_aceite_em) values
  ('10280000-0000-4000-8000-0000000000a1', 'contratante',  'Dono 1028', '+5561910280001', 'dono-1028@t.test', '1980-01-01', 'ativa', '2026-09-22', '2026-09-22 12:00:00+00'),
  ('10280000-0000-4000-8000-0000000000b1', 'profissional', 'Um 1028',   '+5561910280002', 'um-1028@t.test',   '1995-01-01', 'ativa', '2026-09-22', '2026-09-22 12:00:00+00'),
  ('10280000-0000-4000-8000-0000000000b2', 'profissional', 'Dois 1028', '+5561910280003', 'dois-1028@t.test', '1994-01-01', 'ativa', '2026-09-22', '2026-09-22 12:00:00+00');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto) values
  ('10280000-0000-4000-8000-0000000000e1', 'Casa 1028', '10280000000001', 'food_service', 'CLN 201 Bloco A',
   'POINT(-47.8822 -15.7942)'::extensions.geography);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
  ('10280000-0000-4000-8000-0000000000a1', '10280000-0000-4000-8000-0000000000e1', 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) values
  ('10280000-0000-4000-8000-0000000000c1', '10280000-0000-4000-8000-0000000000b1', 'POINT(-47.88 -15.79)'::extensions.geography),
  ('10280000-0000-4000-8000-0000000000c2', '10280000-0000-4000-8000-0000000000b2', 'POINT(-47.88 -15.79)'::extensions.geography);

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes,
                         inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado,
                         chave_cliente, publicado_por, publicado_em) values
  ('10280000-0000-4000-8000-0000000000f1', '10280000-0000-4000-8000-0000000000e1',
   (select id from public.funcao where ativo order by nome limit 1), '2026-11-20 18:00+00', '2026-11-20 23:00+00',
   'CLN 201', 'POINT(-47.8822 -15.7942)'::extensions.geography, 18000, 1, true, false, false, 'Responsável', 'selecao',
   'publicada', gen_random_uuid(), '10280000-0000-4000-8000-0000000000a1', '2026-11-10 10:00+00');
insert into public.posicao (id, vaga_id, inicio_em, fim_em) values
  ('10280000-0000-4000-8000-0000000000d1', '10280000-0000-4000-8000-0000000000f1', '2026-11-20 18:00+00', '2026-11-20 23:00+00');
insert into public.candidatura (id, posicao_id, profissional_id, criada_em, estado) values
  ('10280000-0000-4000-8000-000000000051', '10280000-0000-4000-8000-0000000000d1', '10280000-0000-4000-8000-0000000000c1', '2026-11-15 10:00+00', 'pendente'),
  ('10280000-0000-4000-8000-000000000052', '10280000-0000-4000-8000-0000000000d1', '10280000-0000-4000-8000-0000000000c2', '2026-11-15 10:05+00', 'pendente');

-- O que a casa enxerga: quem está na lista e quantos o painel conta.
create function pg_temp.lista() returns text language sql as $$
  select coalesce(string_agg(right(e ->> 'candidatura_id', 2), ',' order by e ->> 'candidatura_id'), '')
    from jsonb_array_elements(pg_temp.como('10280000-0000-4000-8000-0000000000a1',
           $q$ select public.candidatos_da_vaga('10280000-0000-4000-8000-0000000000f1') $q$)) e
$$;
create function pg_temp.contados() returns int language sql as $$
  select (v ->> 'candidatos_pendentes')::int
    from jsonb_array_elements(pg_temp.como('10280000-0000-4000-8000-0000000000a1',
           $q$ select public.painel_estabelecimento('10280000-0000-4000-8000-0000000000e1',
                      '2026-11-01 00:00+00', '2026-11-30 00:00+00') $q$) -> 'vagas') v
   where v -> 'vaga' ->> 'id' = '10280000-0000-4000-8000-0000000000f1'
$$;

select is(pg_temp.lista(), '51,52', 'partida: os dois candidatos aparecem');
select is(pg_temp.contados(), 2, 'e o painel conta dois');

update public.usuario set estado = 'suspensa' where id = '10280000-0000-4000-8000-0000000000b1';

select is(pg_temp.lista(), '52', 'quem teve a conta suspensa sai da lista');
select is(pg_temp.contados(), 1, 'e da contagem do painel');
select throws_ok(
  $$ select pg_temp.como('10280000-0000-4000-8000-0000000000a1',
       $q$ select public.escolher_candidato('10280000-0000-4000-8000-000000000051') $q$) $$,
  'PGRST',
  '{"code" : "candidatura_indisponivel", "message" : "candidatura_indisponivel", "details" : null, "hint" : null}',
  'numa lista já aberta, a escolha responde que a candidatura não está disponível');
select is(
  (select estado::text from public.candidatura where id = '10280000-0000-4000-8000-000000000051'),
  'pendente', 'a candidatura não muda');

update public.usuario set estado = 'ativa' where id = '10280000-0000-4000-8000-0000000000b1';

select is(pg_temp.lista(), '51,52', 'reativada a conta, a pessoa reaparece');
select is(pg_temp.contados(), 2, 'e volta à contagem');
select is(
  pg_temp.como('10280000-0000-4000-8000-0000000000a1',
    $q$ select public.escolher_candidato('10280000-0000-4000-8000-000000000051') $q$) ->> 'estado',
  'confirmada', 'e pode ser escolhida');

select * from finish();
rollback;
