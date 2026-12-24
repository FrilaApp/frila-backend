-- Testes pgTAP da marcação de casas PF já órfãs antes da 20261223050000 (migração 20261223060000).
begin;
select plan(18);

-- ── 1. Privilégios e ordem de travas ──────────────────────────────────────────
select ok(
  not has_function_privilege('public', 'privado.marcar_casas_pf_orfas_anteriores()', 'execute')
  and not has_function_privilege('authenticated', 'privado.marcar_casas_pf_orfas_anteriores()', 'execute')
  and has_function_privilege('service_role', 'privado.marcar_casas_pf_orfas_anteriores()', 'execute'),
  '1. privado.marcar_casas_pf_orfas_anteriores() é executável somente por service_role'
);

select ok(
  (
    select strpos(s, 'order by e.id for no key update of e') > 0
       and strpos(s, 'order by e.id for no key update of e') < strpos(s, 'update public.estabelecimento set sem_membros_em')
       and strpos(s, 'update public.estabelecimento set sem_membros_em') < strpos(s, 'update privado.convite_membro')
      from (
        select regexp_replace(lower(prosrc), '\s+', ' ', 'g') as s
          from pg_proc
         where oid = 'privado.marcar_casas_pf_orfas_anteriores()'::regprocedure
      ) f
  ),
  '2. marcar_casas_pf_orfas_anteriores segue ordem estabelecimento (ORDER BY id FOR NO KEY UPDATE) -> convite_membro'
);

-- A migração precisa EXECUTAR a marcação, não só criar a função. O resto deste arquivo chama a função
-- direto e ficaria verde sem a chamada; aqui lemos as instruções que a CLI guardou ao aplicá-la.
select ok(
  exists (
    select 1
      from supabase_migrations.schema_migrations m, unnest(m.statements) s
     where m.version = '20261223060000'
       and s ~ '(^|\n)select privado\.marcar_casas_pf_orfas_anteriores\(\)'
  ),
  '3. a migração 20261223060000 executa marcar_casas_pf_orfas_anteriores()'
);

-- ── Setup: 5 casas (PF órfã, CNPJ órfã, PF com membro, PF já marcada, PF já anonimizada) ─
do $$
declare
  v_t0            timestamptz := '2026-12-23 15:00:00+00'::timestamptz;
  v_t_anterior    timestamptz := '2026-12-10 10:00:00+00'::timestamptz;
  v_t_anon        timestamptz := '2026-12-20 10:00:00+00'::timestamptz;
  v_u_membro      uuid := 'a0000000-0000-4000-8000-000000000943';
  v_u_convidado   uuid := 'a0000000-0000-4000-8000-000000000944';
  v_e_pf_orfa     uuid := 'e0000000-0000-4000-8000-000000000943';
  v_e_cnpj_orfa   uuid := 'e0000000-0000-4000-8000-000000000944';
  v_e_pf_membro   uuid := 'e0000000-0000-4000-8000-000000000945';
  v_e_pf_marcada  uuid := 'e0000000-0000-4000-8000-000000000946';
  v_e_pf_anon     uuid := 'e0000000-0000-4000-8000-000000000947';
begin
  insert into privado.ambiente (id, eh_teste) values (true, true)
  on conflict (id) do update set eh_teste = true;
  perform set_config('frila.agora', v_t0::text, true);

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (v_u_membro,    'membro-943@frila.test',    v_t0, 'authenticated', 'authenticated'),
    (v_u_convidado, 'convidado-943@frila.test', v_t0, 'authenticated', 'authenticated');

  insert into public.usuario (id, perfil, nome, email, nascimento, termos_aceite_em, termos_versao) values
    (v_u_membro,    'contratante', 'Membro Ativo 943', 'membro-943@frila.test',    '1990-01-01', v_t0, '2026-11-16'),
    (v_u_convidado, 'contratante', 'Convidado 943',    'convidado-943@frila.test', '1990-01-01', v_t0, '2026-11-16');

  insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa, sem_membros_em, anonimizado_em) values
    (v_e_pf_orfa,    'Casa PF Órfã 943',     '94311122217',    'servico_domestico', 'SQN 301 Bloco A', extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8825, -15.7942), 4326)::extensions.geography, 'Plano Piloto', null,         null),
    (v_e_cnpj_orfa,  'Bar CNPJ Órfão 943',   '94311122000142', 'food_service',      'CLS 302 Loja 1',  extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8900, -15.8100), 4326)::extensions.geography, 'Plano Piloto', null,         null),
    (v_e_pf_membro,  'Casa PF Com Membro',   '94322233376',    'servico_domestico', 'SQS 105 Bloco B', extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8850, -15.8050), 4326)::extensions.geography, 'Plano Piloto', null,         null),
    (v_e_pf_marcada, 'Casa PF Já Marcada',   '94333344425',    'servico_domestico', 'SQN 205 Bloco C', extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8800, -15.7900), 4326)::extensions.geography, 'Plano Piloto', v_t_anterior, null),
    (v_e_pf_anon,    'Conta encerrada',      null,             'servico_domestico', '[removido por exclusão de conta]', null, 'Plano Piloto', v_t_anterior, v_t_anon);

  insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
    (v_u_membro, v_e_pf_membro, 'administrador');

  -- Convite pendente na casa PF órfã e na casa CNPJ órfã
  insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em) values
    (v_e_pf_orfa,   'convidado-943@frila.test', 'operador', v_u_membro,
     encode(sha256(convert_to('tok-pf-orfa-943', 'UTF8')), 'hex'),
     v_t0 + interval '7 days'),
    (v_e_cnpj_orfa, 'convidado-943@frila.test', 'operador', v_u_membro,
     encode(sha256(convert_to('tok-cnpj-orfa-943', 'UTF8')), 'hex'),
     v_t0 + interval '7 days');
end $$;

-- ── 2. Execução da marcação: marca só a PF órfã, sem apagar nem anonimizar ────
select is(
  privado.marcar_casas_pf_orfas_anteriores(),
  1,
  '4. marcar_casas_pf_orfas_anteriores() marca exatamente 1 casa (só a PF órfã sem marca)'
);

select ok(
  (select sem_membros_em = '2026-12-23 15:00:00+00'::timestamptz
      and anonimizado_em is null
      and nome = 'Casa PF Órfã 943'
      and documento = '94311122217'
      and endereco = 'SQN 301 Bloco A'
      and ponto is not null
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000943'),
  '5. casa PF órfã recebe sem_membros_em = agora e mantém dados intactos (não anonimiza na migração)'
);

select ok(
  (select expira_em <= '2026-12-23 15:00:00+00'::timestamptz
     from privado.convite_membro where estabelecimento_id = 'e0000000-0000-4000-8000-000000000943'),
  '6. convite pendente da casa PF órfã é expirado na marcação'
);

select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000944', true);
select set_config('request.jwt.claims', '{"sub":"a0000000-0000-4000-8000-000000000944","role":"authenticated"}', true);
select throws_like(
  $$select public.aceitar_convite_membro('tok-pf-orfa-943')$$,
  '%convite_invalido%',
  '7. aceitar_convite_membro recusa convite da casa PF órfã marcada'
);

-- ── 3. O que NÃO pode ser tocado: CNPJ órfã, PF com membro, já marcada, já anonimizada ─
select ok(
  (select sem_membros_em is null and anonimizado_em is null and documento = '94311122000142'
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000944')
  and (select expira_em > '2026-12-23 15:00:00+00'::timestamptz
         from privado.convite_membro where estabelecimento_id = 'e0000000-0000-4000-8000-000000000944'),
  '8. casa CNPJ órfã e convite dela permanecem intocados'
);

select ok(
  (select sem_membros_em is null and anonimizado_em is null and documento = '94322233376'
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000945'),
  '9. casa PF com membro ativo permanece intocada'
);

select is(
  (select sem_membros_em from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000946'),
  '2026-12-10 10:00:00+00'::timestamptz,
  '10. casa PF já marcada mantém a data sem_membros_em original'
);

select ok(
  (select sem_membros_em = '2026-12-10 10:00:00+00'::timestamptz
      and anonimizado_em = '2026-12-20 10:00:00+00'::timestamptz
      and documento is null and ponto is null
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000947'),
  '11. casa PF já anonimizada permanece intocada'
);

-- ── 4. Idempotência: rodar de novo em outra data não muda sem_membros_em ──────
select set_config('frila.agora', '2026-12-25 15:00:00+00', true);
select is(
  privado.marcar_casas_pf_orfas_anteriores(),
  0,
  '12. segunda execução de marcar_casas_pf_orfas_anteriores() retorna 0'
);

select is(
  (select sem_membros_em from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000943'),
  '2026-12-23 15:00:00+00'::timestamptz,
  '13. segunda execução não altera sem_membros_em da casa PF órfã'
);

-- ── 5. Prazo de carência: 14 dias intocada, 15 dias anonimizada pela rotina existente ─
select set_config('frila.agora', '2027-01-06 15:00:00+00', true); -- +14 dias exatos
select is(
  privado.limpar_casas_pf_sem_membros(15),
  1,
  '14. aos 14 dias, só a casa já marcada em 10/12 é anonimizada; a de 23/12 não'
);

select ok(
  (select nome = 'Casa PF Órfã 943' and documento = '94311122217' and anonimizado_em is null
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000943'),
  '15. aos 14 dias da marcação, casa PF órfã continua intocada'
);

select set_config('frila.agora', '2027-01-07 15:00:00+00', true); -- +15 dias exatos
select is(
  privado.limpar_casas_pf_sem_membros(15),
  1,
  '16. aos 15 dias da marcação, limpar_casas_pf_sem_membros(15) anonimiza a casa PF órfã'
);

select ok(
  (select nome = 'Conta encerrada'
      and documento is null
      and endereco = '[removido por exclusão de conta]'
      and ponto is null
      and anonimizado_em = '2027-01-07 15:00:00+00'::timestamptz
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000943')
  and (select count(*) from privado.convite_membro where estabelecimento_id = 'e0000000-0000-4000-8000-000000000943') = 0,
  '17. aos 15 dias, casa PF órfã é anonimizada e convites dela são removidos'
);

select ok(
  (select sem_membros_em is null and anonimizado_em is null and documento = '94311122000142'
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000944')
  and (select sem_membros_em is null and anonimizado_em is null and documento = '94322233376'
         from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000945'),
  '18. mesmo após 15 dias, casa CNPJ órfã e casa PF com membro permanecem intocadas'
);

select * from finish();
rollback;
