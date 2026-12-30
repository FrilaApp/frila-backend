-- 786_matriz_autorizacao_papeis_rpc.sql
--
-- Matriz exaustiva de autorizacao Papel x RPC cobrindo as 57 rotinas publicas do Frila:
--   * Papel anon (nao autenticado / chave publica)
--   * Papel profissional (autenticado, perfil='profissional')
--   * Papel outro contratante (autenticado, perfil='contratante', nao proprietario/alheio)
--   * Papel dono (autenticado, proprietario/membro autorizado do recurso)
--
-- A matriz inclui as três RPCs F2 nos quatro papéis (220 asserções no total).

begin;
-- 20261113220000 liga foto, chamada direta e perfil rico para todos; este teste parte das chaves
-- desligadas, como nasceram, e liga o que precisar.
update privado.recurso set ligado = false where chave in ('chamada_direta', 'perfil_rico');
update privado.configuracao_app set foto_de_perfil = false;
delete from privado.recurso_versao_minima where recurso in ('foto_de_perfil', 'chamada_direta', 'perfil_rico');

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public, pg_temp;

-- 1. Setup de ambiente e congelamento do relogio
insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2026-11-20 21:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste';

-- A verificacao de identidade assina a URL de upload com o segredo do Vault; sem ele a
-- funcao levanta segredo_ausente, de proposito (RN14, cartao 86CC7PW3).
select vault.create_secret('jwt-sintetico-da-matriz-786-com-mais-de-32-caracteres', 'storage_jwt_secret');

select plan(311);

-- 2. Censo rigoroso do catalogo de rotinas publicas
select is(
  (select count(*) from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.prosecdef = true
     and p.proname not in ('rls_auto_enable')),
  87::bigint,
  'censo de RPCs: schema public contem exatamente 87 RPCs expostas (inclui convites_do_estabelecimento e cancelar_convite_membro, 0.2.158)'
);

-- 3. Fixtures e contas representativas da matriz
insert into auth.users (id, aud, role, email, email_confirmed_at, raw_user_meta_data)
values
  ('78600000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'dono@teste.com', now(), '{"nome":"Dono"}'::jsonb),
  ('78600000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'outro_c@teste.com', now(), '{"nome":"Outro C"}'::jsonb),
  ('78600000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'prof@teste.com', now(), '{"nome":"Prof"}'::jsonb),
  ('78600000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'outro_p@teste.com', now(), '{"nome":"Outro P"}'::jsonb)
on conflict (id) do nothing;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, estado, termos_versao, termos_aceite_em)
values
  ('78600000-0000-4000-8000-000000000001', 'contratante', 'Contratante Dono', '+5561999910001', 'dono@teste.com', '1985-01-01', 'ativa', '1.0', now()),
  ('78600000-0000-4000-8000-000000000002', 'contratante', 'Outro Contratante', '+5561999910002', 'outro_c@teste.com', '1986-02-02', 'ativa', '1.0', now()),
  ('78600000-0000-4000-8000-000000000003', 'profissional', 'Profissional Teste', '+5561999910003', 'prof@teste.com', '1990-03-03', 'ativa', '1.0', now()),
  ('78600000-0000-4000-8000-000000000004', 'profissional', 'Outro Profissional', '+5561999910004', 'outro_p@teste.com', '1992-04-04', 'ativa', '1.0', now())
on conflict (id) do nothing;

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values
  ('78600000-0000-4000-8000-000000000010', 'Restaurante do Dono', '11222333000199', 'food_service', 'CLN 201 Bloco A', 'POINT(-47.8825 -15.7942)'::extensions.geography, 'Plano Piloto'),
  ('78600000-0000-4000-8000-000000000020', 'Bar do Outro Contratante', '22333444000188', 'food_service', 'CLN 202 Bloco B', 'POINT(-47.8825 -15.7942)'::extensions.geography, 'Plano Piloto')
on conflict (id) do nothing;

insert into public.membro_estabelecimento (estabelecimento_id, usuario_id, papel)
values
  ('78600000-0000-4000-8000-000000000010', '78600000-0000-4000-8000-000000000001', 'administrador'),
  ('78600000-0000-4000-8000-000000000020', '78600000-0000-4000-8000-000000000002', 'administrador')
on conflict (estabelecimento_id, usuario_id) do nothing;

insert into public.profissional (id, usuario_id, ponto_base)
values
  ('78600000-0000-4000-8000-000000000030', '78600000-0000-4000-8000-000000000003', 'POINT(-47.8825 -15.7942)'::extensions.geography),
  ('78600000-0000-4000-8000-000000000040', '78600000-0000-4000-8000-000000000004', 'POINT(-47.8825 -15.7942)'::extensions.geography)
on conflict (id) do nothing;

insert into public.profissional_funcao (profissional_id, funcao_id)
select p.id, f.id
from (values
  ('78600000-0000-4000-8000-000000000030'::uuid),
  ('78600000-0000-4000-8000-000000000040'::uuid)
) p(id)
cross join (select id from public.funcao where nome = 'garçom' limit 1) f
on conflict do nothing;

insert into public.vaga (
  id, estabelecimento_id, funcao_id, inicio_em, fim_em, publicado_em, publicado_por,
  estado, modo, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
  exige_material_proprio, responsavel_local, local, ponto, chave_cliente, regiao_administrativa
)
values (
  '78600000-0000-4000-8000-000000000100',
  '78600000-0000-4000-8000-000000000010',
  (select id from public.funcao where nome = 'garçom' limit 1),
  '2026-11-20 14:00:00+00',
  '2026-11-20 20:00:00+00',
  '2026-11-19 10:00:00+00',
  '78600000-0000-4000-8000-000000000001',
  'publicada',
  'urgencia',
  15000,
  2,
  false,
  false,
  false,
  'Chefe',
  'Restaurante do Dono',
  'POINT(-47.8825 -15.7942)'::extensions.geography,
  '78600000-0000-4000-8000-000000000999',
  'Plano Piloto'
) on conflict (id) do nothing;

insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
values
  ('78600000-0000-4000-8000-000000000101', '78600000-0000-4000-8000-000000000100', 'confirmada', '78600000-0000-4000-8000-000000000030', '2026-11-19 12:00:00+00', '2026-11-20 14:00:00+00', '2026-11-20 20:00:00+00'),
  ('78600000-0000-4000-8000-000000000102', '78600000-0000-4000-8000-000000000100', 'aberta', null, null, '2026-11-20 14:00:00+00', '2026-11-20 20:00:00+00')
on conflict (id) do nothing;

insert into public.candidatura (id, posicao_id, profissional_id, estado, criada_em)
values (
  '78600000-0000-4000-8000-000000000201',
  '78600000-0000-4000-8000-000000000102',
  '78600000-0000-4000-8000-000000000030',
  'pendente',
  '2026-11-19 12:00:00+00'
) on conflict (id) do nothing;

insert into public.turno (
  id, posicao_id, checkin_em, checkin_tipo, checkin_distancia_m,
  checkout_em, checkout_distancia_m, verificacao, valor_acordado_centavos
)
values (
  '78600000-0000-4000-8000-000000000301',
  '78600000-0000-4000-8000-000000000101',
  '2026-11-20 14:00:00+00',
  'geolocalizado',
  50,
  '2026-11-20 20:00:00+00',
  50,
  'verificado',
  15000
) on conflict (id) do nothing;

-- 4. Motor de Execucao e Prova de Autorizacao com Reversao Automatica (SUCES)
create or replace function pg_temp.testar_autorizacao(
  p_papel text,
  p_uid uuid,
  p_sql text
) returns text language plpgsql as $$
declare
  v_res text;
begin
  if p_papel = 'anon' then
    execute 'set local role anon';
    execute 'set local "request.jwt.claims" = ''{"role": "anon"}''';
    begin
      execute p_sql;
      raise exception using errcode = 'SUCES';
    exception
      when sqlstate 'SUCES' then
        v_res := 'AUTORIZADO';
      when insufficient_privilege then
        v_res := '42501_SEM_EXECUTE';
      when sqlstate 'PGRST' then
        declare
          v_code text := SQLERRM::jsonb ->> 'code';
          v_detail text;
          v_status int;
        begin
          get stacked diagnostics v_detail = pg_exception_detail;
          begin
            v_status := (v_detail::jsonb ->> 'status')::int;
          exception when others then
            v_status := null;
          end;
          if v_code = 'nao_autenticado' and v_status = 401 then
            v_res := '401_NAO_AUTENTICADO';
          elsif v_code = 'sem_permissao' and v_status = 403 then
            v_res := '403_SEM_PERMISSAO';
          elsif v_code in ('nao_autenticado', 'sem_permissao') then
            v_res := 'STATUS_DIVERGENTE_HTTP:' || coalesce(v_status::text, 'NULL') || ':' || v_code;
          else
            v_res := 'PGRST:' || coalesce(v_code, SQLERRM);
          end if;
        end;
      when others then
        v_res := SQLSTATE || ':' || SQLERRM;
    end;
    reset role;
    execute 'reset "request.jwt.claims"';
    return v_res;
  else
    -- A sessão que o registro de aparelho confere. O id dela é o da conta.
    if p_sql like '%registrar_dispositivo%' then
      insert into auth.sessions (id, user_id, created_at, updated_at)
      select u.id, u.id, now(), now() from auth.users u where u.id = p_uid on conflict (id) do nothing;
    end if;
    execute 'set local role authenticated';
    execute format('set local "request.jwt.claims" = %L',
                   json_build_object('sub', p_uid::text, 'role', 'authenticated', 'session_id', p_uid::text)::text);
    execute format('set local "request.jwt.claim.sub" = %L', p_uid::text);
    begin
      execute p_sql;
      raise exception using errcode = 'SUCES';
    exception
      when sqlstate 'SUCES' then
        v_res := 'AUTORIZADO';
      when sqlstate 'PGRST' then
        declare
          v_code text := SQLERRM::jsonb ->> 'code';
          v_detail text;
          v_status int;
        begin
          get stacked diagnostics v_detail = pg_exception_detail;
          begin
            v_status := (v_detail::jsonb ->> 'status')::int;
          exception when others then
            v_status := null;
          end;

          -- Validação estrita CONJUNTA de código E status HTTP no DETAIL
          if v_code = 'nao_autenticado' and v_status = 401 then
            v_res := '401_NAO_AUTENTICADO';
          elsif v_code = 'perfil_incompativel' and v_status = 422 then
            v_res := '422_PERFIL_INCOMPATIVEL';
          elsif v_code = 'sem_permissao' and v_status = 403 then
            v_res := '403_SEM_PERMISSAO';
          elsif v_code = 'nao_encontrado' and v_status = 404 then
            v_res := '404_NAO_ENCONTRADO';
          elsif v_code in ('perfil_incompativel', 'sem_permissao', 'nao_autenticado', 'nao_encontrado') then
            -- Código de autorização com status HTTP divergente do esperado
            v_res := 'STATUS_DIVERGENTE_HTTP:' || coalesce(v_status::text, 'NULL') || ':' || v_code;
          elsif v_code in ('conta_existente', 'sem_suspensao_ativa', 'perfil_ja_existe',
                           'a_caminho_fora_da_janela', 'republicacao_indisponivel',
                           'candidatura_indisponivel', 'posicao_nao_cancelavel',
                           'checkin_ja_confirmado', 'midia_indisponivel') then
            -- Regra de negócio nunca pode ter status HTTP 401 ou 403
            if v_status in (401, 403) then
              v_res := 'STATUS_INVALIDO_PARA_REGRA:' || coalesce(v_status::text, 'NULL') || ':' || v_code;
            else
              v_res := 'REGRA:' || v_code;
            end if;
          else
            v_res := 'PGRST_OUTRO:' || coalesce(v_code, 'DESCONHECIDO') || ':HTTP_' || coalesce(v_status::text, 'NULL');
          end if;
        exception when others then
          v_res := 'PGRST:' || SQLERRM;
        end;
      when insufficient_privilege then
        v_res := '42501_SEM_EXECUTE';
      when others then
        v_res := SQLSTATE || ':' || SQLERRM;
    end;
    reset role;
    execute 'reset "request.jwt.claims"';
    execute 'reset "request.jwt.claim.sub"';
    return v_res;
  end if;
end;
$$;

-- ============================================================================
-- 5. Execucao Exaustiva da Matriz Papel x RPC (44 RPCs x 4 Papeis)
-- ============================================================================

-- --- configuracao_do_app ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.configuracao_do_app(''ios'')'), 'AUTORIZADO', 'configuracao_do_app [anon]: anon acessa configuracao_do_app livremente');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.configuracao_do_app(''ios'')'), 'AUTORIZADO', 'configuracao_do_app [profissional]: profissional acessa configuracao_do_app');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.configuracao_do_app(''ios'')'), 'AUTORIZADO', 'configuracao_do_app [outro contratante]: outro contratante acessa configuracao_do_app');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.configuracao_do_app(''ios'')'), 'AUTORIZADO', 'configuracao_do_app [dono]: dono acessa configuracao_do_app');

-- --- aceitar_termos (0.2.90): anon sem EXECUTE (o resto da matriz dela está no 872) ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.aceitar_termos(''2026-11-13'')'), '42501_SEM_EXECUTE', 'aceitar_termos [anon]: anon nao possui EXECUTE');

-- --- criar_conta ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.criar_conta(''profissional''::public.perfil_conta, ''Nome'', ''+5561999999999'', ''1990-01-01''::date, ''1.0'', ''maior_18'')'), '42501_SEM_EXECUTE', 'criar_conta [anon]: anon nao possui EXECUTE em criar_conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.criar_conta(''profissional''::public.perfil_conta, ''Nome'', ''+5561999999999'', ''1990-01-01''::date, ''1.0'', ''maior_18'')'), 'AUTORIZADO', 'criar_conta [profissional]: profissional autenticado pode invocar criar_conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.criar_conta(''profissional''::public.perfil_conta, ''Nome'', ''+5561999999999'', ''1990-01-01''::date, ''1.0'', ''maior_18'')'), 'REGRA:conta_existente', 'criar_conta [outro contratante]: contratante ja possui conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.criar_conta(''profissional''::public.perfil_conta, ''Nome'', ''+5561999999999'', ''1990-01-01''::date, ''1.0'', ''maior_18'')'), 'REGRA:conta_existente', 'criar_conta [dono]: dono ja possui conta');

-- --- minha_conta ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.minha_conta()'), '42501_SEM_EXECUTE', 'minha_conta [anon]: anon nao possui EXECUTE em minha_conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.minha_conta()'), 'AUTORIZADO', 'minha_conta [profissional]: profissional le os dados da propria conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.minha_conta()'), 'AUTORIZADO', 'minha_conta [outro contratante]: outro contratante le os dados da propria conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.minha_conta()'), 'AUTORIZADO', 'minha_conta [dono]: dono le os dados da propria conta');

-- --- situacao_da_conta ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.situacao_da_conta()'), '42501_SEM_EXECUTE', 'situacao_da_conta [anon]: anon nao possui EXECUTE em situacao_da_conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.situacao_da_conta()'), 'AUTORIZADO', 'situacao_da_conta [profissional]: profissional consulta situacao da conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.situacao_da_conta()'), 'AUTORIZADO', 'situacao_da_conta [outro contratante]: outro contratante consulta situacao da conta');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.situacao_da_conta()'), 'AUTORIZADO', 'situacao_da_conta [dono]: dono consulta situacao da conta');

-- --- contestar_suspensao ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.contestar_suspensao(''Relato detalhado com mais de dez caracteres'')'), '42501_SEM_EXECUTE', 'contestar_suspensao [anon]: anon nao possui EXECUTE em contestar_suspensao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.contestar_suspensao(''Relato detalhado com mais de dez caracteres'')'), 'REGRA:sem_suspensao_ativa', 'contestar_suspensao [profissional]: conta ativa valida ausencia de suspensao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.contestar_suspensao(''Relato detalhado com mais de dez caracteres'')'), 'REGRA:sem_suspensao_ativa', 'contestar_suspensao [outro contratante]: conta ativa valida ausencia de suspensao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.contestar_suspensao(''Relato detalhado com mais de dez caracteres'')'), 'REGRA:sem_suspensao_ativa', 'contestar_suspensao [dono]: conta ativa valida ausencia de suspensao');

-- --- registrar_dispositivo ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.registrar_dispositivo(''token_fcm_valido_com_mais_de_vinte_caracteres'', ''ios'')'), '42501_SEM_EXECUTE', 'registrar_dispositivo [anon]: anon nao possui EXECUTE em registrar_dispositivo');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.registrar_dispositivo(''token_fcm_valido_com_mais_de_vinte_caracteres'', ''ios'')'), 'AUTORIZADO', 'registrar_dispositivo [profissional]: profissional registra dispositivo push');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.registrar_dispositivo(''token_fcm_valido_com_mais_de_vinte_caracteres'', ''ios'')'), 'AUTORIZADO', 'registrar_dispositivo [outro contratante]: outro contratante registra dispositivo push');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.registrar_dispositivo(''token_fcm_valido_com_mais_de_vinte_caracteres'', ''ios'')'), 'AUTORIZADO', 'registrar_dispositivo [dono]: dono registra dispositivo push');

-- --- remover_dispositivo ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.remover_dispositivo(''token_fcm_valido_com_mais_de_vinte_caracteres'')'), '42501_SEM_EXECUTE', 'remover_dispositivo [anon]: anon nao possui EXECUTE em remover_dispositivo');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.remover_dispositivo(''token_fcm_valido_com_mais_de_vinte_caracteres'')'), 'AUTORIZADO', 'remover_dispositivo [profissional]: profissional remove dispositivo push');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.remover_dispositivo(''token_fcm_valido_com_mais_de_vinte_caracteres'')'), 'AUTORIZADO', 'remover_dispositivo [outro contratante]: outro contratante remove dispositivo push');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.remover_dispositivo(''token_fcm_valido_com_mais_de_vinte_caracteres'')'), 'AUTORIZADO', 'remover_dispositivo [dono]: dono remove dispositivo push');

-- --- registrar_evento ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.registrar_evento(''app_aberto'', null, null, null)'), '42501_SEM_EXECUTE', 'registrar_evento [anon]: anon nao possui EXECUTE em registrar_evento');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.registrar_evento(''app_aberto'', null, null, null)'), 'AUTORIZADO', 'registrar_evento [profissional]: profissional registra evento de telemetria');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.registrar_evento(''app_aberto'', null, null, null)'), 'AUTORIZADO', 'registrar_evento [outro contratante]: outro contratante registra evento de telemetria');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.registrar_evento(''app_aberto'', null, null, null)'), 'AUTORIZADO', 'registrar_evento [dono]: dono registra evento de telemetria');

-- --- minha_identidade_status / solicitar_upload_verificacao / confirmar_envio_verificacao ---
-- As tres operacoes da verificacao de identidade (RN14, contrato 0.2.50). Sao do
-- profissional: contratante recebe 403, porque o nivel 4 da RN14 e outro assunto (RF21).
-- `confirmar` vem antes de `solicitar` neste bloco de proposito: assim o profissional
-- ainda nao pediu upload nenhum, e a recusa medida e a de regra, nao a de ordem do arquivo.
select is(pg_temp.testar_autorizacao('anon', null, 'select public.minha_identidade_status()'), '42501_SEM_EXECUTE', 'minha_identidade_status [anon]: anon nao possui EXECUTE em minha_identidade_status');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.minha_identidade_status()'), 'AUTORIZADO', 'minha_identidade_status [profissional]: profissional le o proprio estado de verificacao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.minha_identidade_status()'), '403_SEM_PERMISSAO', 'minha_identidade_status [outro contratante]: contratante nao tem verificacao de identidade');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.minha_identidade_status()'), '403_SEM_PERMISSAO', 'minha_identidade_status [dono]: contratante dono tambem recebe 403');

select is(pg_temp.testar_autorizacao('anon', null, 'select public.confirmar_envio_verificacao()'), '42501_SEM_EXECUTE', 'confirmar_envio_verificacao [anon]: anon nao possui EXECUTE em confirmar_envio_verificacao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.confirmar_envio_verificacao()'), 'PGRST_OUTRO:verificacao_indisponivel:HTTP_409', 'confirmar_envio_verificacao [profissional]: sem upload pedido, recusa de regra 409 e nao de permissao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.confirmar_envio_verificacao()'), '403_SEM_PERMISSAO', 'confirmar_envio_verificacao [outro contratante]: contratante recebe 403');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.confirmar_envio_verificacao()'), '403_SEM_PERMISSAO', 'confirmar_envio_verificacao [dono]: contratante dono recebe 403');

select is(pg_temp.testar_autorizacao('anon', null, 'select public.solicitar_upload_verificacao(''rg'')'), '42501_SEM_EXECUTE', 'solicitar_upload_verificacao [anon]: anon nao possui EXECUTE em solicitar_upload_verificacao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.solicitar_upload_verificacao(''rg'')'), 'AUTORIZADO', 'solicitar_upload_verificacao [profissional]: profissional pede as URLs assinadas do proprio envio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.solicitar_upload_verificacao(''rg'')'), '403_SEM_PERMISSAO', 'solicitar_upload_verificacao [outro contratante]: contratante recebe 403');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.solicitar_upload_verificacao(''rg'')'), '403_SEM_PERMISSAO', 'solicitar_upload_verificacao [dono]: contratante dono recebe 403');

-- --- listar_bloqueios / desbloquear ---
-- Decisão A8 da PO (RF26, UC17, contrato 0.2.51). As duas são de qualquer perfil: o
-- bloqueio existe nos dois sentidos, e o desbloqueio também. `desbloquear` com o alvo
-- errado para o perfil é recusa de REGRA (422 campo_invalido), não de permissão.
select is(pg_temp.testar_autorizacao('anon', null, 'select public.listar_bloqueios()'), '42501_SEM_EXECUTE', 'listar_bloqueios [anon]: anon nao possui EXECUTE em listar_bloqueios');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.listar_bloqueios()'), 'AUTORIZADO', 'listar_bloqueios [profissional]: profissional le os proprios bloqueios');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.listar_bloqueios()'), 'AUTORIZADO', 'listar_bloqueios [outro contratante]: contratante le os proprios bloqueios');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.listar_bloqueios()'), 'AUTORIZADO', 'listar_bloqueios [dono]: dono le os proprios bloqueios');

select is(pg_temp.testar_autorizacao('anon', null, 'select public.desbloquear(''profissional'', ''78600000-0000-4000-8000-0000000000ff''::uuid)'), '42501_SEM_EXECUTE', 'desbloquear [anon]: anon nao possui EXECUTE em desbloquear');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.desbloquear(''estabelecimento'', ''78600000-0000-4000-8000-0000000000ff''::uuid)'), '404_NAO_ENCONTRADO', 'desbloquear [profissional]: alvo inexistente e recusa de regra 404, nao de permissao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.desbloquear(''profissional'', ''78600000-0000-4000-8000-0000000000ff''::uuid)'), '404_NAO_ENCONTRADO', 'desbloquear [outro contratante]: alvo inexistente e 404');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.desbloquear(''profissional'', ''78600000-0000-4000-8000-0000000000ff''::uuid)'), '404_NAO_ENCONTRADO', 'desbloquear [dono]: alvo inexistente e 404');

-- --- resolver_servico ---
-- Contrato 0.2.52 (RN44). Qualquer conta logada consulta o catalogo; anon nao tem EXECUTE.
select is(pg_temp.testar_autorizacao('anon', null, 'select public.resolver_servico(''diarista'')'), '42501_SEM_EXECUTE', 'resolver_servico [anon]: anon nao possui EXECUTE em resolver_servico');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.resolver_servico(''diarista'')'), 'AUTORIZADO', 'resolver_servico [profissional]: profissional consulta o catalogo');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.resolver_servico(''diarista'')'), 'AUTORIZADO', 'resolver_servico [outro contratante]: contratante consulta o catalogo');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.resolver_servico(''diarista'')'), 'AUTORIZADO', 'resolver_servico [dono]: dono consulta o catalogo');

-- F2: edição do próprio perfil exige profissional; cada tentativa é revertida.
-- A F2 obedece à chave perfil_rico (RN46, contrato 0.2.60; 20261108086000), que nasce desligada.
-- A matriz mede o papel com o recurso ligado; desligado é o 818.
update privado.recurso set ligado = true where chave = 'perfil_rico';
select is(pg_temp.testar_autorizacao('anon', null, $f2$select public.definir_servicos('[]')$f2$), '42501_SEM_EXECUTE', 'definir_servicos: anon sem sessão');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', $f2$select public.definir_servicos('[]')$f2$), 'AUTORIZADO', 'definir_servicos: authenticated 78600000-0000-4000-8000-000000000003');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', $f2$select public.definir_servicos('[]')$f2$), '422_PERFIL_INCOMPATIVEL', 'definir_servicos: authenticated 78600000-0000-4000-8000-000000000002');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', $f2$select public.definir_servicos('[]')$f2$), '422_PERFIL_INCOMPATIVEL', 'definir_servicos: authenticated 78600000-0000-4000-8000-000000000001');
select is(pg_temp.testar_autorizacao('anon', null, $f2$select public.definir_regioes_atendidas('{}',false)$f2$), '42501_SEM_EXECUTE', 'definir_regioes_atendidas: anon sem sessão');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', $f2$select public.definir_regioes_atendidas('{}',false)$f2$), 'AUTORIZADO', 'definir_regioes_atendidas: authenticated 78600000-0000-4000-8000-000000000003');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', $f2$select public.definir_regioes_atendidas('{}',false)$f2$), '422_PERFIL_INCOMPATIVEL', 'definir_regioes_atendidas: authenticated 78600000-0000-4000-8000-000000000002');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', $f2$select public.definir_regioes_atendidas('{}',false)$f2$), '422_PERFIL_INCOMPATIVEL', 'definir_regioes_atendidas: authenticated 78600000-0000-4000-8000-000000000001');
select is(pg_temp.testar_autorizacao('anon', null, $f2$select public.definir_servicos('[]', 'x')$f2$), '42501_SEM_EXECUTE', 'definir_servicos com versão: anon ');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', $f2$select public.definir_servicos('[]', 'x')$f2$), 'AUTORIZADO', 'definir_servicos com versão: authenticated 3');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', $f2$select public.definir_servicos('[]', 'x')$f2$), '422_PERFIL_INCOMPATIVEL', 'definir_servicos com versão: authenticated 2');
select is(pg_temp.testar_autorizacao('anon', null, $f2$select public.definir_regioes_atendidas('{}', false, 'x')$f2$), '42501_SEM_EXECUTE', 'definir_regioes_atendidas com versão: anon ');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', $f2$select public.definir_regioes_atendidas('{}', false, 'x')$f2$), 'AUTORIZADO', 'definir_regioes_atendidas com versão: authenticated 3');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', $f2$select public.definir_regioes_atendidas('{}', false, 'x')$f2$), '422_PERFIL_INCOMPATIVEL', 'definir_regioes_atendidas com versão: authenticated 2');
select is(pg_temp.testar_autorizacao('anon', null, $f2$select public.atualizar_apresentacao_profissional('{"apresentacao":"x"}')$f2$), '42501_SEM_EXECUTE', 'atualizar_apresentacao_profissional: anon sem sessão');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', $f2$select public.atualizar_apresentacao_profissional('{"apresentacao":"x"}')$f2$), 'AUTORIZADO', 'atualizar_apresentacao_profissional: profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', $f2$select public.atualizar_apresentacao_profissional('{"apresentacao":"x"}')$f2$), '422_PERFIL_INCOMPATIVEL', 'atualizar_apresentacao_profissional: contratante');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', $f2$select public.atualizar_apresentacao_profissional('{"apresentacao":"x"}')$f2$), '422_PERFIL_INCOMPATIVEL', 'atualizar_apresentacao_profissional: dono');
select is(pg_temp.testar_autorizacao('anon', null, $f2$select public.meu_perfil_detalhado()$f2$), '42501_SEM_EXECUTE', 'meu_perfil_detalhado: anon sem sessão');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', $f2$select public.meu_perfil_detalhado()$f2$), 'AUTORIZADO', 'meu_perfil_detalhado: profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', $f2$select public.meu_perfil_detalhado()$f2$), '422_PERFIL_INCOMPATIVEL', 'meu_perfil_detalhado: contratante');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', $f2$select public.meu_perfil_detalhado()$f2$), '422_PERFIL_INCOMPATIVEL', 'meu_perfil_detalhado: dono');

-- --- perfil_publico ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.perfil_publico(''78600000-0000-4000-8000-000000000030''::uuid)'), '42501_SEM_EXECUTE', 'perfil_publico [anon]: anon nao possui EXECUTE em perfil_publico');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.perfil_publico(''78600000-0000-4000-8000-000000000030''::uuid)'), 'AUTORIZADO', 'perfil_publico [profissional]: profissional consulta perfil publico');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.perfil_publico(''78600000-0000-4000-8000-000000000030''::uuid)'), 'AUTORIZADO', 'perfil_publico [outro contratante]: outro contratante consulta perfil publico');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.perfil_publico(''78600000-0000-4000-8000-000000000030''::uuid)'), 'AUTORIZADO', 'perfil_publico [dono]: dono consulta perfil publico');

-- --- bloquear ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.bloquear(''profissional'', ''78600000-0000-4000-8000-000000000040''::uuid)'), '42501_SEM_EXECUTE', 'bloquear [anon]: anon nao possui EXECUTE em bloquear');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.bloquear(''estabelecimento'', ''78600000-0000-4000-8000-000000000020''::uuid)'), 'AUTORIZADO', 'bloquear [profissional]: profissional bloqueia estabelecimento');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.bloquear(''profissional'', ''78600000-0000-4000-8000-000000000040''::uuid)'), 'AUTORIZADO', 'bloquear [outro contratante]: outro contratante bloqueia profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.bloquear(''profissional'', ''78600000-0000-4000-8000-000000000040''::uuid)'), 'AUTORIZADO', 'bloquear [dono]: dono bloqueia profissional');

-- --- denunciar ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.denunciar(''profissional'', ''78600000-0000-4000-8000-000000000040''::uuid, ''assedio'', ''Relato valido com mais de dez caracteres'', gen_random_uuid(), null)'), '42501_SEM_EXECUTE', 'denunciar [anon]: anon nao possui EXECUTE em denunciar');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.denunciar(''estabelecimento'', ''78600000-0000-4000-8000-000000000020''::uuid, ''assedio'', ''Relato valido com mais de dez caracteres'', gen_random_uuid(), null)'), 'AUTORIZADO', 'denunciar [profissional]: profissional denuncia estabelecimento');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.denunciar(''profissional'', ''78600000-0000-4000-8000-000000000040''::uuid, ''assedio'', ''Relato valido com mais de dez caracteres'', gen_random_uuid(), null)'), 'AUTORIZADO', 'denunciar [outro contratante]: outro contratante denuncia profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.denunciar(''profissional'', ''78600000-0000-4000-8000-000000000040''::uuid, ''assedio'', ''Relato valido com mais de dez caracteres'', gen_random_uuid(), null)'), 'AUTORIZADO', 'denunciar [dono]: dono denuncia profissional');

-- --- criar_perfil_profissional ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.criar_perfil_profissional(array[(select id from public.funcao where nome = ''garçom'' limit 1)], ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, ''[]''::jsonb)'), '42501_SEM_EXECUTE', 'criar_perfil_profissional [anon]: anon nao possui EXECUTE em criar_perfil_profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.criar_perfil_profissional(array[(select id from public.funcao where nome = ''garçom'' limit 1)], ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, ''[]''::jsonb)'), 'REGRA:perfil_ja_existe', 'criar_perfil_profissional [profissional]: profissional ja possui perfil cadastrado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.criar_perfil_profissional(array[(select id from public.funcao where nome = ''garçom'' limit 1)], ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, ''[]''::jsonb)'), '422_PERFIL_INCOMPATIVEL', 'criar_perfil_profissional [outro contratante]: outro contratante toma 422 perfil_incompativel em criar_perfil_profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.criar_perfil_profissional(array[(select id from public.funcao where nome = ''garçom'' limit 1)], ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, ''[]''::jsonb)'), '422_PERFIL_INCOMPATIVEL', 'criar_perfil_profissional [dono]: dono toma 422 perfil_incompativel em criar_perfil_profissional');

-- --- meu_perfil_profissional ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.meu_perfil_profissional()'), '42501_SEM_EXECUTE', 'meu_perfil_profissional [anon]: anon nao possui EXECUTE em meu_perfil_profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.meu_perfil_profissional()'), 'AUTORIZADO', 'meu_perfil_profissional [profissional]: profissional consulta meu_perfil_profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.meu_perfil_profissional()'), '404_NAO_ENCONTRADO', 'meu_perfil_profissional [outro contratante]: outro contratante sem perfil profissional toma 404');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.meu_perfil_profissional()'), '404_NAO_ENCONTRADO', 'meu_perfil_profissional [dono]: dono sem perfil profissional toma 404');

-- --- atualizar_perfil_profissional ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.atualizar_perfil_profissional(null, ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, null)'), '42501_SEM_EXECUTE', 'atualizar_perfil_profissional [anon]: anon nao possui EXECUTE em atualizar_perfil_profissional');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.atualizar_perfil_profissional(null, ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, null)'), 'AUTORIZADO', 'atualizar_perfil_profissional [profissional]: profissional atualiza proprio perfil');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.atualizar_perfil_profissional(null, ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, null)'), '422_PERFIL_INCOMPATIVEL', 'atualizar_perfil_profissional [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.atualizar_perfil_profissional(null, ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, null)'), '422_PERFIL_INCOMPATIVEL', 'atualizar_perfil_profissional [dono]: dono toma 422 perfil_incompativel');

-- --- criterios_de_notificacao ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.criterios_de_notificacao()'), '42501_SEM_EXECUTE', 'criterios_de_notificacao [anon]: anon nao possui EXECUTE em criterios_de_notificacao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.criterios_de_notificacao()'), 'AUTORIZADO', 'criterios_de_notificacao [profissional]: profissional consulta criterios_de_notificacao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.criterios_de_notificacao()'), '422_PERFIL_INCOMPATIVEL', 'criterios_de_notificacao [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.criterios_de_notificacao()'), '422_PERFIL_INCOMPATIVEL', 'criterios_de_notificacao [dono]: dono toma 422 perfil_incompativel');

-- --- pedir_revisao_despacho ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.pedir_revisao_despacho(''Relato de contestacao de despacho com mais de dez letras'')'), '42501_SEM_EXECUTE', 'pedir_revisao_despacho [anon]: anon nao possui EXECUTE em pedir_revisao_despacho');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.pedir_revisao_despacho(''Relato de contestacao de despacho com mais de dez letras'')'), 'AUTORIZADO', 'pedir_revisao_despacho [profissional]: profissional pede revisao de despacho');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.pedir_revisao_despacho(''Relato de contestacao de despacho com mais de dez letras'')'), '422_PERFIL_INCOMPATIVEL', 'pedir_revisao_despacho [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.pedir_revisao_despacho(''Relato de contestacao de despacho com mais de dez letras'')'), '422_PERFIL_INCOMPATIVEL', 'pedir_revisao_despacho [dono]: dono toma 422 perfil_incompativel');

-- --- vagas_abertas ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.vagas_abertas(-15.79, -47.88, null, null, null, 10, 0)'), '42501_SEM_EXECUTE', 'vagas_abertas [anon]: anon nao possui EXECUTE em vagas_abertas');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.vagas_abertas(-15.79, -47.88, null, null, null, 10, 0)'), 'AUTORIZADO', 'vagas_abertas [profissional]: profissional consulta vagas_abertas');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.vagas_abertas(-15.79, -47.88, null, null, null, 10, 0)'), '422_PERFIL_INCOMPATIVEL', 'vagas_abertas [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.vagas_abertas(-15.79, -47.88, null, null, null, 10, 0)'), '422_PERFIL_INCOMPATIVEL', 'vagas_abertas [dono]: dono toma 422 perfil_incompativel');

-- --- chamar_profissional (0.2.55): desligada por padrão, todo autenticado toma 403 recurso_desligado ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.chamar_profissional(chave => gen_random_uuid(), profissional_id => gen_random_uuid(), estabelecimento_id => gen_random_uuid())'), '42501_SEM_EXECUTE', 'chamar_profissional [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.chamar_profissional(chave => gen_random_uuid(), profissional_id => gen_random_uuid(), estabelecimento_id => gen_random_uuid())'), '403_SEM_PERMISSAO', 'chamar_profissional [profissional]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.chamar_profissional(chave => gen_random_uuid(), profissional_id => gen_random_uuid(), estabelecimento_id => gen_random_uuid())'), '403_SEM_PERMISSAO', 'chamar_profissional [outro contratante]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.chamar_profissional(chave => gen_random_uuid(), profissional_id => gen_random_uuid(), estabelecimento_id => gen_random_uuid())'), '403_SEM_PERMISSAO', 'chamar_profissional [dono]: recurso desligado');

-- --- responder_chamada (0.2.55): desligada por padrão, todo autenticado toma 403 recurso_desligado ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.responder_chamada(gen_random_uuid(), ''aceitar'')'), '42501_SEM_EXECUTE', 'responder_chamada [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.responder_chamada(gen_random_uuid(), ''aceitar'')'), '403_SEM_PERMISSAO', 'responder_chamada [profissional]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.responder_chamada(gen_random_uuid(), ''aceitar'')'), '403_SEM_PERMISSAO', 'responder_chamada [outro contratante]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.responder_chamada(gen_random_uuid(), ''aceitar'')'), '403_SEM_PERMISSAO', 'responder_chamada [dono]: recurso desligado');

-- --- cancelar_chamada (0.2.55): desligada por padrão, todo autenticado toma 403 recurso_desligado ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.cancelar_chamada(gen_random_uuid())'), '42501_SEM_EXECUTE', 'cancelar_chamada [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.cancelar_chamada(gen_random_uuid())'), '403_SEM_PERMISSAO', 'cancelar_chamada [profissional]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.cancelar_chamada(gen_random_uuid())'), '403_SEM_PERMISSAO', 'cancelar_chamada [outro contratante]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.cancelar_chamada(gen_random_uuid())'), '403_SEM_PERMISSAO', 'cancelar_chamada [dono]: recurso desligado');

-- --- definir_preferencia_chamadas (0.2.56): desligada por padrão, todo autenticado toma 403 recurso_desligado ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.definir_preferencia_chamadas(aceita_de_quem_ja_trabalhou => true)'), '42501_SEM_EXECUTE', 'definir_preferencia_chamadas [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.definir_preferencia_chamadas(aceita_de_quem_ja_trabalhou => true)'), '403_SEM_PERMISSAO', 'definir_preferencia_chamadas [profissional]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.definir_preferencia_chamadas(aceita_de_quem_ja_trabalhou => true)'), '403_SEM_PERMISSAO', 'definir_preferencia_chamadas [outro contratante]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.definir_preferencia_chamadas(aceita_de_quem_ja_trabalhou => true)'), '403_SEM_PERMISSAO', 'definir_preferencia_chamadas [dono]: recurso desligado');

-- --- minhas_chamadas (0.2.56): desligada por padrão, todo autenticado toma 403 recurso_desligado ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.minhas_chamadas()'), '42501_SEM_EXECUTE', 'minhas_chamadas [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.minhas_chamadas()'), '403_SEM_PERMISSAO', 'minhas_chamadas [profissional]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.minhas_chamadas()'), '403_SEM_PERMISSAO', 'minhas_chamadas [outro contratante]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.minhas_chamadas()'), '403_SEM_PERMISSAO', 'minhas_chamadas [dono]: recurso desligado');

-- --- detalhe_chamada (0.2.56): desligada por padrão, todo autenticado toma 403 recurso_desligado ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.detalhe_chamada(gen_random_uuid())'), '42501_SEM_EXECUTE', 'detalhe_chamada [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.detalhe_chamada(gen_random_uuid())'), '403_SEM_PERMISSAO', 'detalhe_chamada [profissional]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.detalhe_chamada(gen_random_uuid())'), '403_SEM_PERMISSAO', 'detalhe_chamada [outro contratante]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.detalhe_chamada(gen_random_uuid())'), '403_SEM_PERMISSAO', 'detalhe_chamada [dono]: recurso desligado');

-- --- publicar_a_partir_da_chamada (0.2.56): desligada por padrão, todo autenticado toma 403 recurso_desligado ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.publicar_a_partir_da_chamada(gen_random_uuid(), gen_random_uuid())'), '42501_SEM_EXECUTE', 'publicar_a_partir_da_chamada [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.publicar_a_partir_da_chamada(gen_random_uuid(), gen_random_uuid())'), '403_SEM_PERMISSAO', 'publicar_a_partir_da_chamada [profissional]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.publicar_a_partir_da_chamada(gen_random_uuid(), gen_random_uuid())'), '403_SEM_PERMISSAO', 'publicar_a_partir_da_chamada [outro contratante]: recurso desligado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.publicar_a_partir_da_chamada(gen_random_uuid(), gen_random_uuid())'), '403_SEM_PERMISSAO', 'publicar_a_partir_da_chamada [dono]: recurso desligado');

-- --- detalhe_vaga ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.detalhe_vaga(''78600000-0000-4000-8000-000000000100''::uuid)'), '42501_SEM_EXECUTE', 'detalhe_vaga [anon]: anon nao possui EXECUTE em detalhe_vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.detalhe_vaga(''78600000-0000-4000-8000-000000000100''::uuid)'), 'AUTORIZADO', 'detalhe_vaga [profissional]: profissional consulta detalhe_vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.detalhe_vaga(''78600000-0000-4000-8000-000000000100''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'detalhe_vaga [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.detalhe_vaga(''78600000-0000-4000-8000-000000000100''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'detalhe_vaga [dono]: dono toma 422 perfil_incompativel');

-- --- candidatar ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.candidatar(''78600000-0000-4000-8000-000000000100''::uuid)'), '42501_SEM_EXECUTE', 'candidatar [anon]: anon nao possui EXECUTE em candidatar');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.candidatar(''78600000-0000-4000-8000-000000000100''::uuid)'), 'AUTORIZADO', 'candidatar [profissional]: profissional se candidata a vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.candidatar(''78600000-0000-4000-8000-000000000100''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'candidatar [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.candidatar(''78600000-0000-4000-8000-000000000100''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'candidatar [dono]: dono toma 422 perfil_incompativel');

-- --- retirar_candidatura ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.retirar_candidatura(''78600000-0000-4000-8000-000000000201''::uuid)'), '42501_SEM_EXECUTE', 'retirar_candidatura [anon]: anon nao possui EXECUTE em retirar_candidatura');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.retirar_candidatura(''78600000-0000-4000-8000-000000000201''::uuid)'), 'AUTORIZADO', 'retirar_candidatura [profissional]: profissional retira a propria candidatura');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.retirar_candidatura(''78600000-0000-4000-8000-000000000201''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'retirar_candidatura [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.retirar_candidatura(''78600000-0000-4000-8000-000000000201''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'retirar_candidatura [dono]: dono toma 422 perfil_incompativel');

-- --- minhas_candidaturas ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.minhas_candidaturas(null)'), '42501_SEM_EXECUTE', 'minhas_candidaturas [anon]: anon nao possui EXECUTE em minhas_candidaturas');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.minhas_candidaturas(null)'), 'AUTORIZADO', 'minhas_candidaturas [profissional]: profissional lista suas candidaturas');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.minhas_candidaturas(null)'), '422_PERFIL_INCOMPATIVEL', 'minhas_candidaturas [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.minhas_candidaturas(null)'), '422_PERFIL_INCOMPATIVEL', 'minhas_candidaturas [dono]: dono toma 422 perfil_incompativel');

-- --- avisar_a_caminho ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.avisar_a_caminho(''78600000-0000-4000-8000-000000000301''::uuid)'), '42501_SEM_EXECUTE', 'avisar_a_caminho [anon]: anon nao possui EXECUTE em avisar_a_caminho');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.avisar_a_caminho(''78600000-0000-4000-8000-000000000301''::uuid)'), 'REGRA:a_caminho_fora_da_janela', 'avisar_a_caminho [profissional]: profissional autorizado mas fora da janela');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.avisar_a_caminho(''78600000-0000-4000-8000-000000000301''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'avisar_a_caminho [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.avisar_a_caminho(''78600000-0000-4000-8000-000000000301''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'avisar_a_caminho [dono]: dono toma 422 perfil_incompativel');

-- --- fazer_checkin ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.fazer_checkin(''78600000-0000-4000-8000-000000000301''::uuid, 10, ''2026-11-20 14:05:00+00''::timestamptz)'), '42501_SEM_EXECUTE', 'fazer_checkin [anon]: anon nao possui EXECUTE em fazer_checkin');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.fazer_checkin(''78600000-0000-4000-8000-000000000301''::uuid, 10, ''2026-11-20 14:05:00+00''::timestamptz)'), 'AUTORIZADO', 'fazer_checkin [profissional]: profissional tem autorizacao para fazer_checkin');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.fazer_checkin(''78600000-0000-4000-8000-000000000301''::uuid, 10, ''2026-11-20 14:05:00+00''::timestamptz)'), '422_PERFIL_INCOMPATIVEL', 'fazer_checkin [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.fazer_checkin(''78600000-0000-4000-8000-000000000301''::uuid, 10, ''2026-11-20 14:05:00+00''::timestamptz)'), '422_PERFIL_INCOMPATIVEL', 'fazer_checkin [dono]: dono toma 422 perfil_incompativel');

-- --- fazer_checkout ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.fazer_checkout(''78600000-0000-4000-8000-000000000301''::uuid, 10, ''2026-11-20 20:05:00+00''::timestamptz)'), '42501_SEM_EXECUTE', 'fazer_checkout [anon]: anon nao possui EXECUTE em fazer_checkout');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.fazer_checkout(''78600000-0000-4000-8000-000000000301''::uuid, 10, ''2026-11-20 20:05:00+00''::timestamptz)'), 'AUTORIZADO', 'fazer_checkout [profissional]: profissional tem autorizacao para fazer_checkout');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.fazer_checkout(''78600000-0000-4000-8000-000000000301''::uuid, 10, ''2026-11-20 20:05:00+00''::timestamptz)'), '422_PERFIL_INCOMPATIVEL', 'fazer_checkout [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.fazer_checkout(''78600000-0000-4000-8000-000000000301''::uuid, 10, ''2026-11-20 20:05:00+00''::timestamptz)'), '422_PERFIL_INCOMPATIVEL', 'fazer_checkout [dono]: dono toma 422 perfil_incompativel');

-- --- cadastrar_estabelecimento ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.cadastrar_estabelecimento(''Bar Novo'', ''11222333000181'', ''food_service''::public.tipo_estabelecimento, ''Rua 1'', ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, ''Plano Piloto'')'), '42501_SEM_EXECUTE', 'cadastrar_estabelecimento [anon]: anon nao possui EXECUTE em cadastrar_estabelecimento');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.cadastrar_estabelecimento(''Bar Novo'', ''11222333000181'', ''food_service''::public.tipo_estabelecimento, ''Rua 1'', ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, ''Plano Piloto'')'), '422_PERFIL_INCOMPATIVEL', 'cadastrar_estabelecimento [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.cadastrar_estabelecimento(''Bar Novo'', ''11222333000181'', ''food_service''::public.tipo_estabelecimento, ''Rua 1'', ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, ''Plano Piloto'')'), 'AUTORIZADO', 'cadastrar_estabelecimento [outro contratante]: outro contratante cadastra estabelecimento com sucesso');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.cadastrar_estabelecimento(''Bar Novo'', ''11222333000181'', ''food_service''::public.tipo_estabelecimento, ''Rua 1'', ''{"latitude": -15.79, "longitude": -47.88}''::jsonb, ''Plano Piloto'')'), 'AUTORIZADO', 'cadastrar_estabelecimento [dono]: dono cadastra estabelecimento com sucesso');

-- --- meus_estabelecimentos ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.meus_estabelecimentos()'), '42501_SEM_EXECUTE', 'meus_estabelecimentos [anon]: anon nao possui EXECUTE em meus_estabelecimentos');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.meus_estabelecimentos()'), '422_PERFIL_INCOMPATIVEL', 'meus_estabelecimentos [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.meus_estabelecimentos()'), 'AUTORIZADO', 'meus_estabelecimentos [outro contratante]: outro contratante lista seus estabelecimentos');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.meus_estabelecimentos()'), 'AUTORIZADO', 'meus_estabelecimentos [dono]: dono lista seus estabelecimentos');

-- --- publicar_vaga ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.publicar_vaga(''78600000-0000-4000-8000-000000000010''::uuid, (select id from public.funcao where nome = ''garçom'' limit 1), ''2026-11-21 14:00:00+00''::timestamptz, ''2026-11-21 20:00:00+00''::timestamptz, ''Local''::text, ''{"latitude": -15.7942, "longitude": -47.8825}''::jsonb, 15000, 1, false, false, false, ''Chefe''::text, ''urgencia''::public.modo_preenchimento, gen_random_uuid(), null, false, null, 120, ''Plano Piloto''::text)'), '42501_SEM_EXECUTE', 'publicar_vaga [anon]: anon nao possui EXECUTE em publicar_vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.publicar_vaga(''78600000-0000-4000-8000-000000000010''::uuid, (select id from public.funcao where nome = ''garçom'' limit 1), ''2026-11-21 14:00:00+00''::timestamptz, ''2026-11-21 20:00:00+00''::timestamptz, ''Local''::text, ''{"latitude": -15.7942, "longitude": -47.8825}''::jsonb, 15000, 1, false, false, false, ''Chefe''::text, ''urgencia''::public.modo_preenchimento, gen_random_uuid(), null, false, null, 120, ''Plano Piloto''::text)'), '422_PERFIL_INCOMPATIVEL', 'publicar_vaga [profissional]: profissional toma 422 perfil_incompativel em publicar_vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.publicar_vaga(''78600000-0000-4000-8000-000000000010''::uuid, (select id from public.funcao where nome = ''garçom'' limit 1), ''2026-11-21 14:00:00+00''::timestamptz, ''2026-11-21 20:00:00+00''::timestamptz, ''Local''::text, ''{"latitude": -15.7942, "longitude": -47.8825}''::jsonb, 15000, 1, false, false, false, ''Chefe''::text, ''urgencia''::public.modo_preenchimento, gen_random_uuid(), null, false, null, 120, ''Plano Piloto''::text)'), '403_SEM_PERMISSAO', 'publicar_vaga [outro contratante]: outro contratante toma 403 sem_permissao em est alheio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.publicar_vaga(''78600000-0000-4000-8000-000000000010''::uuid, (select id from public.funcao where nome = ''garçom'' limit 1), ''2026-11-21 14:00:00+00''::timestamptz, ''2026-11-21 20:00:00+00''::timestamptz, ''Local''::text, ''{"latitude": -15.7942, "longitude": -47.8825}''::jsonb, 15000, 1, false, false, false, ''Chefe''::text, ''urgencia''::public.modo_preenchimento, gen_random_uuid(), null, false, null, 120, ''Plano Piloto''::text)'), 'AUTORIZADO', 'publicar_vaga [dono]: dono publica vaga no proprio estabelecimento');

-- --- cancelar_vaga ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.cancelar_vaga(''78600000-0000-4000-8000-000000000100''::uuid, ''Motivo de cancelamento'')'), '42501_SEM_EXECUTE', 'cancelar_vaga [anon]: anon nao possui EXECUTE em cancelar_vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.cancelar_vaga(''78600000-0000-4000-8000-000000000100''::uuid, ''Motivo de cancelamento'')'), '422_PERFIL_INCOMPATIVEL', 'cancelar_vaga [profissional]: profissional toma 422 perfil_incompativel em cancelar_vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.cancelar_vaga(''78600000-0000-4000-8000-000000000100''::uuid, ''Motivo de cancelamento'')'), '404_NAO_ENCONTRADO', 'cancelar_vaga [outro contratante]: outro contratante toma 404 nao_encontrado em vaga alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.cancelar_vaga(''78600000-0000-4000-8000-000000000100''::uuid, ''Motivo de cancelamento'')'), 'PGRST_OUTRO:vaga_encerrada:HTTP_409', 'cancelar_vaga [dono]: dono passa da autorizacao e chega a regra (a vaga da matriz ja comecou)');

-- --- republicar_vaga ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.republicar_vaga(''78600000-0000-4000-8000-000000000100''::uuid, ''2026-11-22 14:00:00+00''::timestamptz, ''2026-11-22 20:00:00+00''::timestamptz, gen_random_uuid())'), '42501_SEM_EXECUTE', 'republicar_vaga [anon]: anon nao possui EXECUTE em republicar_vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.republicar_vaga(''78600000-0000-4000-8000-000000000100''::uuid, ''2026-11-22 14:00:00+00''::timestamptz, ''2026-11-22 20:00:00+00''::timestamptz, gen_random_uuid())'), '422_PERFIL_INCOMPATIVEL', 'republicar_vaga [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.republicar_vaga(''78600000-0000-4000-8000-000000000100''::uuid, ''2026-11-22 14:00:00+00''::timestamptz, ''2026-11-22 20:00:00+00''::timestamptz, gen_random_uuid())'), '403_SEM_PERMISSAO', 'republicar_vaga [outro contratante]: outro contratante toma 403 sem_permissao em vaga alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.republicar_vaga(''78600000-0000-4000-8000-000000000100''::uuid, ''2026-11-22 14:00:00+00''::timestamptz, ''2026-11-22 20:00:00+00''::timestamptz, gen_random_uuid())'), 'AUTORIZADO', 'republicar_vaga [dono]: dono republica vaga do proprio estabelecimento');

-- --- parar_de_procurar ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.parar_de_procurar(''78600000-0000-4000-8000-000000000100''::uuid)'), '42501_SEM_EXECUTE', 'parar_de_procurar [anon]: anon nao possui EXECUTE em parar_de_procurar');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.parar_de_procurar(''78600000-0000-4000-8000-000000000100''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'parar_de_procurar [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.parar_de_procurar(''78600000-0000-4000-8000-000000000100''::uuid)'), '404_NAO_ENCONTRADO', 'parar_de_procurar [outro contratante]: outro contratante toma 404 em vaga alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.parar_de_procurar(''78600000-0000-4000-8000-000000000100''::uuid)'), 'PGRST_OUTRO:vaga_encerrada:HTTP_409', 'parar_de_procurar [dono]: dono passa da autorizacao e chega a regra (a vaga da matriz ja terminou)');

-- --- valores_para_comparar ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.valores_para_comparar()'), '42501_SEM_EXECUTE', 'valores_para_comparar [anon]: anon nao possui EXECUTE em valores_para_comparar');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.valores_para_comparar()'), 'AUTORIZADO', 'valores_para_comparar [contratante]: contratante le a tabela');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.valores_para_comparar()'), 'AUTORIZADO', 'valores_para_comparar [profissional]: profissional tambem le');

-- --- convites_do_estabelecimento e cancelar_convite_membro (0.2.158) ---
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, criado_em, expira_em)
values ('78600000-0000-4000-8000-000000000050', '78600000-0000-4000-8000-000000000010', 'convidado786@teste.com', 'operador',
        '78600000-0000-4000-8000-000000000001', 'resumo-sintetico-786', '2026-11-20 21:00+00', '2026-11-27 21:00+00');
select is(pg_temp.testar_autorizacao('anon', null, 'select public.convites_do_estabelecimento(''78600000-0000-4000-8000-000000000010'')'), '42501_SEM_EXECUTE', 'convites_do_estabelecimento [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.convites_do_estabelecimento(''78600000-0000-4000-8000-000000000010'')'), '422_PERFIL_INCOMPATIVEL', 'convites_do_estabelecimento [profissional]: recusado pelo perfil');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.convites_do_estabelecimento(''78600000-0000-4000-8000-000000000010'')'), '403_SEM_PERMISSAO', 'convites_do_estabelecimento [outro contratante]: casa alheia recusada');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.convites_do_estabelecimento(''78600000-0000-4000-8000-000000000010'')'), 'AUTORIZADO', 'convites_do_estabelecimento [dono]: quem administra a casa');
select is(pg_temp.testar_autorizacao('anon', null, 'select public.cancelar_convite_membro(''78600000-0000-4000-8000-000000000050'')'), '42501_SEM_EXECUTE', 'cancelar_convite_membro [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.cancelar_convite_membro(''78600000-0000-4000-8000-000000000050'')'), '422_PERFIL_INCOMPATIVEL', 'cancelar_convite_membro [profissional]: recusado pelo perfil');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.cancelar_convite_membro(''78600000-0000-4000-8000-000000000050'')'), '404_NAO_ENCONTRADO', 'cancelar_convite_membro [outro contratante]: casa alheia recusada');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.cancelar_convite_membro(''78600000-0000-4000-8000-000000000050'')'), 'AUTORIZADO', 'cancelar_convite_membro [dono]: quem administra a casa');

-- --- republicar_posicoes_restantes ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.republicar_posicoes_restantes(''78600000-0000-4000-8000-000000000100''::uuid, gen_random_uuid())'), '42501_SEM_EXECUTE', 'republicar_posicoes_restantes [anon]: anon nao possui EXECUTE em republicar_posicoes_restantes');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.republicar_posicoes_restantes(''78600000-0000-4000-8000-000000000100''::uuid, gen_random_uuid())'), '422_PERFIL_INCOMPATIVEL', 'republicar_posicoes_restantes [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.republicar_posicoes_restantes(''78600000-0000-4000-8000-000000000100''::uuid, gen_random_uuid())'), '403_SEM_PERMISSAO', 'republicar_posicoes_restantes [outro contratante]: outro contratante toma 403 sem_permissao em vaga alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.republicar_posicoes_restantes(''78600000-0000-4000-8000-000000000100''::uuid, gen_random_uuid())'), 'REGRA:republicacao_indisponivel', 'republicar_posicoes_restantes [dono]: dono autorizado valida estado da vaga');

-- --- candidatos_da_vaga ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.candidatos_da_vaga(''78600000-0000-4000-8000-000000000100''::uuid)'), '42501_SEM_EXECUTE', 'candidatos_da_vaga [anon]: anon nao possui EXECUTE em candidatos_da_vaga');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.candidatos_da_vaga(''78600000-0000-4000-8000-000000000100''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'candidatos_da_vaga [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.candidatos_da_vaga(''78600000-0000-4000-8000-000000000100''::uuid)'), '403_SEM_PERMISSAO', 'candidatos_da_vaga [outro contratante]: outro contratante toma 403 sem_permissao em vaga alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.candidatos_da_vaga(''78600000-0000-4000-8000-000000000100''::uuid)'), 'AUTORIZADO', 'candidatos_da_vaga [dono]: dono visualiza candidatos da propria vaga');

-- --- escolher_candidato ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.escolher_candidato(''78600000-0000-4000-8000-000000000201''::uuid)'), '42501_SEM_EXECUTE', 'escolher_candidato [anon]: anon nao possui EXECUTE em escolher_candidato');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.escolher_candidato(''78600000-0000-4000-8000-000000000201''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'escolher_candidato [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.escolher_candidato(''78600000-0000-4000-8000-000000000201''::uuid)'), '403_SEM_PERMISSAO', 'escolher_candidato [outro contratante]: outro contratante toma 403 sem_permissao em candidatura alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.escolher_candidato(''78600000-0000-4000-8000-000000000201''::uuid)'), 'REGRA:candidatura_indisponivel', 'escolher_candidato [dono]: dono autorizado valida estado da candidatura');

-- --- reabrir_por_atraso ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.reabrir_por_atraso(''78600000-0000-4000-8000-000000000101''::uuid)'), '42501_SEM_EXECUTE', 'reabrir_por_atraso [anon]: anon nao possui EXECUTE em reabrir_por_atraso');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.reabrir_por_atraso(''78600000-0000-4000-8000-000000000101''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'reabrir_por_atraso [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.reabrir_por_atraso(''78600000-0000-4000-8000-000000000101''::uuid)'), '403_SEM_PERMISSAO', 'reabrir_por_atraso [outro contratante]: outro contratante toma 403 sem_permissao em posicao alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.reabrir_por_atraso(''78600000-0000-4000-8000-000000000101''::uuid)'), 'REGRA:posicao_nao_cancelavel', 'reabrir_por_atraso [dono]: dono autorizado valida estado da posicao');

-- --- incluir_na_equipe ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.incluir_na_equipe(''78600000-0000-4000-8000-000000000010''::uuid, ''78600000-0000-4000-8000-000000000030''::uuid)'), '42501_SEM_EXECUTE', 'incluir_na_equipe [anon]: anon nao possui EXECUTE em incluir_na_equipe');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.incluir_na_equipe(''78600000-0000-4000-8000-000000000010''::uuid, ''78600000-0000-4000-8000-000000000030''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'incluir_na_equipe [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.incluir_na_equipe(''78600000-0000-4000-8000-000000000010''::uuid, ''78600000-0000-4000-8000-000000000030''::uuid)'), '403_SEM_PERMISSAO', 'incluir_na_equipe [outro contratante]: outro contratante toma 403 sem_permissao em est alheio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.incluir_na_equipe(''78600000-0000-4000-8000-000000000010''::uuid, ''78600000-0000-4000-8000-000000000030''::uuid)'), 'AUTORIZADO', 'incluir_na_equipe [dono]: dono inclui profissional em sua equipe');

-- --- remover_da_equipe ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.remover_da_equipe(''78600000-0000-4000-8000-000000000010''::uuid, ''78600000-0000-4000-8000-000000000030''::uuid)'), '42501_SEM_EXECUTE', 'remover_da_equipe [anon]: anon nao possui EXECUTE em remover_da_equipe');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.remover_da_equipe(''78600000-0000-4000-8000-000000000010''::uuid, ''78600000-0000-4000-8000-000000000030''::uuid)'), '422_PERFIL_INCOMPATIVEL', 'remover_da_equipe [profissional]: profissional toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.remover_da_equipe(''78600000-0000-4000-8000-000000000010''::uuid, ''78600000-0000-4000-8000-000000000030''::uuid)'), '403_SEM_PERMISSAO', 'remover_da_equipe [outro contratante]: outro contratante toma 403 sem_permissao em est alheio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.remover_da_equipe(''78600000-0000-4000-8000-000000000010''::uuid, ''78600000-0000-4000-8000-000000000030''::uuid)'), 'AUTORIZADO', 'remover_da_equipe [dono]: dono remove profissional de sua equipe');

-- --- meu_estabelecimento ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.meu_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid)'), '42501_SEM_EXECUTE', 'meu_estabelecimento [anon]: anon nao possui EXECUTE em meu_estabelecimento');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.meu_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid)'), '403_SEM_PERMISSAO', 'meu_estabelecimento [profissional]: profissional nao-membro toma 403 sem_permissao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.meu_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid)'), '403_SEM_PERMISSAO', 'meu_estabelecimento [outro contratante]: outro contratante nao-membro toma 403 sem_permissao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.meu_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid)'), 'AUTORIZADO', 'meu_estabelecimento [dono]: dono consulta dados completos de seu estabelecimento');

-- --- painel_estabelecimento ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.painel_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid, ''2026-11-01 00:00:00+00''::timestamptz, ''2026-11-30 23:59:59+00''::timestamptz)'), '42501_SEM_EXECUTE', 'painel_estabelecimento [anon]: anon nao possui EXECUTE em painel_estabelecimento');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.painel_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid, ''2026-11-01 00:00:00+00''::timestamptz, ''2026-11-30 23:59:59+00''::timestamptz)'), '403_SEM_PERMISSAO', 'painel_estabelecimento [profissional]: profissional toma 403 sem_permissao no painel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.painel_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid, ''2026-11-01 00:00:00+00''::timestamptz, ''2026-11-30 23:59:59+00''::timestamptz)'), '403_SEM_PERMISSAO', 'painel_estabelecimento [outro contratante]: outro contratante toma 403 sem_permissao no painel alheio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.painel_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid, ''2026-11-01 00:00:00+00''::timestamptz, ''2026-11-30 23:59:59+00''::timestamptz)'), 'AUTORIZADO', 'painel_estabelecimento [dono]: dono acessa painel operacional de seu estabelecimento');

-- --- equipe_de_confianca ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.equipe_de_confianca(''78600000-0000-4000-8000-000000000010''::uuid)'), '42501_SEM_EXECUTE', 'equipe_de_confianca [anon]: anon nao possui EXECUTE em equipe_de_confianca');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.equipe_de_confianca(''78600000-0000-4000-8000-000000000010''::uuid)'), '403_SEM_PERMISSAO', 'equipe_de_confianca [profissional]: profissional toma 403 sem_permissao na equipe do est');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.equipe_de_confianca(''78600000-0000-4000-8000-000000000010''::uuid)'), '403_SEM_PERMISSAO', 'equipe_de_confianca [outro contratante]: outro contratante toma 403 sem_permissao na equipe alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.equipe_de_confianca(''78600000-0000-4000-8000-000000000010''::uuid)'), 'AUTORIZADO', 'equipe_de_confianca [dono]: dono consulta lista de profissionais da sua equipe');

-- --- membros_do_estabelecimento (0.2.103) ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.membros_do_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid)'), '42501_SEM_EXECUTE', 'membros_do_estabelecimento [anon]: anon nao possui EXECUTE em membros_do_estabelecimento');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.membros_do_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid)'), '403_SEM_PERMISSAO', 'membros_do_estabelecimento [profissional]: profissional toma 403 sem_permissao na lista de membros');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.membros_do_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid)'), '403_SEM_PERMISSAO', 'membros_do_estabelecimento [outro contratante]: administrador de outra casa toma 403 sem_permissao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.membros_do_estabelecimento(''78600000-0000-4000-8000-000000000010''::uuid)'), 'AUTORIZADO', 'membros_do_estabelecimento [dono]: o administrador da casa lista os membros');

-- --- confirmar_checkin_manual ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.confirmar_checkin_manual(''78600000-0000-4000-8000-000000000301''::uuid)'), '42501_SEM_EXECUTE', 'confirmar_checkin_manual [anon]: anon nao possui EXECUTE em confirmar_checkin_manual');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.confirmar_checkin_manual(''78600000-0000-4000-8000-000000000301''::uuid)'), '403_SEM_PERMISSAO', 'confirmar_checkin_manual [profissional]: profissional toma 403 ao tentar confirmar proprio checkin');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.confirmar_checkin_manual(''78600000-0000-4000-8000-000000000301''::uuid)'), '403_SEM_PERMISSAO', 'confirmar_checkin_manual [outro contratante]: outro contratante toma 403 sem_permissao em turno alheio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.confirmar_checkin_manual(''78600000-0000-4000-8000-000000000301''::uuid)'), 'REGRA:checkin_ja_confirmado', 'confirmar_checkin_manual [dono]: dono autorizado valida estado do checkin');

-- --- gerar_codigo_checkin (0.2.68, PR5 do B-CHECKIN-BACK) ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.gerar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid)'), '42501_SEM_EXECUTE', 'gerar_codigo_checkin [anon]: anon nao possui EXECUTE em gerar_codigo_checkin');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.gerar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid)'), '403_SEM_PERMISSAO', 'gerar_codigo_checkin [profissional]: profissional toma 403 ao tentar gerar o proprio codigo');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.gerar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid)'), '403_SEM_PERMISSAO', 'gerar_codigo_checkin [outro contratante]: outro contratante toma 403 sem_permissao em turno alheio');
-- Com a chave ligada para a casa do dono, ele passa da autorização e chega ao estado do turno.
update privado.recurso set ligado = true where chave = 'checkin_por_codigo';
insert into privado.recurso_estabelecimento (chave, estabelecimento_id)
select 'checkin_por_codigo', privado.estabelecimento_da_posicao(t.posicao_id)
  from public.turno t where t.id = '78600000-0000-4000-8000-000000000301';
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.gerar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid)'), 'REGRA:checkin_ja_confirmado', 'gerar_codigo_checkin [dono]: dono autorizado valida estado do checkin');

-- --- validar_codigo_checkin (0.2.68, PR6 do B-CHECKIN-BACK); a chave segue ligada para a casa do dono ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.validar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid, ''123456'', 10)'), '42501_SEM_EXECUTE', 'validar_codigo_checkin [anon]: anon nao possui EXECUTE em validar_codigo_checkin');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000004', 'select public.validar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid, ''123456'', 10)'), '404_NAO_ENCONTRADO', 'validar_codigo_checkin [outro profissional]: outro profissional toma 404 em turno alheio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.validar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid, ''123456'', 10)'), '422_PERFIL_INCOMPATIVEL', 'validar_codigo_checkin [outro contratante]: outro contratante toma 422 perfil_incompativel');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.validar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid, ''123456'', 10)'), '422_PERFIL_INCOMPATIVEL', 'validar_codigo_checkin [dono]: dono toma 422 perfil_incompativel (quem valida e o profissional)');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.validar_codigo_checkin(''78600000-0000-4000-8000-000000000301''::uuid, ''123456'', 10)'), 'REGRA:checkin_ja_confirmado', 'validar_codigo_checkin [profissional]: profissional do turno, com a chave ligada, chega ao estado do checkin');

-- --- meus_turnos ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.meus_turnos(''2026-11-01 00:00:00+00''::timestamptz, ''2026-11-30 23:59:59+00''::timestamptz, null)'), '42501_SEM_EXECUTE', 'meus_turnos [anon]: anon nao possui EXECUTE em meus_turnos');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.meus_turnos(''2026-11-01 00:00:00+00''::timestamptz, ''2026-11-30 23:59:59+00''::timestamptz, null)'), 'AUTORIZADO', 'meus_turnos [profissional]: profissional consulta seus turnos');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.meus_turnos(''2026-11-01 00:00:00+00''::timestamptz, ''2026-11-30 23:59:59+00''::timestamptz, ''78600000-0000-4000-8000-000000000010''::uuid)'), '403_SEM_PERMISSAO', 'meus_turnos [outro contratante]: outro contratante toma 403 em estabelecimento alheio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.meus_turnos(''2026-11-01 00:00:00+00''::timestamptz, ''2026-11-30 23:59:59+00''::timestamptz, ''78600000-0000-4000-8000-000000000010''::uuid)'), 'AUTORIZADO', 'meus_turnos [dono]: dono consulta turnos do seu estabelecimento');

-- --- contato_do_turno ---
-- Até a 0.2.121: participante e dono AUTORIZADO, alheio 404. Desde a 0.2.122 a operação saiu e os três papéis
-- autenticados recebem a mesma recusa; anon continua sem EXECUTE.
select is(pg_temp.testar_autorizacao('anon', null, 'select public.contato_do_turno(''78600000-0000-4000-8000-000000000301''::uuid)'), '42501_SEM_EXECUTE', 'contato_do_turno [anon]: anon nao possui EXECUTE em contato_do_turno');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.contato_do_turno(''78600000-0000-4000-8000-000000000301''::uuid)'), 'PGRST_OUTRO:contato_descontinuado:HTTP_410', 'contato_do_turno [profissional]: 410 contato_descontinuado desde a 0.2.122');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.contato_do_turno(''78600000-0000-4000-8000-000000000301''::uuid)'), 'PGRST_OUTRO:contato_descontinuado:HTTP_410', 'contato_do_turno [outro contratante]: 410 contato_descontinuado desde a 0.2.122');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.contato_do_turno(''78600000-0000-4000-8000-000000000301''::uuid)'), 'PGRST_OUTRO:contato_descontinuado:HTTP_410', 'contato_do_turno [dono]: 410 contato_descontinuado desde a 0.2.122');

-- --- avaliar ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.avaliar(''78600000-0000-4000-8000-000000000301''::uuid, true)'), '42501_SEM_EXECUTE', 'avaliar [anon]: anon nao possui EXECUTE em avaliar');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.avaliar(''78600000-0000-4000-8000-000000000301''::uuid, true)'), 'AUTORIZADO', 'avaliar [profissional]: profissional participante avalia o turno');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.avaliar(''78600000-0000-4000-8000-000000000301''::uuid, true)'), '403_SEM_PERMISSAO', 'avaliar [outro contratante]: outro contratante nao participante toma 403');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.avaliar(''78600000-0000-4000-8000-000000000301''::uuid, true)'), 'AUTORIZADO', 'avaliar [dono]: dono avalia o profissional do turno');

-- --- cancelar_posicao ---
-- Com a presença confirmada o turno não se cancela (20261224240000): aqui, e só aqui, ninguém chegou ainda.
create temp table turno_da_matriz as select * from public.turno where id = '78600000-0000-4000-8000-000000000301';
update public.turno set checkin_em = null, checkin_tipo = null, checkin_distancia_m = null, checkout_em = null, checkout_distancia_m = null, verificacao = 'pendente'
 where id = '78600000-0000-4000-8000-000000000301';
select is(pg_temp.testar_autorizacao('anon', null, 'select public.cancelar_posicao(''78600000-0000-4000-8000-000000000101''::uuid, ''Motivo de cancelamento'')'), '42501_SEM_EXECUTE', 'cancelar_posicao [anon]: anon nao possui EXECUTE em cancelar_posicao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.cancelar_posicao(''78600000-0000-4000-8000-000000000101''::uuid, ''Motivo de cancelamento'')'), 'AUTORIZADO', 'cancelar_posicao [profissional]: profissional alocado cancela a propria posicao');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.cancelar_posicao(''78600000-0000-4000-8000-000000000101''::uuid, ''Motivo de cancelamento'')'), '404_NAO_ENCONTRADO', 'cancelar_posicao [outro contratante]: outro contratante toma 404 em posicao alheia');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.cancelar_posicao(''78600000-0000-4000-8000-000000000101''::uuid, ''Motivo de cancelamento'')'), 'AUTORIZADO', 'cancelar_posicao [dono]: dono da vaga cancela posicao do seu estabelecimento');
update public.turno t set checkin_em = m.checkin_em, checkin_tipo = m.checkin_tipo, checkin_distancia_m = m.checkin_distancia_m, checkout_em = m.checkout_em,
       checkout_distancia_m = m.checkout_distancia_m, verificacao = m.verificacao from turno_da_matriz m where t.id = m.id;

-- --- abrir_suporte ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.abrir_suporte(''78600000-0000-4000-8000-000000000301''::uuid, ''outro'', gen_random_uuid())'), '42501_SEM_EXECUTE', 'abrir_suporte [anon]: anon nao possui EXECUTE em abrir_suporte');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.abrir_suporte(''78600000-0000-4000-8000-000000000301''::uuid, ''outro'', gen_random_uuid())'), 'AUTORIZADO', 'abrir_suporte [profissional]: profissional do turno abre suporte');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.abrir_suporte(''78600000-0000-4000-8000-000000000301''::uuid, ''outro'', gen_random_uuid())'), '404_NAO_ENCONTRADO', 'abrir_suporte [outro contratante]: outro contratante toma 404 em turno alheio');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.abrir_suporte(''78600000-0000-4000-8000-000000000301''::uuid, ''outro'', gen_random_uuid())'), 'AUTORIZADO', 'abrir_suporte [dono]: dono abre suporte para turno do seu estabelecimento');

-- B4a: as quatro RPCs novas entram na mesma matriz de quatro papéis.
update privado.configuracao_app set foto_de_perfil=true;
insert into privado.midia(id,dono_usuario_id,estabelecimento_id,dono_tipo,tipo,storage_path,mime,bytes) values
 ('78600000-0000-4000-8000-000000000801','78600000-0000-4000-8000-000000000003',null,'profissional','foto_perfil','perfil/matriz-prof.jpg','image/jpeg',1),
 ('78600000-0000-4000-8000-000000000802','78600000-0000-4000-8000-000000000001','78600000-0000-4000-8000-000000000010','estabelecimento','foto_perfil','perfil/matriz-casa.jpg','image/jpeg',1);
insert into storage.objects(bucket_id,name) values ('midia-perfil','perfil/matriz-prof.jpg'),('midia-perfil','perfil/matriz-casa.jpg');
select is(pg_temp.testar_autorizacao(papel,conta,
 case operacao
   when 'solicitar_upload_midia' then case when rotulo='profissional'
     then $$select public.solicitar_upload_midia('foto_perfil','image/jpeg',1)$$
     else $$select public.solicitar_upload_midia('foto_perfil','image/jpeg',1,'78600000-0000-4000-8000-000000000010')$$ end
   when 'solicitar_upload_midia_v2' then case when rotulo='profissional'
     then $$select public.solicitar_upload_midia_v2('foto_perfil','image/jpeg',1)$$
     else $$select public.solicitar_upload_midia_v2('foto_perfil','image/jpeg',1,'78600000-0000-4000-8000-000000000010')$$ end
   when 'minhas_midias' then 'select public.minhas_midias()'
   else format('select public.%I(%L)',operacao,case when rotulo='profissional'
     then '78600000-0000-4000-8000-000000000801' else '78600000-0000-4000-8000-000000000802' end)
 end),
 case when papel='anon' then '42501_SEM_EXECUTE'
   when rotulo='outro contratante' and operacao in ('solicitar_upload_midia','solicitar_upload_midia_v2') then '403_SEM_PERMISSAO'
   when rotulo='outro contratante' and operacao in ('confirmar_upload_midia','remover_midia') then '404_NAO_ENCONTRADO'
   else 'AUTORIZADO' end, operacao || ' [' || rotulo || ']')
from (values ('anon',null::uuid,'anon'),
 ('authenticated','78600000-0000-4000-8000-000000000003'::uuid,'profissional'),
 ('authenticated','78600000-0000-4000-8000-000000000002'::uuid,'outro contratante'),
 ('authenticated','78600000-0000-4000-8000-000000000001'::uuid,'dono')) papeis(papel,conta,rotulo)
cross join unnest(array['solicitar_upload_midia','solicitar_upload_midia_v2','confirmar_upload_midia','remover_midia','minhas_midias']) operacao;

-- --- pedir_nova_analise_midia (0.2.54): dono e membro passam a autorização e caem na regra
-- (a foto da matriz está `enviando`, não recusada); quem não é dono toma 404 ---
select is(pg_temp.testar_autorizacao('anon', null, 'select public.pedir_nova_analise_midia(''78600000-0000-4000-8000-000000000801'')'), '42501_SEM_EXECUTE', 'pedir_nova_analise_midia [anon]: anon nao possui EXECUTE');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000003', 'select public.pedir_nova_analise_midia(''78600000-0000-4000-8000-000000000801'')'), 'REGRA:midia_indisponivel', 'pedir_nova_analise_midia [profissional]: dono passa e cai na regra 409');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000002', 'select public.pedir_nova_analise_midia(''78600000-0000-4000-8000-000000000802'')'), '404_NAO_ENCONTRADO', 'pedir_nova_analise_midia [outro contratante]: foto alheia toma 404');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select public.pedir_nova_analise_midia(''78600000-0000-4000-8000-000000000802'')'), 'REGRA:midia_indisponivel', 'pedir_nova_analise_midia [dono]: membro passa e cai na regra 409');

-- ============================================================================
-- 6. Autoteste e Mutacao do Classificador de Autorizacao (Anti-Falso Positivo)
-- ============================================================================
create or replace function pg_temp.mock_rpc_401() returns void language plpgsql as $$
begin
  raise exception using
    errcode = 'PGRST',
    message = json_build_object('code', 'nao_autenticado', 'message', 'nao_autenticado')::text,
    detail  = json_build_object('status', 401, 'headers', json_build_object())::text;
end;
$$;
grant execute on function pg_temp.mock_rpc_401() to authenticated;

create or replace function pg_temp.mock_rpc_mutacao_status_401() returns void language plpgsql as $$
begin
  -- Mutacao simulada: regra de negocio sem_suspensao_ativa forcada com status 401 no detail
  raise exception using
    errcode = 'PGRST',
    message = json_build_object('code', 'sem_suspensao_ativa', 'message', 'sem_suspensao_ativa')::text,
    detail  = json_build_object('status', 401, 'headers', json_build_object())::text;
end;
$$;
grant execute on function pg_temp.mock_rpc_mutacao_status_401() to authenticated;

create or replace function pg_temp.mock_rpc_mutacao_status_500_perfil() returns void language plpgsql as $$
begin
  -- Mutacao simulada: perfil_incompativel adulterado com HTTP 500 no detail (P2 Lince)
  raise exception using
    errcode = 'PGRST',
    message = json_build_object('code', 'perfil_incompativel', 'message', 'perfil_incompativel')::text,
    detail  = json_build_object('status', 500, 'headers', json_build_object())::text;
end;
$$;
grant execute on function pg_temp.mock_rpc_mutacao_status_500_perfil() to authenticated;

create or replace function pg_temp.mock_rpc_sucesso() returns void language plpgsql as $$
begin
  -- sucesso
end;
$$;
grant execute on function pg_temp.mock_rpc_sucesso() to authenticated;

select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select pg_temp.mock_rpc_401()'), '401_NAO_AUTENTICADO', 'classificador [mutacao 401]: erro 401 nao_autenticado no detail JAMAIS e classificado como AUTORIZADO');
select isnt(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select pg_temp.mock_rpc_401()'), 'AUTORIZADO', 'classificador [mutacao 401]: isolamento rigoroso garante rejeicao de 401 no caminho autorizado');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select pg_temp.mock_rpc_mutacao_status_401()'), 'STATUS_INVALIDO_PARA_REGRA:401:sem_suspensao_ativa', 'classificador [mutacao status 401 em regra]: regra de negocio com status 401 e rejeitada como STATUS_INVALIDO_PARA_REGRA');
select isnt(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select pg_temp.mock_rpc_mutacao_status_401()'), 'REGRA:sem_suspensao_ativa', 'classificador [mutacao status 401 em regra]: regra com status 401 JAMAIS passa como REGRA');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select pg_temp.mock_rpc_mutacao_status_500_perfil()'), 'STATUS_DIVERGENTE_HTTP:500:perfil_incompativel', 'classificador [mutacao status 500 em perfil]: perfil_incompativel com status 500 acusa STATUS_DIVERGENTE_HTTP');
select isnt(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select pg_temp.mock_rpc_mutacao_status_500_perfil()'), '422_PERFIL_INCOMPATIVEL', 'classificador [mutacao status 500 em perfil]: perfil_incompativel com status 500 JAMAIS passa como 422_PERFIL_INCOMPATIVEL');
select is(pg_temp.testar_autorizacao('authenticated', '78600000-0000-4000-8000-000000000001', 'select pg_temp.mock_rpc_sucesso()'), 'AUTORIZADO', 'classificador [sucesso]: execucao limpa e classificada como AUTORIZADO');

select * from finish();
rollback;
