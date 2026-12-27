-- 1043_aviso_so_com_sessao_aberta.sql
--
-- O aviso só sai para aparelho cuja sessão ainda existe (20261225390000). Ids `10430000`, só dados sintéticos.
begin;
select plan(24);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10430000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- 11 é o profissional; 71 a 79 são sessões dele.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', pg_temp.id(11), 'authenticated', 'authenticated', 'p11@t1043.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(11), 'profissional', 'Conta Sintética', 'p11@t1043.invalid', '+5561999104311', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7852)');
create function pg_temp.sessao(n int, quando interval default interval '0') returns void language sql as $$
  insert into auth.sessions (id, user_id, created_at, updated_at, refreshed_at)
  values (pg_temp.id(n), pg_temp.id(11), now() - quando, now() - quando, (now() - quando) at time zone 'UTC')
$$;
select pg_temp.sessao(n) from unnest(array[71, 72, 73, 74]) n;

create function pg_temp.registrar(sessao int, token text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', pg_temp.id(11), 'role', 'authenticated', 'session_id', pg_temp.id(sessao))::text, true);
  set local role authenticated;
  perform public.registrar_dispositivo('token-sintetico-1043-' || token, 'ios', '1.2.0');
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
end $$;
create function pg_temp.disp(token text) returns uuid language sql as
  $$ select id from public.dispositivo where token_fcm = 'token-sintetico-1043-' || token $$;
create function pg_temp.sessao_de(token text) returns uuid language sql as
  $$ select sessao_id from public.dispositivo where id = pg_temp.disp(token) $$;
-- Os tokens dos que NÃO recebem, entre todos os da conta.
create function pg_temp.calados() returns text language sql as $$
  select coalesce(string_agg(replace(d.token_fcm, 'token-sintetico-1043-', ''), ' ' order by d.token_fcm), '')
    from public.dispositivo d
   where d.id in (select privado.aparelhos_de_sessao_encerrada(array(select x.id from public.dispositivo x where x.usuario_id = pg_temp.id(11))))
$$;

-- ── A. O registro guarda a sessão ────────────────────────────────────────────
select pg_temp.registrar(71, 'atual');
select is(pg_temp.sessao_de('atual'), pg_temp.id(71), 'A1: o registro guarda a sessão de quem registrou');
select pg_temp.registrar(72, 'atual');
select is(pg_temp.sessao_de('atual'), pg_temp.id(72), 'A2: registrar de novo, noutra sessão, troca a guardada');
select pg_temp.registrar(71, 'atual');
select pg_temp.registrar(73, 'outro');
insert into public.dispositivo (usuario_id, token_fcm, plataforma) values (pg_temp.id(11), 'token-sintetico-1043-antigo', 'android');

-- ── B. Quem recebe ───────────────────────────────────────────────────────────
select is(pg_temp.calados(), '', 'B1: com as sessões abertas, todos recebem, também o registrado antes da coluna');
update auth.sessions set refreshed_at = now() at time zone 'UTC', updated_at = now() where user_id = pg_temp.id(11);
select is(pg_temp.calados(), '', 'B2: renovar o acesso não cala ninguém');
savepoint vencida;
update auth.sessions set not_after = now() - interval '1 minute' where id = pg_temp.id(73);
select is(pg_temp.calados(), 'outro', 'B3: sessão com prazo vencido não recebe');
rollback to savepoint vencida;

-- ── C. Trocar a senha ────────────────────────────────────────────────────────
select privado.concluir_definicao_senha(pg_temp.id(11), pg_temp.id(71));
select is(pg_temp.calados(), 'outro', 'C1: trocar a senha cala o outro aparelho, e não o atual nem o antigo');
select is((select count(*)::int from public.dispositivo where usuario_id = pg_temp.id(11)), 3,
  'C2: o calado continua na tabela até a limpeza');
update privado.recurso set ligado = true where chave = 'chamada_direta';
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('chamada_direta', 'ios', '1.2.0')
  on conflict (recurso, plataforma) do update set versao_minima = excluded.versao_minima;
select ok(not privado.pendencias_para_busca(pg_temp.id(111)) ? 'sem_aparelho_atualizado',
  'C3: quem trocou a senha e segue no aparelho atual continua aparecendo na busca');

-- ── D. A limpeza de sessões paradas solta só o aparelho da sessão que está no prazo ──
select pg_temp.sessao(75, interval '7 months');
select pg_temp.registrar(75, 'parado');
select pg_temp.sessao(78, interval '7 months');
select pg_temp.registrar(78, 'vencido');
update auth.sessions set not_after = now() - interval '1 minute' where id = pg_temp.id(78);
update public.dispositivo set atualizado_em = now() - interval '7 months' where id = pg_temp.disp('parado');
select privado.limpar_trilha_e_sessoes_auth();
select ok(not exists (select 1 from auth.sessions where id in (pg_temp.id(75), pg_temp.id(78))),
  'D1: as duas sessões paradas há 7 meses saem, a no prazo e a vencida');
select ok(pg_temp.sessao_de('parado') is null and pg_temp.sessao_de('vencido') = pg_temp.id(78),
  'D2: o aparelho da sessão no prazo fica solto; o da vencida continua identificado');
select is(pg_temp.calados(), 'outro vencido', 'D3: o solto continua recebendo, e o da vencida continua sem receber');
select is((select atualizado_em from public.dispositivo where id = pg_temp.disp('parado')), now() - interval '7 months',
  'D4: soltar não renova o registro: a data continua a do último registro feito pelo app');
select privado.limpar_dispositivos_inativos();
select is(pg_temp.disp('parado'), null::uuid, 'D5: e o registro solto sai pela limpeza de 60 dias');

-- ── E. Aparelho de sessão encerrada sai depois de 30 dias ────────────────────
select pg_temp.sessao(77);
select pg_temp.registrar(77, 'velho');
select pg_temp.sessao(76);
select pg_temp.registrar(76, 'recente');
delete from auth.sessions where id in (pg_temp.id(77), pg_temp.id(76));
update public.dispositivo set atualizado_em = now() - interval '31 days' where id in (pg_temp.disp('velho'), pg_temp.disp('vencido'), pg_temp.disp('antigo'), pg_temp.disp('atual'));
update public.dispositivo set atualizado_em = now() - interval '29 days' where id in (pg_temp.disp('recente'), pg_temp.disp('outro'));
select privado.limpar_trilha_e_sessoes_auth();
select ok(pg_temp.disp('velho') is null and pg_temp.disp('vencido') is null,
  'E1: sem sessão há mais de 30 dias, o aparelho sai, também o da sessão que venceu');
select ok(pg_temp.disp('recente') is not null and pg_temp.disp('outro') is not null, 'E2: com 29 dias, fica');
select ok(pg_temp.disp('antigo') is not null, 'E3: sem sessão guardada, não é tocado');
select ok(pg_temp.disp('atual') is not null, 'E4: com a sessão aberta, fica, por mais antigo que seja o registro');

-- ── F. Sem enxergar as sessões, nada sai ─────────────────────────────────────
create role zz_1043_sem_bypass nologin;
grant zz_1043_sem_bypass to postgres;
grant usage, create on schema privado to zz_1043_sem_bypass;
grant execute on function privado.agora() to zz_1043_sem_bypass;
grant execute on function privado.registrar_falha_execucao(text, text, jsonb) to zz_1043_sem_bypass;
grant select, update, delete on public.dispositivo to zz_1043_sem_bypass;
-- Lê as tabelas do Auth, mas sem passar pela RLS delas: não enxerga sessão nenhuma.
grant pg_read_all_data to zz_1043_sem_bypass;
create policy zz_1043 on public.dispositivo for all to zz_1043_sem_bypass using (true);
update public.dispositivo set atualizado_em = now() - interval '31 days' where usuario_id = pg_temp.id(11);
alter function privado.limpar_trilha_e_sessoes_auth(integer, integer) owner to zz_1043_sem_bypass;
create temp table antes as select count(*)::int as n from public.dispositivo;
select privado.limpar_trilha_e_sessoes_auth();
select is((select count(*)::int from public.dispositivo), (select n from antes),
  'F1: dono que não enxerga as sessões não apaga aparelho nenhum');
select is(pg_temp.calados(), 'outro recente', 'F2: há aparelhos de sessão encerrada a calar');
grant select on public.dispositivo to zz_1043_sem_bypass;
alter function privado.aparelhos_de_sessao_encerrada(uuid[]) owner to zz_1043_sem_bypass;
select is(pg_temp.calados(), '', 'F3: e, sem enxergar as sessões, o envio não cala ninguém');
alter function privado.aparelhos_de_sessao_encerrada(uuid[]) owner to postgres;
alter function privado.limpar_trilha_e_sessoes_auth(integer, integer) owner to postgres;

-- ── G. Permissões ────────────────────────────────────────────────────────────
select ok(not has_function_privilege('anon', 'privado.aparelhos_de_sessao_encerrada(uuid[])', 'execute'), 'G1: anônimo não chama a conferência');
select ok(not has_function_privilege('authenticated', 'privado.aparelhos_de_sessao_encerrada(uuid[])', 'execute'),
  'G2: conta não chama a conferência');
select ok(has_function_privilege('service_role', 'privado.aparelhos_de_sessao_encerrada(uuid[])', 'execute'), 'G3: o envio chama');
select is((select confrelid::regclass::text from pg_constraint where conrelid = 'public.dispositivo'::regclass and contype = 'f'
             and confrelid = 'auth.sessions'::regclass), null::text, 'G4: nenhuma chave estrangeira para as sessões do Auth');

select * from finish();
rollback;
