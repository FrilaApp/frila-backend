-- Versão dos serviços e das regiões (20261225438000). Ids `10900000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1090';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(36);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10900000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    r := to_jsonb(concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details'));
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || n,
       'c1090-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[8, 11, 12, 13, 14, 15, 21]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8));
update privado.recurso set ligado = true where chave = 'perfil_rico';
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 15) n;
create temp table f as select (select id from public.funcao where nome = 'garçom') as garcom,
  (select id from public.funcao where nome = 'bartender') as outra;
grant select on f to authenticated;
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(100 + n), x from generate_series(11, 15) n, f, unnest(array[f.garcom, f.outra]) x;
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, horas_incluidas, inclui, leva_material)
select pg_temp.id(100 + n), f.garcom, 'diaria', 20000, 8, case when n < 15 then 'Inclui sintético' end, 'nao' from generate_series(11, 15) n, f;

create function pg_temp.le(n int) returns jsonb language sql as $$ select pg_temp.como(n, 'select public.meu_perfil_detalhado()') $$;
create function pg_temp.vs(n int) returns text language sql as $$ select pg_temp.le(n) ->> 'versao_dos_servicos' $$;
create function pg_temp.vr(n int) returns text language sql as $$ select pg_temp.le(n) ->> 'versao_das_regioes' $$;
create function pg_temp.lista(valor int, inclui text default 'Inclui sintético') returns jsonb language sql as $$
  select jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('funcao_id', f.garcom, 'unidade', 'diaria', 'valor_centavos', valor,
         'horas_incluidas', 8, 'inclui', inclui, 'leva_material', 'nao', 'especialidade_ids', '[]'::jsonb))) from f $$;
create function pg_temp.salva(n int, lista jsonb, versao text) returns text language sql as $$
  select case jsonb_typeof(r) when 'string' then r #>> '{}' else 'ok' end
    from pg_temp.como(n, format('select public.definir_servicos(%L::jsonb, %L)', lista, versao)) r $$;
create function pg_temp.regioes(n int, ids int[], tudo boolean, versao text) returns text language sql as $$
  select case jsonb_typeof(r) when 'string' then r #>> '{}' else 'ok' end
    from pg_temp.como(n, format('select public.definir_regioes_atendidas(%L::int[], %L, %L)', ids, tudo, versao)) r $$;
create function pg_temp.valor(n int) returns int language sql as
  $$ select valor_centavos from public.profissional_servico where profissional_id = pg_temp.id(100 + n) $$;

select ok(pg_temp.vs(11) ~ '^[0-9a-f]{64}$' and pg_temp.vr(11) ~ '^[0-9a-f]{64}$', 'R1');
select is(pg_temp.vs(11) || pg_temp.vr(11), pg_temp.vs(11) || pg_temp.vr(11), 'R2');

-- ── S ──
create temp table lida as select pg_temp.vs(11) as v;
select is(pg_temp.salva(11, pg_temp.lista(21000), (select v from lida)), 'ok', 'S1');
select is(pg_temp.salva(11, pg_temp.lista(22000), (select v from lida)), 'perfil_mudou servicos', 'S2');
select is(pg_temp.valor(11), 21000, 'S3');
select is(pg_temp.salva(11, pg_temp.lista(21000), (select v from lida)), 'ok', 'S4');
select is(pg_temp.salva(11, pg_temp.lista(22000), pg_temp.vs(11)), 'ok', 'S5');
select is(jsonb_typeof(pg_temp.como(11, format('select public.definir_servicos(%L::jsonb)', pg_temp.lista(23000)))), 'object', 'S6');
select is(pg_temp.salva(11, pg_temp.lista(24000), null), 'ok', 'S7');
select ok((pg_temp.como(11, format('select public.definir_servicos(%L::jsonb, %L)', pg_temp.lista(24000), pg_temp.vs(11))) ? 'versao_dos_servicos'), 'S8');

-- ── C ──
create function pg_temp.muda(comando text) returns boolean language plpgsql as $$
declare antes text := pg_temp.vs(12);
begin
  execute comando;
  return pg_temp.vs(12) is distinct from antes;
end $$;
select ok(pg_temp.muda($$ update public.profissional_servico set inclui = 'Outro' where profissional_id = pg_temp.id(112) $$), 'C1');
select ok(pg_temp.muda($$ update public.profissional_servico set valor_max_centavos = 30000 where profissional_id = pg_temp.id(112) $$), 'C2');
select ok(pg_temp.muda($$ update public.profissional_servico set leva_material = 'sim' where profissional_id = pg_temp.id(112) $$), 'C3');
select ok(pg_temp.muda($$ insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, descricao_pacote)
  select pg_temp.id(112), f.outra, 'pacote', 40000, 'Pacote sintético' from f $$), 'C4');
select ok(pg_temp.muda($$ insert into public.profissional_servico_especialidade (profissional_id, funcao_id, especialidade_id)
  select pg_temp.id(112), e.funcao_id, e.id from public.especialidade e, f where e.funcao_id = f.outra limit 1 $$), 'C5');
select ok(pg_temp.muda($$ update public.profissional_servico set descricao_pacote = 'Outro pacote' where profissional_id = pg_temp.id(112) and unidade = 'pacote' $$), 'C6');
select ok(pg_temp.muda($$ update public.profissional_servico set unidade = 'hora', horas_incluidas = null, minimo_horas = 4, valor_max_centavos = null
  where profissional_id = pg_temp.id(112) and unidade = 'diaria' $$), 'C7');
select ok(pg_temp.muda($$ delete from public.profissional_servico where profissional_id = pg_temp.id(112) and unidade = 'pacote' $$), 'C8');

-- ── G ──
create temp table lida_r as select pg_temp.vr(11) as v;
create temp table ids as select array_agg(id order by id) as a from public.regiao_administrativa where ativo;
select is(pg_temp.regioes(11, (select a[1:1] from ids), false, (select v from lida_r)), 'ok', 'G1');
select is(pg_temp.regioes(11, (select a[2:2] from ids), false, (select v from lida_r)), 'perfil_mudou regioes', 'G2');
select is(pg_temp.regioes(11, (select a[1:1] from ids), false, (select v from lida_r)), 'ok', 'G3');
select is(pg_temp.regioes(11, '{}', true, (select v from lida_r)), 'perfil_mudou regioes', 'G4');
select is(pg_temp.regioes(11, '{}', true, pg_temp.vr(11)), 'ok', 'G5');

-- ── M ──
create temp table antes as select pg_temp.vs(13) as v;
create temp table caso as select (pg_temp.como(21, format('select public.denunciar(alvo_tipo => ''profissional'', alvo_id => %L, motivo => ''violencia_mulher'', relato => ''Relato sintético do caso'', chave => %L, conteudo => ''texto_perfil'', parece_menor => ''nao'', papel => ''outra_pessoa'')',
  pg_temp.id(113), gen_random_uuid())) ->> 'ocorrencia_id')::uuid as oc;
select isnt(pg_temp.vs(13), (select v from antes), 'M1');
select is(pg_temp.salva(13, pg_temp.lista(25000), (select v from antes)), 'perfil_mudou servicos', 'M2');
select is(pg_temp.vs(13), pg_temp.vs(15), 'M3');
create temp table durante as select pg_temp.vs(13) as v;
do $$
declare
  v_oc uuid := (select oc from caso);
  r jsonb;
begin
  if to_regprocedure('privado.versao_do_texto_do_perfil(uuid)') is not null then
    execute 'select set_config(''frila.versao_do_texto'', coalesce(privado.versao_do_texto_do_perfil($1), ''''), true)' using v_oc;
  end if;
  r := privado.operacao_decidir_denuncia(ocorrencia_id => v_oc, decisao => 'manter', motivo => 'O texto está dentro das regras', operador_id => pg_temp.id(8));
  if r ->> 'confirmada' = 'false' then
    perform privado.operacao_decidir_denuncia(ocorrencia_id => v_oc, decisao => 'manter', motivo => 'O texto está dentro das regras', operador_id => pg_temp.id(8), confirmacao => r ->> 'confirmacao');
  end if;
end $$;
select is(pg_temp.vs(13), (select v from antes), 'M4');
select is(pg_temp.salva(13, pg_temp.lista(25000, null), (select v from durante)), 'perfil_mudou servicos', 'M5');
select is((select inclui from public.profissional_servico where profissional_id = pg_temp.id(113)), 'Inclui sintético', 'M6');

-- ── F ──
create temp table lida_f as select pg_temp.vs(14) as v;
delete from public.profissional_funcao where profissional_id = pg_temp.id(114) and funcao_id = (select garcom from f);
select is(pg_temp.salva(14, pg_temp.lista(26000), (select v from lida_f)), 'perfil_mudou servicos', 'F1');
select is(pg_temp.salva(14, pg_temp.lista(26000), pg_temp.vs(14)), 'funcao_nao_marcada ' || (select garcom from f), 'F2');
select is((pg_temp.como(14, 'select public.meu_perfil_detalhado()') ->> 'atende_todo_df')::boolean,
          (select atende_todo_df from public.profissional where id = pg_temp.id(114)), 'F3');

select ok(pg_temp.salva(8, '[]', 'x') like 'perfil_incompativel%', 'F4');
select ok(pg_temp.regioes(8, '{}', false, 'x') like 'perfil_incompativel%', 'F5');

-- ── P ──
select is(has_function_privilege('anon', 'public.definir_servicos(jsonb, text)', 'execute')
          or has_function_privilege('anon', 'public.definir_regioes_atendidas(integer[], boolean, text)', 'execute'), false, 'P1');
select is(has_function_privilege('authenticated', 'privado.versao_dos_servicos(uuid)', 'execute')
          or has_function_privilege('authenticated', 'privado.versoes_do_perfil(uuid)', 'execute'), false, 'P2');

select * from finish();
rollback;
