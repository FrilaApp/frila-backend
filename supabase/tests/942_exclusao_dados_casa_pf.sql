-- Testes pgTAP da anonimização de dados da casa PF sem membros após 15 dias (migração 20261223050000).
begin;
select plan(29);

-- ── 1. Privilégios da função auxiliar ─────────────────────────────────────────
select ok(
  not has_function_privilege('public', 'privado.limpar_casas_pf_sem_membros(integer)', 'execute')
  and not has_function_privilege('authenticated', 'privado.limpar_casas_pf_sem_membros(integer)', 'execute')
  and has_function_privilege('service_role', 'privado.limpar_casas_pf_sem_membros(integer)', 'execute'),
  '1. privado.limpar_casas_pf_sem_membros(integer) é executável somente por service_role'
);

-- ── Setup: 6 contas (4 contratantes, 1 convidado, 1 profissional) + 4 casas ───
do $$
declare
  v_t0          timestamptz := '2026-12-01 12:00:00+00'::timestamptz;
  v_u_pf_solo   uuid := 'a0000000-0000-4000-8000-000000000942';
  v_u_cnpj_solo uuid := 'a0000000-0000-4000-8000-000000000943';
  v_u_pf_sai    uuid := 'a0000000-0000-4000-8000-000000000944';
  v_u_pf_fica   uuid := 'a0000000-0000-4000-8000-000000000945';
  v_u_convidado uuid := 'a0000000-0000-4000-8000-000000000946';
  v_u_prof      uuid := 'a0000000-0000-4000-8000-000000000947';
  v_prof_id     uuid := 'b0000000-0000-4000-8000-000000000947';
  v_e_pf_solo   uuid := 'e0000000-0000-4000-8000-000000000942';
  v_e_cnpj_solo uuid := 'e0000000-0000-4000-8000-000000000943';
  v_e_pf_dois   uuid := 'e0000000-0000-4000-8000-000000000944';
  v_e_pf_orfa   uuid := 'e0000000-0000-4000-8000-000000000945';
  v_funcao_id   uuid;
  v_vaga_id     uuid := 'f0000000-0000-4000-8000-000000000942';
  v_pos_id      uuid := 'f1000000-0000-4000-8000-000000000942';
  v_turno_id    uuid := 'f2000000-0000-4000-8000-000000000942';
  v_midia_id    uuid := 'f3000000-0000-4000-8000-000000000942';
begin
  insert into privado.ambiente (id, eh_teste) values (true, true)
  on conflict (id) do update set eh_teste = true;
  perform set_config('frila.agora', v_t0::text, true);

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (v_u_pf_solo,   'pf-solo-942@frila.test',   v_t0, 'authenticated', 'authenticated'),
    (v_u_cnpj_solo, 'cnpj-solo-942@frila.test', v_t0, 'authenticated', 'authenticated'),
    (v_u_pf_sai,    'pf-sai-942@frila.test',    v_t0, 'authenticated', 'authenticated'),
    (v_u_pf_fica,   'pf-fica-942@frila.test',   v_t0, 'authenticated', 'authenticated'),
    (v_u_convidado, 'conv-942@frila.test',      v_t0, 'authenticated', 'authenticated'),
    (v_u_prof,      'prof-942@frila.test',      v_t0, 'authenticated', 'authenticated');

  insert into public.usuario (id, perfil, nome, email, nascimento, termos_aceite_em, termos_versao) values
    (v_u_pf_solo,   'contratante',  'Dona PF Solo',       'pf-solo-942@frila.test',   '1990-01-01', v_t0, '2026-11-16'),
    (v_u_cnpj_solo, 'contratante',  'Dono CNPJ Solo',     'cnpj-solo-942@frila.test', '1990-01-01', v_t0, '2026-11-16'),
    (v_u_pf_sai,    'contratante',  'Sócio PF Que Sai',   'pf-sai-942@frila.test',    '1990-01-01', v_t0, '2026-11-16'),
    (v_u_pf_fica,   'contratante',  'Sócio PF Que Fica',  'pf-fica-942@frila.test',   '1990-01-01', v_t0, '2026-11-16'),
    (v_u_convidado, 'contratante',  'Convidado 942',      'conv-942@frila.test',      '1990-01-01', v_t0, '2026-11-16'),
    (v_u_prof,      'profissional', 'Profissional 942',   'prof-942@frila.test',      '1990-01-01', v_t0, '2026-11-16');

  insert into public.profissional (id, usuario_id, ponto_base) values
    (v_prof_id, v_u_prof, extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8825, -15.7942), 4326)::extensions.geography);

  -- 4 casas: PF solo (94211122290), CNPJ solo (94211122000170), PF com 2 membros (94233344407), PF órfã antiga (94255566607)
  insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa, aval_positivas, aval_total) values
    (v_e_pf_solo,   'Casa PF da Maria',  '94211122290',    'servico_domestico', 'SQN 308 Bloco B Ap 101', extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8825, -15.7942), 4326)::extensions.geography, 'Plano Piloto', 3, 4),
    (v_e_cnpj_solo, 'Bar CNPJ do João',  '94211122000170', 'food_service',      'CLS 405 Bloco A Loja 2', extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8900, -15.8100), 4326)::extensions.geography, 'Plano Piloto', 1, 1),
    (v_e_pf_dois,   'Casa PF Compart.',  '94233344407',    'servico_domestico', 'SQS 204 Bloco C Ap 202', extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8850, -15.8050), 4326)::extensions.geography, 'Plano Piloto', 0, 0),
    (v_e_pf_orfa,   'Casa PF Órfã Ant.', '94255566607',    'servico_domestico', 'SQN 102 Bloco D Ap 303', extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8800, -15.7900), 4326)::extensions.geography, 'Plano Piloto', 0, 0);

  insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
    (v_u_pf_solo,   v_e_pf_solo,   'administrador'),
    (v_u_cnpj_solo, v_e_cnpj_solo, 'administrador'),
    (v_u_pf_sai,    v_e_pf_dois,   'administrador'),
    (v_u_pf_fica,   v_e_pf_dois,   'administrador');

  -- Convite pendente na casa PF solo (antes da exclusão)
  insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em) values
    (v_e_pf_solo, 'conv-942@frila.test', 'operador', v_u_pf_solo,
     encode(sha256(convert_to('token-pendente-942', 'UTF8')), 'hex'),
     v_t0 + interval '7 days');

  -- Foto/logo aprovada na casa PF solo
  insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values
    (v_midia_id, v_u_pf_solo, v_e_pf_solo, 'estabelecimento', 'foto_perfil',
     'estabelecimentos/' || v_e_pf_solo::text || '/logo-942.jpg', 'image/jpeg', 12345, 'aprovada');

  -- Vaga + posição + turno verificado + avaliação na casa PF solo (histórico de 5 anos)
  select id into v_funcao_id from public.funcao limit 1;
  insert into public.vaga (id, estabelecimento_id, funcao_id, posicoes, inclui_refeicao, inclui_transporte,
                           exige_material_proprio, modo, chave_cliente, local, ponto, regiao_administrativa,
                           inicio_em, fim_em, valor_centavos, responsavel_local, estado, publicado_por)
  values (v_vaga_id, v_e_pf_solo, v_funcao_id, 1, false, false, false, 'urgencia', gen_random_uuid(),
          'SQN 308 Bloco B Ap 101',
          extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8825, -15.7942), 4326)::extensions.geography,
          'Plano Piloto', v_t0 - interval '3 days', v_t0 - interval '3 days' + interval '6 hours',
          20000, 'Maria', 'encerrada', v_u_pf_solo);

  insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
  values (v_pos_id, v_vaga_id, v_t0 - interval '3 days', v_t0 - interval '3 days' + interval '6 hours',
          'cumprida', v_prof_id, v_t0 - interval '4 days');

  insert into public.turno (id, posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, checkout_em, checkout_distancia_m, verificacao, valor_acordado_centavos)
  values (v_turno_id, v_pos_id, v_t0 - interval '3 days', 'geolocalizado', 15, v_t0 - interval '3 days' + interval '6 hours', 15, 'verificado', 20000);

  insert into public.avaliacao (turno_id, autor_id, alvo_tipo, alvo_id, resposta)
  values (v_turno_id, v_u_prof, 'estabelecimento', v_e_pf_solo, true);

  -- Exclui: PF solo, CNPJ solo e um dos dois administradores da casa compartilhada
  perform privado.excluir_conta(v_u_pf_solo);
  perform privado.excluir_conta(v_u_cnpj_solo);
  perform privado.excluir_conta(v_u_pf_sai);
end $$;

-- ── 2. Imediatamente após excluir_conta: marcação e convites ──────────────────
select is(
  (select sem_membros_em from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000942'),
  '2026-12-01 12:00:00+00'::timestamptz,
  '2. excluir_conta grava sem_membros_em na casa PF cujo último membro saiu'
);

select is(
  (select sem_membros_em from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000943'),
  '2026-12-01 12:00:00+00'::timestamptz,
  '3. excluir_conta também grava sem_membros_em na casa CNPJ sem membros (mas limpeza não a anonimiza)'
);

select is(
  (select sem_membros_em from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000944'),
  null::timestamptz,
  '4. casa PF que ainda tem outro membro fica com sem_membros_em nulo'
);

select ok(
  (select expira_em <= '2026-12-01 12:00:00+00'::timestamptz
     from privado.convite_membro
    where estabelecimento_id = 'e0000000-0000-4000-8000-000000000942'),
  '5. convite pendente da casa sem membros é expirado na exclusão'
);

-- Mesmo se existir um convite com expira_em futuro numa casa com sem_membros_em preenchido, aceitar_convite_membro recusa.
insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em) values
  ('e0000000-0000-4000-8000-000000000942', 'conv-942@frila.test', 'operador', 'a0000000-0000-4000-8000-000000000945',
   encode(sha256(convert_to('token-forcado-942', 'UTF8')), 'hex'),
   '2026-12-10 12:00:00+00'::timestamptz);

select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000946', true);
select set_config('request.jwt.claims', '{"sub":"a0000000-0000-4000-8000-000000000946","role":"authenticated"}', true);
select throws_like(
  $$select public.aceitar_convite_membro('token-forcado-942')$$,
  '%convite_invalido%',
  '6. aceitar_convite_membro recusa convite em casa com sem_membros_em não nulo'
);

-- ── 3. Aos 14 dias: NENHUMA casa é anonimizada ────────────────────────────────
select set_config('frila.agora', '2026-12-15 11:59:59+00', true);
select is(
  privado.limpar_casas_pf_sem_membros(15),
  0,
  '7. aos 14 dias (1 segundo antes de 15d), limpar_casas_pf_sem_membros(15) retorna 0'
);

select ok(
  (select nome = 'Casa PF da Maria' and documento = '94211122290' and anonimizado_em is null
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000942'),
  '8. aos 14 dias, casa PF solo continua intocada'
);

-- ── 4. Aos 15 dias: limpar_contas_anonimizadas(15) anonimiza SÓ a casa PF solo ─
select set_config('frila.agora', '2026-12-16 12:00:00+00', true);
select ok(
  privado.limpar_contas_anonimizadas(15) >= 0,
  '9. limpar_contas_anonimizadas(15) executa aos 15 dias'
);

select is(
  (select nome from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000942'),
  'Conta encerrada',
  '10. aos 15 dias, nome da casa PF solo vira Conta encerrada'
);

select ok(
  (select documento is null and ponto is null and endereco = '[removido por exclusão de conta]' and anonimizado_em = '2026-12-16 12:00:00+00'::timestamptz
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000942'),
  '11. aos 15 dias, documento e ponto da casa PF solo viram NULL, endereco vira marcador neutro e anonimizado_em é gravado'
);

select is(
  (select count(*) from privado.convite_membro where estabelecimento_id = 'e0000000-0000-4000-8000-000000000942'),
  0::bigint,
  '12. convites da casa PF anonimizada são removidos aos 15 dias'
);

select ok(
  (select estado = 'removida' and motivo_recusa is null
     from privado.midia where id = 'f3000000-0000-4000-8000-000000000942')
  and exists (
    select 1 from pgmq.q_expurgo_midia q
     where q.message ->> 'verificacao_id' = 'f3000000-0000-4000-8000-000000000942'
  ),
  '13. foto/logo da casa PF vira removida e entra na fila expurgo_midia'
);

select is(
  (select count(*) from privado.identificador_documento where estabelecimento_id = 'e0000000-0000-4000-8000-000000000942'),
  0::bigint,
  '14. privado.identificador_documento não retém registro da casa PF anonimizada'
);

-- ── 5. O que NÃO pode ser tocado: CNPJ, casa com membro, órfã antiga, histórico ─
select ok(
  (select nome = 'Bar CNPJ do João' and documento = '94211122000170' and endereco = 'CLS 405 Bloco A Loja 2'
      and ponto is not null and anonimizado_em is null
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000943'),
  '15. casa com CNPJ fica intocada mesmo após 15 dias sem membros'
);

select ok(
  (select nome = 'Casa PF Compart.' and documento = '94233344407' and endereco = 'SQS 204 Bloco C Ap 202'
      and ponto is not null and sem_membros_em is null and anonimizado_em is null
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000944'),
  '16. casa PF com outro membro fica intocada'
);

select ok(
  (select nome = 'Casa PF Órfã Ant.' and documento = '94255566607' and ponto is not null and anonimizado_em is null
     from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000945'),
  '17. casa PF órfã antiga (sem sem_membros_em) não é anonimizada automaticamente'
);

select ok(
  (select local = 'SQN 308 Bloco B Ap 101' from public.vaga where id = 'f0000000-0000-4000-8000-000000000942')
  and exists (select 1 from public.turno where id = 'f2000000-0000-4000-8000-000000000942' and verificacao = 'verificado')
  and exists (select 1 from public.avaliacao where turno_id = 'f2000000-0000-4000-8000-000000000942' and resposta)
  and (select aval_positivas = 4 and aval_total = 5 from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000942'),
  '18. vaga.local, turno verificado, avaliação e reputação da casa PF permanecem intactos'
);

-- ── 6. Idempotência: rodar de novo não muda nada ──────────────────────────────
select set_config('frila.agora', '2026-12-17 12:00:00+00', true);
select is(
  privado.limpar_casas_pf_sem_membros(15),
  0,
  '19. segunda execução de limpar_casas_pf_sem_membros(15) retorna 0'
);

select is(
  (select anonimizado_em from public.estabelecimento where id = 'e0000000-0000-4000-8000-000000000942'),
  '2026-12-16 12:00:00+00'::timestamptz,
  '20. segunda execução não altera anonimizado_em'
);

select is(
  (select count(*) from pgmq.q_expurgo_midia q where q.message ->> 'verificacao_id' = 'f3000000-0000-4000-8000-000000000942' and q.vt <= clock_timestamp()),
  1::bigint,
  '21. segunda execução não duplica mensagem na fila expurgo_midia'
);

-- ── 7. Leitores e liberação do CPF para novo cadastro ─────────────────────────
select is(
  privado.estabelecimento_publico('e0000000-0000-4000-8000-000000000942') ->> 'nome',
  'Conta encerrada',
  '22. privado.estabelecimento_publico devolve Conta encerrada'
);

select is(
  (select public.vaga_publica('f0000000-0000-4000-8000-000000000942') ->> 'estabelecimento_nome'),
  null::text,
  '23. public.vaga_publica devolve estabelecimento_nome nulo para casa PF anonimizada'
);

-- CPF liberado: outro contratante consegue cadastrar nova casa com o mesmo CPF 94211122290
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000946', true);
select set_config('request.jwt.claims', '{"sub":"a0000000-0000-4000-8000-000000000946","role":"authenticated"}', true);
select ok(
  (public.cadastrar_estabelecimento(
     'Nova Casa PF',
     '94211122290',
     'servico_domestico',
     'SQN 205 Bloco A',
     '{"latitude": -15.79, "longitude": -47.88}'::jsonb,
     'Plano Piloto'
   ) ->> 'id') is not null,
  '24. CPF da casa PF anonimizada fica livre para novo cadastro em cadastrar_estabelecimento'
);

-- 25. Turno antigo da casa PF anonimizada continua legível em public.meus_turnos
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000947', true);
select set_config('request.jwt.claims', '{"sub":"a0000000-0000-4000-8000-000000000947","role":"authenticated"}', true);
select ok(
  (
    with item as (
      select elem as t
        from jsonb_array_elements(
          public.meus_turnos('2026-11-01 00:00:00+00'::timestamptz, '2026-12-31 00:00:00+00'::timestamptz)
        ) as elem
       where elem ->> 'id' = 'f2000000-0000-4000-8000-000000000942'
    )
    select exists (
      select 1
        from item
       where coalesce(t -> 'vaga' ->> 'funcao', '') <> ''
         and (t -> 'vaga' ->> 'inicio_em')::timestamptz = '2026-11-28 12:00:00+00'::timestamptz
         and (t -> 'vaga' ->> 'fim_em')::timestamptz = '2026-11-28 18:00:00+00'::timestamptz
         and (t -> 'vaga' ->> 'valor_centavos')::bigint = 20000
         and (t ->> 'valor_acordado_centavos')::bigint = 20000
         and t -> 'vaga' ->> 'local' = 'SQN 308 Bloco B Ap 101'
         and t -> 'contraparte' ->> 'nome' = 'Conta encerrada'
         and (t -> 'avaliacao' ->> 'resposta')::boolean = true
         and (t -> 'contraparte' -> 'reputacao' ->> 'positivas')::int = 4
         and (t -> 'contraparte' -> 'reputacao' ->> 'total')::int = 5
    )
  ),
  '25. turno antigo da casa PF anonimizada continua legível em public.meus_turnos (função, data, valor, local, avaliação, reputação e nome Conta encerrada)'
);

-- 26. Ordem canônica de travas (evita deadlock 40P01 entre excluir_conta e aceitar_convite_membro)
select ok(
  (
    select strpos(s, 'from public.estabelecimento e') > 0
       and strpos(s, 'order by e.id for no key update') > 0
       and strpos(s, 'order by e.id for no key update') < strpos(s, 'order by g.id for update')
      from (
        select regexp_replace(lower(prosrc), '\s+', ' ', 'g') as s
          from pg_proc
         where oid = 'privado.excluir_conta(uuid)'::regprocedure
      ) f
  )
  and (
    select strpos(s, 'from public.estabelecimento e where e.id = v_estab_id for no key update') > 0
       and strpos(s, 'from public.estabelecimento e where e.id = v_estab_id for no key update')
           < strpos(s, 'update privado.convite_membro set usado_em')
      from (
        select regexp_replace(lower(prosrc), '\s+', ' ', 'g') as s
          from pg_proc
         where oid = 'public.aceitar_convite_membro(text)'::regprocedure
      ) f
  ),
  '26. excluir_conta e aceitar_convite_membro travam public.estabelecimento FOR NO KEY UPDATE antes de vaga/convite_membro'
);

-- 27-29. Cobertura de comportamento da restrição estabelecimento_anonimizacao_coerente (mutação)
select throws_ok(
  $$update public.estabelecimento set documento = null where id = 'e0000000-0000-4000-8000-000000000944'$$,
  '23514',
  null,
  '27. casa não anonimizada não pode ter documento nulo (estabelecimento_anonimizacao_coerente)'
);

select throws_ok(
  $$update public.estabelecimento set ponto = null where id = 'e0000000-0000-4000-8000-000000000944'$$,
  '23514',
  null,
  '28. casa não anonimizada não pode ter ponto nulo (estabelecimento_anonimizacao_coerente)'
);

select throws_ok(
  $$update public.estabelecimento set anonimizado_em = '2026-12-16 12:00:00+00'::timestamptz where id = 'e0000000-0000-4000-8000-000000000943'$$,
  '23514',
  null,
  '29. casa marcada como anonimizada não pode manter documento/ponto preenchidos (estabelecimento_anonimizacao_coerente)'
);

select * from finish();
rollback;
