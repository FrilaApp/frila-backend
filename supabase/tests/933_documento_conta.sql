begin;
select plan(39);

create function pg_temp.autenticar_933(conta uuid, email text) returns void
language plpgsql as $$
begin
  insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', conta, 'authenticated', 'authenticated',
          email, now(), '{"provider":"email"}'::jsonb, '{}'::jsonb, now(), now(), false, false)
  on conflict (id) do nothing;
end $$;

create function pg_temp.como_933(conta uuid, sql text) returns jsonb
language plpgsql as $$
declare r jsonb;
begin
  execute 'set local role authenticated';
  execute format('set local request.jwt.claims = %L',
                 json_build_object('sub', conta, 'role', 'authenticated')::text);
  execute sql into r;
  reset role;
  execute 'reset request.jwt.claims';
  return r;
end $$;

select pg_temp.autenticar_933('e9330000-0000-4000-8000-000000000001', 'sem-pepper@example.test');
select pg_temp.autenticar_933('e9330000-0000-4000-8000-000000000002', 'admin@example.test');
select pg_temp.autenticar_933('e9330000-0000-4000-8000-000000000003', 'operador@example.test');
select pg_temp.autenticar_933('e9330000-0000-4000-8000-000000000004', 'profissional@example.test');
select pg_temp.autenticar_933('e9330000-0000-4000-8000-000000000005', 'duplicado@example.test');
select pg_temp.autenticar_933('e9330000-0000-4000-8000-000000000006', 'profissional-cpf@example.test');
select pg_temp.autenticar_933('e9330000-0000-4000-8000-000000000007', 'duplicado-cnpj@example.test');
select pg_temp.autenticar_933('e9330000-0000-4000-8000-000000000008', 'gate-documento@example.test');

-- Sem pepper, operações de conta falham fechadas e o backfill não grava substitutos.
select throws_ok(
  $$ select pg_temp.como_933('e9330000-0000-4000-8000-000000000001',
       $x$ select public.criar_conta('contratante','Conta sem pepper',null,'1990-01-01','2026-11-16',null,'52998224725') $x$) $$,
  'PGRST',
  '{"code" : "indisponivel", "message" : "indisponivel", "details" : null, "hint" : null}',
  'criar_conta com documento e pepper ausente falha com indisponivel');
select is((select count(*)::int from public.usuario where id = 'e9330000-0000-4000-8000-000000000001'), 0,
  'documento sem pepper não cria conta parcial');

select pg_temp.como_933('e9330000-0000-4000-8000-000000000001',
  $$ select public.criar_conta('contratante','Casa Sem Pepper',null,'1990-01-01','2026-11-16') $$);
select pg_temp.como_933('e9330000-0000-4000-8000-000000000002',
  $$ select public.criar_conta('contratante','Admin da Casa',null,'1990-01-01','2026-11-16') $$);
select pg_temp.como_933('e9330000-0000-4000-8000-000000000003',
  $$ select public.criar_conta('contratante','Operador da Casa',null,'1990-01-01','2026-11-16') $$);
select pg_temp.como_933('e9330000-0000-4000-8000-000000000004',
  $$ select public.criar_conta('profissional','Profissional sem documento',null,'1990-01-01','2026-11-16') $$);

create temporary table casa_933 as
select pg_temp.como_933('e9330000-0000-4000-8000-000000000002',
  $$ select public.cadastrar_estabelecimento('Casa de teste','12ABC34501DE35','food_service',
       'Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $$) as j;
insert into public.membro_estabelecimento(usuario_id, estabelecimento_id, papel)
select 'e9330000-0000-4000-8000-000000000003', (j->>'id')::uuid, 'operador'
  from casa_933;

select is((select pendente from privado.documento_reindexamento where singleton), true,
  'sem pepper, trigger registra que o índice de casas precisa de reindexação');
select is((select count(*)::int from privado.identificador_documento), 0,
  'sem pepper, backfill/sincronização não grava documento, hash sem pepper ou valor substituto');
select is(privado.reindexar_documentos_estabelecimento(), false,
  'backfill sem pepper é pulado sem erro e reporta pendência');
select throws_ok(
  $$ select pg_temp.como_933('e9330000-0000-4000-8000-000000000001',
       $x$ select public.informar_documento('529.982.247-25') $x$) $$,
  'PGRST',
  '{"code" : "indisponivel", "message" : "indisponivel", "details" : null, "hint" : null}',
  'informar_documento com pepper ausente falha fechada');

select vault.create_secret('pepper-sintetico-933', 'documento_pepper');
select is(privado.reindexar_documentos_estabelecimento(), true,
  'com pepper, backfill completo conclui');
select is((select pendente from privado.documento_reindexamento where singleton), false,
  'backfill completo limpa o marcador pendente');
select is((select count(*)::int from privado.identificador_documento
            where origem = 'estabelecimento' and estabelecimento_id = (select (j->>'id')::uuid from casa_933)), 2,
  'backfill indexa casa para todos os membros ativos, admin e operador');
select is((select count(distinct documento_hmac)::int from privado.identificador_documento
            where origem = 'estabelecimento' and estabelecimento_id = (select (j->>'id')::uuid from casa_933)), 1,
  'origem casa permite várias contas com o mesmo HMAC');
select is((select count(*)::int from privado.identificador_documento where origem = 'estabelecimento'),
          (select count(*)::int from public.membro_estabelecimento m join public.usuario u on u.id = m.usuario_id where u.estado <> 'anonimizada'),
  'backfill com pepper indexa todos os membros ativos do banco');
select is((select count(*)::int from information_schema.columns
            where table_schema = 'privado' and table_name = 'identificador_documento'
              and column_name in ('documento', 'documento_completo')), 0,
  'índice privado não contém coluna de documento em claro');
select is((select falta_documento from (select (public.conta_em_json(u)->>'falta_documento')::boolean as falta_documento
            from public.usuario u where u.id = 'e9330000-0000-4000-8000-000000000002') q), false,
  'administrador com casa não tem pendência de documento');
select is((select (public.conta_em_json(u)->>'falta_documento')::boolean
            from public.usuario u where u.id = 'e9330000-0000-4000-8000-000000000003'), false,
  'operador com casa não tem pendência de documento');
select is((select (public.conta_em_json(u)->>'falta_documento')::boolean
            from public.usuario u where u.id = 'e9330000-0000-4000-8000-000000000004'), true,
  'profissional sem documento recebe falta_documento true');
select is((select (public.conta_em_json(u)->>'falta_documento')::boolean
            from public.usuario u where u.id = 'e9330000-0000-4000-8000-000000000001'), true,
  'contratante sem casa e sem documento recebe falta_documento true');

select is(privado.recurso_na_versao('documento_profissional_obrigatorio','ios','99.0.0'), false,
  'recurso de documento profissional nasce desligado');
update privado.recurso set ligado = true where chave = 'documento_profissional_obrigatorio';
insert into privado.recurso_versao_minima(recurso, plataforma, versao_minima)
values ('documento_profissional_obrigatorio', 'ios', '9.0.0');
select is((public.configuracao_do_app('ios','9.0.0')->'recursos'->>'documento_profissional_obrigatorio'), 'true',
  'configuração só sinaliza documento obrigatório no corte configurado');
select throws_ok(
  $$ select pg_temp.como_933('e9330000-0000-4000-8000-000000000008',
       $x$ select public.criar_conta('profissional','Gate sem documento',null,'1990-01-01','2026-11-16',null,null,'ios','9.0.0') $x$) $$,
  'PGRST',
  '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'versão no corte exige documento válido para profissional');
select is((select count(*)::int from public.usuario where id = 'e9330000-0000-4000-8000-000000000008'), 0,
  'cadastro sem documento no corte não deixa conta parcial');
select is((pg_temp.como_933('e9330000-0000-4000-8000-000000000005',
  $$ select public.criar_conta('contratante','Documento da conta',null,'1990-01-01','2026-11-16',null,'12.ABC.345/01DE-35') $$)->>'documento_mascarado'),
  '**.***.***/****-**', 'contratante cadastra conta com CNPJ mascarado, mesmo HMAC da casa');
select is((pg_temp.como_933('e9330000-0000-4000-8000-000000000006',
  $$ select public.criar_conta('profissional','CPF em outro perfil',null,'1990-01-01','2026-11-16',null,'52998224725') $$)->>'documento_mascarado'),
  '***.***.***-**', 'CPF pode ser usado por conta de perfil diferente');
select throws_ok(
  $$ select pg_temp.como_933('e9330000-0000-4000-8000-000000000007',
       $x$ select public.criar_conta('contratante','Conta duplicada',null,'1990-01-01','2026-11-16',null,'12ABC34501DE35') $x$) $$,
  'PGRST',
  '{"code" : "documento_ja_em_uso", "message" : "documento_ja_em_uso", "details" : null, "hint" : null}',
  'duplicidade de documento pessoal no mesmo perfil é recusada');

select is((pg_temp.como_933('e9330000-0000-4000-8000-000000000002',
  $$ select public.informar_documento('529.982.247-25') $$)->>'documento_mascarado'), '***.***.***-**',
  'informar_documento aceita admin, normaliza e responde máscara totalmente redigida');
select is((pg_temp.como_933('e9330000-0000-4000-8000-000000000002',
  $$ select public.informar_documento('52998224725') $$)->>'falta_documento'), 'false',
  'repetir documento canônico é idempotente');
select throws_ok(
  $$ select pg_temp.como_933('e9330000-0000-4000-8000-000000000002',
       $x$ select public.informar_documento('111.444.777-35') $x$) $$,
  'PGRST',
  '{"code" : "documento_ja_informado", "message" : "documento_ja_informado", "details" : null, "hint" : null}',
  'documento diferente já informado não sobrescreve');
select throws_ok(
  $$ select pg_temp.como_933('e9330000-0000-4000-8000-000000000003',
       $x$ select public.informar_documento('529.982.247-25') $x$) $$,
  'PGRST',
  '{"code" : "perfil_incompativel", "message" : "perfil_incompativel", "details" : null, "hint" : null}',
  'operador não pode informar documento');
select is((select documento_mascarado from privado.identificador_documento
            where usuario_id = 'e9330000-0000-4000-8000-000000000002' and origem = 'conta'),
          '***.***.***-**', 'a conta guarda só máscara redigida junto do HMAC');
select is((privado.meus_dados('e9330000-0000-4000-8000-000000000002')->'conta'->>'documento_mascarado'),
          '***.***.***-**', 'exportação do titular inclui somente a máscara do documento pessoal');
select is((privado.meus_dados('e9330000-0000-4000-8000-000000000002')->'conta'->>'falta_documento'),
          'false', 'exportação do titular conserva o sinal correto de falta_documento');
select is((select count(*)::int from privado.identificador_documento
            where documento_hmac = privado.documento_hmac('12ABC34501DE35')),
          3, 'documento de conta pode coincidir com documento da casa sem conflito entre origens');

-- Cada recusa abaixo é o que segura o índice mesmo contra escrita direta do service_role.
select throws_ok(
  $$ insert into privado.documento_reindexamento(singleton, pendente) values (false, true) $$,
  '23514', null, 'o marcador de reindexação tem uma linha só');
select throws_ok(
  $$ insert into privado.identificador_documento(usuario_id, origem, perfil, documento_hmac)
     values ('e9330000-0000-4000-8000-000000000004', 'conta', 'profissional', '\x01') $$,
  '23514', null, 'origem conta exige máscara');
select throws_ok(
  $$ insert into privado.identificador_documento(usuario_id, origem, perfil, documento_hmac, documento_mascarado)
     values ('e9330000-0000-4000-8000-000000000005', 'conta', 'profissional', '\x02', '***') $$,
  '23505', null, 'uma conta tem um só documento pessoal, qualquer que seja o perfil');
select throws_ok(
  $$ insert into privado.identificador_documento(usuario_id, origem, perfil, estabelecimento_id, documento_hmac)
     select usuario_id, origem, perfil, estabelecimento_id, documento_hmac from privado.identificador_documento
      where usuario_id = 'e9330000-0000-4000-8000-000000000002' and origem = 'estabelecimento' $$,
  '23505', null, 'cada membro tem uma linha por casa');

-- As exclusões e alterações de vínculo mantêm o índice sincronizado.
update public.membro_estabelecimento set usuario_id = 'e9330000-0000-4000-8000-000000000001'
 where usuario_id = 'e9330000-0000-4000-8000-000000000003';
select is((select count(*)::int from privado.identificador_documento
            where usuario_id = 'e9330000-0000-4000-8000-000000000003' and origem = 'estabelecimento'), 0,
  'troca de membro remove o identificador anterior');
select is((select count(*)::int from privado.identificador_documento
            where usuario_id = 'e9330000-0000-4000-8000-000000000001' and origem = 'estabelecimento'), 1,
  'troca de membro adiciona identificador para o novo membro');
delete from public.membro_estabelecimento where usuario_id = 'e9330000-0000-4000-8000-000000000001';
update public.estabelecimento set documento = 'ZABCDEFGHIJK26' where id = (select (j->>'id')::uuid from casa_933);
select is((select documento_hmac from privado.identificador_documento
            where usuario_id = 'e9330000-0000-4000-8000-000000000002' and origem = 'estabelecimento'),
          privado.documento_hmac('ZABCDEFGHIJK26'), 'mudança do documento da casa recalcula os membros');
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora()
 where id = 'e9330000-0000-4000-8000-000000000002';
select is((select count(*)::int from privado.identificador_documento where usuario_id = 'e9330000-0000-4000-8000-000000000002'), 0,
  'anonimização apaga identificadores pessoais e de casa');

select * from finish();
rollback;
