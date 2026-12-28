-- 974_motivo_de_saude_fica_de_fora.sql
--
-- "Problema de saúde", com ou sem detalhe, vale "Imprevisto pessoal": ao gravar o cancelamento e no painel da casa (20261224247000).
--   41 a 45  turnos futuros da casa 21, um por formato que os aplicativos mandam      46  cancelado antes, com o texto antigo gravado
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-974';
select plan(18);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97400000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);

-- ── A. A troca ────────────────────────────────────────────────────────────────
select is(privado.motivo_sem_saude(m), 'Imprevisto pessoal', 'A' || n || ' ' || d)
  from (values (1, 'Problema de saúde', 'só a frase, como manda o Android'),
               (2, 'Problema de saúde: detalhe sintético', 'com o detalhe depois dos dois-pontos, como manda o iPhone'),
               (3, 'problema de saude', 'sem acento e em minúscula'),
               (4, 'PROBLEMA DE SAÚDE: DETALHE', 'em maiúscula'),
               (5, E'Problema de sau\u0301de: detalhe', 'com o acento em separado'),
               (6, '  Problema  de saúde na família', 'com espaços e outro final')) x(n, m, d) order by n;
select is(privado.motivo_sem_saude(m), m, 'A' || n || ' ' || d)
  from (values (7, 'Dificuldade de transporte / deslocamento', 'outro motivo volta como veio'),
               (8, 'Problema no estabelecimento', 'e o que só começa parecido também'),
               (9, null, 'e o nulo continua nulo'),
               (10, 'Imprevisto na família, não é problema de saúde', 'e a frase no meio do texto fica como veio')) x(n, m, d) order by n;
select ok(not has_function_privilege('authenticated', 'privado.motivo_sem_saude(text)', 'execute') and not has_function_privilege('anon', 'privado.motivo_sem_saude(text)', 'execute'),
  'A11 a função é só do servidor');

-- ── B. Ao gravar ──────────────────────────────────────────────────────────────
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c974-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 974', '97400000000121', 'food_service', 'Rua Sintética 974', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7852)');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-20 21:00+00'::timestamptz + (n - 41) * interval '1 day',
       '2027-01-21 02:00+00'::timestamptz + (n - 41) * interval '1 day', 'Rua Sintética 974', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(1), 'preenchida' from generate_series(41, 46) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(400 + n), pg_temp.id(n), g.inicio_em, g.fim_em, case when n = 46 then 'cancelada' else 'confirmada' end::public.estado_posicao, pg_temp.id(111), '2027-01-08 21:00+00'
  from generate_series(41, 46) n join public.vaga g on g.id = pg_temp.id(n);
insert into public.turno (posicao_id, valor_acordado_centavos) select pg_temp.id(400 + n), 15000 from generate_series(41, 46) n;
insert into public.ocorrencia (tipo, posicao_id, usuario_id, autor_id, motivo) values ('cancelamento', pg_temp.id(446), pg_temp.id(11), pg_temp.id(11), 'Problema de saúde: detalhe antigo');

create function pg_temp.cancelar(conta int, p int, m text) returns text language plpgsql as $$
declare
  r jsonb;
  v_pos uuid := pg_temp.id(p);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    r := public.cancelar_posicao(v_pos, m);
  exception when sqlstate 'PGRST' then
    r := sqlerrm::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return coalesce(r ->> 'code', 'ok');
end $$;
select is(pg_temp.cancelar(11, 441, 'Problema de saúde') || ' ' || pg_temp.cancelar(11, 442, ' Problema de saúde: detalhe sintético') || ' ' ||
          pg_temp.cancelar(11, 443, 'problema de saude') || ' ' || pg_temp.cancelar(11, 444, 'Outro compromisso') || ' ' || pg_temp.cancelar(1, 445, 'Problema de saúde da equipe'),
  'ok ok ok ok ok', 'B1 os cinco cancelamentos passam, os do profissional e o da casa');
select is((select array_agg(o.motivo order by o.posicao_id) from public.ocorrencia o where o.tipo = 'cancelamento' and o.posicao_id between pg_temp.id(441) and pg_temp.id(445)),
  array['Imprevisto pessoal', 'Imprevisto pessoal', 'Imprevisto pessoal', 'Outro compromisso', 'Imprevisto pessoal'], 'B2 o motivo de saúde e o detalhe não chegam a ser gravados');
select is(pg_temp.cancelar(11, 441, '  '), 'campo_obrigatorio', 'B3 e o motivo continua obrigatório');

-- ── C. No painel ──────────────────────────────────────────────────────────────
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(1), 'role', 'authenticated')::text, true);
create temp table motivos as
select v -> 'vaga' ->> 'id' as vaga, p -> 'cancelamento' ->> 'motivo' as motivo
  from jsonb_array_elements(public.painel_estabelecimento(pg_temp.id(21), '2027-01-01', '2027-02-01') -> 'vagas') v, jsonb_array_elements(v -> 'posicoes') p
 where p -> 'cancelamento' <> 'null'::jsonb;
select set_config('request.jwt.claims', '{}', true);
select is((select motivo from motivos where vaga = pg_temp.id(46)::text), 'Imprevisto pessoal', 'C1 a casa lê o motivo neutro também no cancelamento antigo');
select is((select motivo from motivos where vaga = pg_temp.id(44)::text), 'Outro compromisso', 'C2 os outros motivos seguem iguais');
select is((select count(*)::int from motivos where motivo ~* 'sa[uú]de|detalhe'), 0, 'C3 e nenhum detalhe sai no painel');
select is((select motivo from public.ocorrencia where posicao_id = pg_temp.id(446)), 'Problema de saúde: detalhe antigo', 'C4 o texto já gravado não muda');
select * from finish();
rollback;
