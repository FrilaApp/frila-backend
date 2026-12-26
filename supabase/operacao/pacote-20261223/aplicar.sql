-- APLICAR o pacote de 23/12/2026 no real: uma transação só. Gerado por scripts/gerar-pacote-20261223.py;
-- não edite à mão. Leia ROTEIRO.md antes. Recusa, sem escrever nada, se o banco não for o da `main`.
-- MARCA casas CPF sem ninguém: 15 dias depois a rotina diária as anonimiza SEM VOLTA.
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261223060000);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$ begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261220180000'
                 and statements = array['aplicada pelo pacote da 20261220180000, sozinha']) then
    if (select count(*) from supabase_migrations.schema_migrations) <> 265
       or (select count(*) from supabase_migrations.schema_migrations where version in ('20261126120000','20261127041000','20261127050000','20261127051000','20261127060000','20261127070000','20261127071000','20261127072000','20261127100000','20261127110000','20261202140000','20261216120000','20261216153000','20261216170000','20261219230000','20261220180000','20261223050000','20261223060000')) <> 1
       or (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'excluir_conta') <> '8ed71b7dc02355d66aade43a21e53c67' then
      raise exception 'recusado: a 20261220180000 está no histórico, mas o resto não confere';
    end if;
  else
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261220120000'
     or (select count(*) from supabase_migrations.schema_migrations) <> 264
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261126120000','20261127041000','20261127050000','20261127051000','20261127060000','20261127070000','20261127071000','20261127072000','20261127100000','20261127110000','20261202140000','20261216120000','20261216153000','20261216170000','20261219230000','20261220180000','20261223050000','20261223060000')) <> 0 then
    raise exception 'recusado: o histórico não está como esperado (topo 20261220120000, 264 versões, 0 do pacote)';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'excluir_conta') <> '08ef93fba5ea64184f06e67f25d7f056' then
    raise exception 'recusado: o corpo de privado.excluir_conta não é o esperado';
  end if;
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'criar_desafio_dispositivo') <> 'fb8f5445b3967b1443f02bac30d6e0c4' then
    raise exception 'recusado: o corpo de privado.criar_desafio_dispositivo não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'documento_valido') <> 'd2bd497fd6d4c97db4e8564ff6fa5cf1' then
    raise exception 'recusado: o corpo de privado.documento_valido não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_contas_anonimizadas') <> '4badbaf62ac5a259f82474e3a302c073' then
    raise exception 'recusado: o corpo de privado.limpar_contas_anonimizadas não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'meus_dados') <> '49f266143660f89538930d041381dc94' then
    raise exception 'recusado: o corpo de privado.meus_dados não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'midia_em_json') <> '1188433c7b8550cacb1dd8c6b3ca9f72' then
    raise exception 'recusado: o corpo de privado.midia_em_json não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'reservar_reenvio_desafio') <> '88d55e19b14509ecfe97b856257b48a9' then
    raise exception 'recusado: o corpo de privado.reservar_reenvio_desafio não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'turno_em_json') <> 'ce206b01a604bfad8132ca03f8823766' then
    raise exception 'recusado: o corpo de privado.turno_em_json não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'aceitar_convite_membro') <> '35dafaf2f51818a78b1d7430840c1086' then
    raise exception 'recusado: o corpo de public.aceitar_convite_membro não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'cadastrar_estabelecimento') <> '33a5df68a0f528ca913c1bdf9d20ed1c' then
    raise exception 'recusado: o corpo de public.cadastrar_estabelecimento não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'configuracao_do_app') <> '33ac89edd7bf7467d1b35dab5c9efb74' then
    raise exception 'recusado: o corpo de public.configuracao_do_app não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'conta_em_json') <> '59dc0d104c4fda1f470023c6a1707cee' then
    raise exception 'recusado: o corpo de public.conta_em_json não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'criar_conta') <> 'bf642262b7f2c49bbce09c62ad677ebb' then
    raise exception 'recusado: o corpo de public.criar_conta não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'detalhe_vaga') <> '397aeec5807fce225dce79b3e2fed297' then
    raise exception 'recusado: o corpo de public.detalhe_vaga não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'painel_estabelecimento') <> '0d885a9db98233e963ef27bdcea724ad' then
    raise exception 'recusado: o corpo de public.painel_estabelecimento não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'publicar_vaga') <> 'a34a5845fabcfdb57154b67f27050bf1' then
    raise exception 'recusado: o corpo de public.publicar_vaga não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'vaga_publica') <> 'bf9e46d67d73d88583546c10f4eca7f3' then
    raise exception 'recusado: o corpo de public.vaga_publica não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'acionar_sincronizacao_documento_casa') <> 'ausente' then
    raise exception 'recusado: privado.acionar_sincronizacao_documento_casa já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'documento_em_mascara') <> 'ausente' then
    raise exception 'recusado: privado.documento_em_mascara já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_casas_pf_sem_membros') <> 'ausente' then
    raise exception 'recusado: privado.limpar_casas_pf_sem_membros já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_documentos_conta_anonimizada') <> 'ausente' then
    raise exception 'recusado: privado.limpar_documentos_conta_anonimizada já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'marcar_casas_pf_orfas_anteriores') <> 'ausente' then
    raise exception 'recusado: privado.marcar_casas_pf_orfas_anteriores já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'normalizar_documento') <> 'ausente' then
    raise exception 'recusado: privado.normalizar_documento já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'reindexar_documentos_estabelecimento') <> 'ausente' then
    raise exception 'recusado: privado.reindexar_documentos_estabelecimento já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'resolver_login_por_documento') <> 'ausente' then
    raise exception 'recusado: privado.resolver_login_por_documento já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'sincronizar_documentos_da_casa') <> 'ausente' then
    raise exception 'recusado: privado.sincronizar_documentos_da_casa já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'informar_documento') <> 'ausente' then
    raise exception 'recusado: public.informar_documento já existe';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'solicitar_upload_midia_v2') <> 'ausente' then
    raise exception 'recusado: public.solicitar_upload_midia_v2 já existe';
  end if;
end $guarda$;

-- ═══ supabase/migrations/20261126120000_meus_dados_nome_inteiro_da_contraparte_519.sql (byte a byte) ═══
-- #519 (acompanhamento do #518, contrato 0.2.89): na exportação do contratante (`privado.meus_dados`), a
-- contraparte de turno saía com o nome curto ("Maria L."). O contrato manda o nome INTEIRO quando há turno entre eles
-- (`PerfilPublico.nome`, 0.2.89), e o contratante com turno é leitor com vínculo (`privado.leitor_ve_nome_completo`).
--
-- Causa (medida em supabase/tests/905): `privado.turno_em_json` pegava a contraparte em
-- `privado.perfil_publico_profissional(p.profissional_id)`, que decide o nome pelo `auth.uid()` do JWT. As leituras
-- por RPC (`meus_turnos`) têm JWT e já saíam com o nome inteiro; a exportação roda pelo service_role, sem JWT, então o
-- leitor era nulo e o nome caía no curto. O leitor correto já chega à função: é `autor` (o titular exportado, ou
-- `auth.uid()` no `meus_turnos`, onde os dois coincidem).
--
-- Corpo de 20261122150000 com uma troca só: o campo `nome` da contraparte profissional passa a ser
-- `privado.nome_do_profissional_para(p.profissional_id, autor)`. A casa como contraparte (lado do profissional) e
-- todos os outros campos ficam iguais. Sem mudança de assinatura, de contrato nem de RPC pública.

create or replace function privado.turno_em_json(turno uuid, autor uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id',         t.id,
    'posicao_id', t.posicao_id,
    'confirmado_em', p.confirmado_em,
    'vaga', jsonb_build_object(
      'id',                    v.id,
      'funcao',                f.nome,
      'local',                 v.local,
      'regiao_administrativa', v.regiao_administrativa,
      'ponto',                 case
                                 -- 1. Membro do estabelecimento da vaga: lê coordenadas da própria casa
                                 when exists (
                                   select 1 from public.membro_estabelecimento m
                                    where m.estabelecimento_id = v.estabelecimento_id
                                      and m.usuario_id = autor
                                 )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 2. Profissional alocado no turno:
                                 --    - Visível enquanto confirmado (futuro / em andamento, LGPD art. 7º, V)
                                 --    - Visível se cumprido e presença verificada (LGPD art. 7º, VI)
                                 when privado.usuario_do_profissional(p.profissional_id) = autor
                                   and (
                                     p.estado = 'confirmada'
                                     or (p.estado = 'cumprida' and t.verificacao = 'verificado')
                                   )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 3. Nos demais casos (cancelado, não verificado, ou terceiros): nulo (LGPD art. 6º, III)
                                 else null
                               end,
      'inicio_em',             v.inicio_em,
      'fim_em',                v.fim_em,
      'valor_centavos',        v.valor_centavos),
    'contraparte', case
      when privado.usuario_do_profissional(p.profissional_id) = autor
        then privado.estabelecimento_publico(v.estabelecimento_id)
        -- 0.2.89: o nome segue o leitor (`autor`), não `auth.uid()`. A exportação (`privado.meus_dados`) roda pelo
        -- service_role, sem JWT; sem isto o nome saía curto ("Maria L.") para o contratante com turno (#519).
        else privado.perfil_publico_profissional(p.profissional_id)
             || jsonb_build_object('nome', privado.nome_do_profissional_para(p.profissional_id, autor)) end,
    'contato_visivel_ate',     p.fim_em + interval '7 days',
    'a_caminho_em',            t.a_caminho_em,
    'checkin_em',              t.checkin_em,
    'checkin_tipo',            t.checkin_tipo,
    'checkin_distancia_m',     t.checkin_distancia_m,
    'checkin_confirmado_em',   t.checkin_confirmado_em,
    'checkout_em',             t.checkout_em,
    'checkout_distancia_m',    t.checkout_distancia_m,
    'verificacao',             t.verificacao,
    'valor_acordado_centavos', t.valor_acordado_centavos,
    'pode_avaliar',            privado.pode_avaliar(t.id, autor),
    'estado',                  p.estado,
    'avaliacao',               (
      select jsonb_build_object(
        'turno_id',  a.turno_id,
        'resposta',  a.resposta,
        'criada_em', a.criada_em
      )
      from public.avaliacao a
      where a.turno_id = t.id
        and a.alvo_tipo = case
          when privado.usuario_do_profissional(p.profissional_id) = autor then 'estabelecimento'
          else 'profissional'
        end
    ),
    'cancelamento',            case
                                 when p.estado = 'cancelada'
                                   then privado.cancelamento_do_turno(p.id)
                                 else null
                               end)
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
    join public.vaga v    on v.id = p.vaga_id
    join public.funcao f  on f.id = v.funcao_id
   where t.id = turno
$$;

comment on function privado.turno_em_json(uuid, uuid) is
  'Turno com confirmado_em para janela simétrica do aviso a caminho (0.2.106); mantém coordenadas, cancelamento e avaliação. O nome da contraparte profissional segue o leitor `autor` (0.2.89, #519), não o JWT.';
revoke execute on function privado.turno_em_json(uuid, uuid) from public, anon, authenticated;
grant execute on function privado.turno_em_json(uuid, uuid) to service_role;

-- O comentário de `nome_do_profissional_para` (20261116220000) prometia o nome curto na exportação "até o ajuste do
-- turno_em_json". O ajuste entrou nesta migração: recria o comentário, no mesmo arquivo, para o catálogo não mentir.
comment on function privado.nome_do_profissional_para(uuid, uuid) is
  'O nome do profissional como o leitor o vê (contrato 0.2.89): inteiro para o próprio profissional e para o contratante com vínculo vigente (candidatura, turno ou equipe); "Maria L." para todo outro leitor; "Conta encerrada" para conta anonimizada. perfil_publico_profissional o usa com auth.uid(); privado.turno_em_json o usa com o leitor que recebe (`autor`), por isso a exportação do contratante (privado.meus_dados, pela Edge Function, sem sessão) e meus_turnos trazem o nome inteiro de quem tem turno com ele (#519).';

-- ═══ supabase/migrations/20261127041000_reenvio_otp_cooldown_30s.sql (byte a byte) ═══
-- Torna o cooldown mínimo de reenvio OTP do desafio `login_dispositivo` configurável em
-- `privado.config_auth` (default seguro 60s, reduzível para 30s somente após alinhamento de
-- `max_frequency` no Supabase Auth do ambiente), preservando teto de 3 reenvios por desafio,
-- expiração de 10 minutos, reserva atômica pré-fetch e todas as guardas de rate limit/anti-replay.

alter table privado.config_auth
  add column if not exists cooldown_reenvio_otp_segundos integer not null default 60
  check (cooldown_reenvio_otp_segundos in (30, 60));

create or replace function privado.reservar_reenvio_desafio(
  p_desafio_id uuid
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_agora      timestamptz := privado.agora();
  v_nova_exp   timestamptz := v_agora + interval '10 minutes';
  v_cooldown   integer     := 60;
  v_row        privado.desafios_dispositivo%rowtype;
begin
  select coalesce(c.cooldown_reenvio_otp_segundos, 60)
    into v_cooldown
    from privado.config_auth c
   where c.unica = true;

  v_cooldown := case when v_cooldown in (30, 60) then v_cooldown else 60 end;

  -- Mantém o mesmo desafio_id e NÃO incrementa tentativas de verificação OTP.
  -- Exige cooldown mínimo configurável (default 60s, mínimo 30s) e teto de 3 reenvios por desafio.
  update privado.desafios_dispositivo
     set reenvios          = reenvios + 1,
         ultimo_reenvio_em = v_agora,
         expira_em         = v_nova_exp
   where id = p_desafio_id
     and usado_em is null
     and expira_em > v_agora
     and reenvios < 3
     and coalesce(ultimo_reenvio_em, criado_em) <= v_agora - make_interval(secs => v_cooldown)
  returning * into v_row;

  if found then
    return jsonb_build_object(
      'status',            'ok',
      'desafio_id',        v_row.id,
      'email_normalizado', v_row.email_normalizado,
      'email_hash',        v_row.email_hash,
      'expira_em',         v_row.expira_em,
      'cooldown_segundos', v_cooldown
    );
  end if;

  select * into v_row from privado.desafios_dispositivo where id = p_desafio_id;
  if not found or v_row.expira_em <= v_agora then
    return jsonb_build_object('status', 'desafio_expirado');
  end if;
  if v_row.usado_em is not null then
    return jsonb_build_object('status', 'desafio_ja_usado');
  end if;
  return jsonb_build_object('status', 'limite_excedido');
end $$;

revoke execute on function privado.reservar_reenvio_desafio(uuid) from public, anon, authenticated;

-- ═══ supabase/migrations/20261127050000_criar_desafio_devolve_cooldown_efetivo.sql (byte a byte) ═══
-- Propaga o cooldown efetivo (`privado.config_auth.cooldown_reenvio_otp_segundos`, default 60s,
-- permitido apenas 30 ou 60) já na criação do desafio OTP (`privado.criar_desafio_dispositivo`),
-- permitindo que `POST /functions/v1/autenticar-senha` devolva o campo opcional `reenviar_em_segundos`
-- sem nunca inventar 30s antes da configuração do ambiente.

create or replace function privado.criar_desafio_dispositivo(
  p_usuario_id uuid,
  p_email      text,
  p_email_hash text,
  p_plataforma text
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_agora    timestamptz := privado.agora();
  v_expira   timestamptz := v_agora + interval '10 minutes';
  v_cooldown integer     := 60;
  v_id       uuid;
begin
  select coalesce(c.cooldown_reenvio_otp_segundos, 60)
    into v_cooldown
    from privado.config_auth c
   where c.unica = true;

  v_cooldown := case when v_cooldown in (30, 60) then v_cooldown else 60 end;

  insert into privado.desafios_dispositivo (
    usuario_id, email_normalizado, email_hash, plataforma, criado_em, expira_em
  )
  values (
    p_usuario_id, lower(btrim(p_email)), p_email_hash, p_plataforma, v_agora, v_expira
  )
  returning id into v_id;

  return jsonb_build_object(
    'desafio_id',        v_id,
    'expira_em',         v_expira,
    'cooldown_segundos', v_cooldown
  );
end $$;

revoke execute on function privado.criar_desafio_dispositivo(uuid, text, text, text) from public, anon, authenticated;

-- ═══ supabase/migrations/20261127051000_configuracao_do_app_reenviar_otp_em_segundos.sql (byte a byte) ═══
-- Expõe o campo opcional `reenviar_otp_em_segundos` (30 ou 60, fallback 60) em
-- `public.configuracao_do_app(plataforma, versao_app)`, lido de
-- `privado.config_auth.cooldown_reenvio_otp_segundos` (`unica = true`).
--
-- Invariante: descreve a política efetiva do backend (não prova sozinho `max_frequency`
-- do Auth; a virada para 30 segue condicionada à confirmação do operador por ambiente).
-- Preserva grants (`anon`, `authenticated`), `search_path = ''` e não expõe nenhuma
-- outra coluna privada de `privado.config_auth`.

create or replace function public.configuracao_do_app(plataforma text default null, versao_app text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_config   privado.configuracao_app;
  v_versao   text := case when versao_app ~ '^[0-9]{1,6}(\.[0-9]{1,6}){0,3}$' then versao_app end;
  v_cooldown integer := 60;
begin
  if plataforma is null or btrim(plataforma) = '' then perform public.erro(422,'campo_obrigatorio','plataforma'); end if;
  if not plataforma = any(enum_range(null::public.plataforma)::text[]) then
    perform public.erro(422,'campo_invalido','plataforma');
  end if;
  select c.* into v_config from privado.configuracao_app c where c.plataforma::text = configuracao_do_app.plataforma;
  if not found then perform public.erro(404,'nao_encontrado','plataforma'); end if;

  select coalesce(a.cooldown_reenvio_otp_segundos, 60)
    into v_cooldown
    from privado.config_auth a
   where a.unica = true;

  v_cooldown := case when v_cooldown in (30, 60) then v_cooldown else 60 end;

  return jsonb_build_object(
    'plataforma', v_config.plataforma,
    'versao_minima', v_config.versao_minima,
    'versao_recomendada', v_config.versao_recomendada,
    'url_da_loja', v_config.url_da_loja,
    'mensagem', v_config.mensagem,
    'reenviar_otp_em_segundos', v_cooldown,
    'recursos', jsonb_build_object(
      'foto_de_perfil', privado.recurso_na_versao('foto_de_perfil', configuracao_do_app.plataforma, v_versao),
      'chamada_direta', privado.recurso_na_versao('chamada_direta', configuracao_do_app.plataforma, v_versao),
      'perfil_rico',    privado.recurso_na_versao('perfil_rico',    configuracao_do_app.plataforma, v_versao),
      'checkin_por_codigo', privado.recurso_na_versao('checkin_por_codigo', configuracao_do_app.plataforma, v_versao),
      'busca_profissionais', privado.recurso_na_versao('busca_profissionais', configuracao_do_app.plataforma, v_versao)
                             and privado.recurso_na_versao('chamada_direta', configuracao_do_app.plataforma, v_versao)));
end $$;

revoke execute on function public.configuracao_do_app(text, text) from public;
grant  execute on function public.configuracao_do_app(text, text) to anon, authenticated;

-- ═══ supabase/migrations/20261127060000_solicitar_upload_midia_v2.sql (byte a byte) ═══
-- B-102 (Fase 2, fatia a): `public.solicitar_upload_midia_v2`, o pedido de envio da foto com o token FORA da URL.
--
-- A v1 devolve `upload_url` com `&token=<64 hex>` na query, e o log do gateway grava o caminho inteiro com a query
-- (medido no Supabase local: o token aparece em `metadata.request.path`; um cabeçalho personalizado, não). A v2 devolve a
-- `upload_url` só com `midia_id` e o token no campo `upload_token`; o app o manda no cabeçalho `X-Upload-Token` do PUT para
-- `enviar-midia`. Contrato 0.2.119 (frila-docs#309): mudança de forma do 200 não cabe na v1, vira operação nova.
--
-- Mesma entrada, mesmas recusas e mesma validade da `solicitar_upload_midia` (corpo de 20261124020000, 15 min): o
-- `upload_url` é a única diferença e `upload_token` o único campo novo. A resposta não traz `upload_url_miniatura`
-- (descontinuado na 0.2.57). A v1 NÃO muda e segue valendo, sem aviso de descontinuação, até a versão mínima do app subir.
-- O token continua opaco (32 bytes) e só o seu SHA-256 vai ao banco; `privado.consumir_token_upload` não muda.
-- A `enviar-midia` ler o cabeçalho `X-Upload-Token` é a fatia (b), em outro PR.

create or replace function public.solicitar_upload_midia_v2(tipo text, mime text, bytes bigint, estabelecimento_id uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := privado.usuario_midia(true);
  v_id uuid := gen_random_uuid();
  v_path text := 'perfil/' || v_id || '.jpg';
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
  v_url text;
begin
  if tipo is distinct from 'foto_perfil' then perform public.erro(422,'midia_invalida','tipo_indisponivel'); end if;
  if mime is distinct from 'image/jpeg' then perform public.erro(422,'midia_invalida','formato'); end if;
  if bytes is null or bytes <= 0 or bytes > 5242880 then perform public.erro(422,'midia_invalida','tamanho'); end if;
  if estabelecimento_id is not null then
    if not privado.eh_membro(estabelecimento_id) then perform public.erro(403,'sem_permissao'); end if;
  else
    perform privado.exigir_perfil('profissional');
  end if;
  insert into privado.midia(id,dono_usuario_id,estabelecimento_id,dono_tipo,tipo,storage_path,mime,bytes,
                            upload_token_hash,upload_expira_em)
    values (v_id,v_uid,estabelecimento_id,case when estabelecimento_id is null then 'profissional' else 'estabelecimento' end,
      tipo,v_path,mime,bytes,
      encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), privado.agora() + interval '15 minutes');
  v_url := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'enviar_midia_function_url' limit 1),
    nullif(current_setting('frila.enviar_midia_function_url', true), ''),
    (select replace(decrypted_secret, '/despachar', '/enviar-midia')
       from vault.decrypted_secrets where name = 'edge_function_url' limit 1),
    'http://127.0.0.1:54321/functions/v1/enviar-midia');
  return jsonb_build_object('midia_id',v_id,
    'upload_url', v_url || '?midia_id=' || v_id,
    'upload_token', v_token,
    'expira_em',privado.agora() + interval '15 minutes');
end $$;

comment on function public.solicitar_upload_midia_v2(text, text, bigint, uuid) is
  'Pede a URL e o token para enviar uma foto, com o token fora da URL (contrato 0.2.119, B-102 fase 2). Mesmas regras da solicitar_upload_midia; a upload_url leva só o midia_id e o token vem em upload_token, para o cabeçalho X-Upload-Token do PUT para enviar-midia.';

revoke all on function public.solicitar_upload_midia_v2(text, text, bigint, uuid) from public, anon;
grant execute on function public.solicitar_upload_midia_v2(text, text, bigint, uuid) to authenticated;

-- ═══ supabase/migrations/20261127070000_painel_estabelecimento_origem.sql (byte a byte) ═══
-- Z0HbaZ0P: `public.painel_estabelecimento` passa a devolver `vaga.origem` (`VagaResumo.origem`, contrato 0.2.55).
--
-- O contrato declara `origem` (`publicacao` | `chamada_direta`) em `VagaResumo`, e `VagaNoPainel.vaga` o referencia. A definição
-- vigente (20261112100000_confirmacao_tardia_24h.sql) montava `vaga` com 7 chaves e não o incluía: o app lia toda vaga da casa como
-- publicação, e o botão "Acompanhar chamadas" de Minhas vagas (iOS e Android) nunca aparecia para a vaga direta.
--
-- Corpo de 20261112100000 com uma única linha nova no objeto `vaga`: `'origem', v.origem`. Assinatura, `security definer set
-- search_path = ''`, grants, comentário e todo o resto ficam iguais. `vaga.origem` é `not null default 'publicacao'` com CHECK nos
-- dois valores (20261107300000), então o campo sai sempre preenchido.
--
-- Não muda a superfície: o contrato já declara `VagaResumo.origem` desde a 0.2.55 e a resposta passa a casar com ele.
-- contrato: corpo-sem-mudanca-de-superficie public.painel_estabelecimento 0.2.121

create or replace function public.painel_estabelecimento(
  estabelecimento_id uuid,
  de                 timestamptz,
  ate                timestamptz
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid       uuid := (select auth.uid());
  v_estab     uuid := painel_estabelecimento.estabelecimento_id;
  v_de        timestamptz := painel_estabelecimento.de;
  v_ate       timestamptz := painel_estabelecimento.ate;
  v_agora     timestamptz;
  v_vagas     jsonb;
  v_pendentes jsonb;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  if exists (select 1 from public.usuario u where u.id = v_uid and u.estado = 'anonimizada') then
    perform public.erro(401, 'nao_autenticado');
  end if;

  if v_estab is null or not privado.eh_membro(v_estab) then
    perform public.erro(403, 'sem_permissao');
  end if;

  if v_de is null then
    perform public.erro(422, 'campo_obrigatorio', 'de');
  end if;
  if v_ate is null then
    perform public.erro(422, 'campo_obrigatorio', 'ate');
  end if;

  v_agora := privado.agora();

  select coalesce(jsonb_agg(jsonb_build_object(
           'vaga', jsonb_build_object(
              'id',                    v.id,
              'funcao',                f.nome,
              'local',                 v.local,
              'regiao_administrativa', v.regiao_administrativa,
              'inicio_em',             v.inicio_em,
              'fim_em',                v.fim_em,
              'valor_centavos',        v.valor_centavos,
              -- 0.2.55 (VagaResumo.origem): sem ele a vaga direta é lida como publicação e o "Acompanhar chamadas" nunca aparece.
              'origem',                v.origem),
           'modo',   v.modo,
           'estado', v.estado,
           -- 0.2.41: Quantas posições republicar_posicoes_restantes republicaria agora (ou nulo)
           'republicavel_em_urgencia',
              (select case when r.restantes > 0 and r.motivo is null then r.restantes else null end
                 from privado.republicacao_da_selecao(v.id) r),
           -- A casa vê "oculta pela Equipe"; o estado segue o do ciclo de vida (0.2.23).
           'oculta', privado.vaga_oculta(v.id),
           'alerta_vaga_vazia',
              v.estado = 'publicada'
              and v_agora >= v.inicio_em - v.alerta_antecedencia
              and v_agora <  v.inicio_em
              and exists (select 1 from public.posicao pa
                           where pa.vaga_id = v.id and pa.estado = 'aberta'),
           'candidatos_pendentes',
              (select count(distinct c.profissional_id)
                 from public.candidatura c
                 join public.posicao pc on pc.id = c.posicao_id
                where pc.vaga_id = v.id
                  and c.estado = 'pendente'
                  and not privado.bloqueado_com_estabelecimento(
                            privado.usuario_do_profissional(c.profissional_id), v_estab)),
           'posicoes',
              (select coalesce(jsonb_agg(jsonb_build_object(
                        'id',                    p.id,
                        'estado',                p.estado,
                        'profissional',          case when p.profissional_id is null then null
                                                      else privado.perfil_publico_profissional(p.profissional_id) end,
                        'turno_id',              t.id,
                        'verificacao',           t.verificacao,
                        'em_atraso',             p.estado = 'confirmada'
                                                 and t.checkin_em is null
                                                 and v_agora >= p.inicio_em + interval '15 minutes'
                                                 and v_agora <  p.fim_em,
                        'a_caminho_em',          t.a_caminho_em,
                        'checkin_em',            t.checkin_em,
                        'checkin_tipo',          t.checkin_tipo,
                        'checkin_confirmado_em', t.checkin_confirmado_em,
                        'cancelamento',          case
                          when p.estado = 'cancelada' and p.profissional_id is not null then
                            (select jsonb_build_object(
                               'causa', case
                                 when o.motivo = 'reabertura_por_atraso' then 'reabertura_por_atraso'
                                 when o.motivo = 'no_show_sem_checkin' then 'no_show_sem_checkin'
                                 when o.motivo in ('exclusão de conta', 'suspensão de conta') then 'outro'
                                 when o.motivo = 'vaga_cancelada' then 'estabelecimento'
                                 when o.autor_id = privado.usuario_do_profissional(p.profissional_id) then 'profissional'
                                 else 'estabelecimento'
                               end,
                               'falta', p.falta,
                               'motivo', case
                                 when o.motivo in ('reabertura_por_atraso', 'no_show_sem_checkin', 'exclusão de conta', 'suspensão de conta', 'vaga_cancelada')
                                   then null
                                 else o.motivo
                               end,
                               'cancelada_em', o.criada_em)
                               from public.ocorrencia o
                              where o.posicao_id = p.id
                                and o.tipo = 'cancelamento'
                              order by o.criada_em desc
                              limit 1)
                          else null end)
                      order by p.id), '[]'::jsonb)
                 from public.posicao p
                 left join public.turno t on t.posicao_id = p.id
                where p.vaga_id = v.id))
         order by v.inicio_em, v.id), '[]'::jsonb)
    into v_vagas
    from public.vaga v
    join public.funcao f on f.id = v.funcao_id
   where v.estabelecimento_id = v_estab
     and v.inicio_em < v_ate
     and v.fim_em    > v_de;

  select coalesce(jsonb_agg(t.id order by t.checkin_em, t.id), '[]'::jsonb)
    into v_pendentes
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
    join public.vaga v    on v.id = p.vaga_id
   where v.estabelecimento_id = v_estab
     and v.inicio_em < v_ate
     and v.fim_em    > v_de
     and p.estado in ('confirmada', 'cumprida')
     and t.checkin_tipo = 'manual'
     and t.verificacao = 'pendente'
     and t.checkin_confirmado_em is null;

  return jsonb_build_object(
    'estabelecimento_id', v_estab,
    'vagas',              v_vagas,
    'checkins_pendentes', v_pendentes);
end $$;

comment on function public.painel_estabelecimento(uuid, timestamptz, timestamptz) is
  'Vagas, candidatos, contratados, check-ins, cancelamentos e republicável em urgência do estabelecimento (RF20, RF13, RF14, RN12, UC07, D1-C). Contrato 0.2.41. checkins_pendentes lista apenas turnos com verificacao = pendente. Desde 0.2.55 vaga.origem (publicacao ou chamada_direta).';

revoke execute on function public.painel_estabelecimento(uuid, timestamptz, timestamptz) from public, anon;
grant  execute on function public.painel_estabelecimento(uuid, timestamptz, timestamptz) to authenticated;

-- ═══ supabase/migrations/20261127071000_detalhe_vaga_origem.sql (byte a byte) ═══
-- Z0HbaZ0P (acréscimo): `public.detalhe_vaga` passa a devolver `origem` e `vaga_origem_id` (`Vaga.origem` e `Vaga.vaga_origem_id`, contrato
-- 0.2.55 e 0.2.56, ambos opcionais). A definição vigente (20261107300000_chamada_direta_vaga.sql) não os incluía: o app lia a vaga direta
-- e a vaga republicada a partir dela como publicação comum. Irmã de 20261127070000 (painel_estabelecimento, mesma família).
--
-- Corpo de 20261107300000 com duas chaves a mais no fim do objeto. Assinatura, `security definer set search_path = ''`, as recusas e os
-- grants não mudam. `vaga_origem_id` sai nulo na vaga que não nasceu de uma direta, e o schema aceita nulo.
--
-- Não muda a superfície: o contrato já declara os dois campos.
-- contrato: corpo-sem-mudanca-de-superficie public.detalhe_vaga 0.2.121

create or replace function public.detalhe_vaga(vaga_id uuid)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid  uuid := (select auth.uid());
  v_ref  extensions.geography;
  v_demo boolean;
  v      public.vaga%rowtype;
  v_f    public.funcao%rowtype;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_perfil('profissional');

  if detalhe_vaga.vaga_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'vaga_id');
  end if;

  v_demo := privado.conta_de_demonstracao();

  select * into v from public.vaga g where g.id = detalhe_vaga.vaga_id;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Vaga direta (0.2.55): 404 indistinguível de inexistente para quem não é da casa nem
  -- ocupa a posição. O profissional chamado, antes do aceite, lê só por detalhe_chamada.
  if v.origem = 'chamada_direta'
     and not privado.eh_membro(v.estabelecimento_id)
     and not privado.ocupa_posicao_na_vaga(v.id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if not exists (select 1 from public.usuario u
                  where u.id = v.publicado_por and u.demonstracao = v_demo) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if privado.bloqueado_com_estabelecimento(v_uid, v.estabelecimento_id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Ocultada pela Equipe Frila: some para quem procura turno. Quem já está nela (o
  -- confirmado segue confirmado, a candidatura segue pendente) ainda a abre, com
  -- `oculta: true` (contrato 0.2.23).
  if privado.vaga_oculta(v.id)
     and not privado.ocupa_posicao_na_vaga(v.id)
     and not privado.candidatou_na_vaga(v.id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  select * into v_f from public.funcao f where f.id = v.funcao_id;

  select p.ponto_base into v_ref from public.profissional p where p.usuario_id = v_uid;

  return jsonb_build_object(
    'id',                    v.id,
    'estabelecimento',       privado.estabelecimento_publico(v.estabelecimento_id),
    'funcao',                privado.funcao_em_json(v_f.*),
    'inicio_em',             v.inicio_em,
    'fim_em',                v.fim_em,
    'local',                 v.local,
    'regiao_administrativa', v.regiao_administrativa,
    'ponto',                 privado.ponto_em_json(v.ponto),
    'distancia_km',          case when v_ref is null then null
                                  else round((extensions.st_distance(v.ponto, v_ref) / 1000)::numeric, 2) end,
    'valor_centavos',        v.valor_centavos,
    'posicoes',              v.posicoes,
    'posicoes_abertas',      privado.posicoes_candidataveis(v.id, privado.agora()),
    'inclusos',              privado.inclusos_em_json(v.*),
    'responsavel_local',     v.responsavel_local,
    'traje',                 v.traje,
    'participa_rateio',      v.participa_rateio,
    'observacoes',           v.observacoes,
    'modo',                  v.modo,
    'estado',                v.estado,
    'oculta',                privado.vaga_oculta(v.id),
    'publicado_em',          v.publicado_em,
    -- 0.2.55 / 0.2.56 (Vaga.origem, Vaga.vaga_origem_id): de onde a vaga nasceu e, na vaga normal criada a partir de uma direta, o id da direta.
    'origem',                v.origem,
    'vaga_origem_id',        v.vaga_origem_id);
end $$;

comment on function public.detalhe_vaga(uuid) is
  'Detalhe da vaga para quem ainda não se candidatou (RF04, UC03). Sem documento e sem contato (RN10). Vaga escondida por bloqueio ou por demonstração responde 404, e não 403: o 403 confirmaria que ela existe. Depois do início, posicoes_abertas conta só as reabertas por atraso dentro do prazo (contrato 0.2.19). Expõe regiao_administrativa no schema Vaga / VagaDetalhe. Vaga direta (origem chamada_direta, 0.2.55): 404 a quem não é da casa nem ocupa a posição. Desde 0.2.55 traz origem e vaga_origem_id.';

revoke execute on function public.detalhe_vaga(uuid) from public, anon;
grant  execute on function public.detalhe_vaga(uuid) to authenticated;

-- ═══ supabase/migrations/20261127072000_turno_vaga_origem.sql (byte a byte) ═══
-- A vaga dentro de `Turno` não levava `origem`: o contrato já tem `VagaResumo.origem` (0.2.55, "ausente vale
-- `publicacao`"), mas `privado.turno_em_json` montava `vaga` sem a chave. No app, toda vaga direta
-- (`chamada_direta`) parecia vaga normal, e a tela de cancelar do profissional não tinha como distinguir.
--
-- Corpo de 20261126120000 com uma linha a mais: `'origem', v.origem` no objeto `vaga`. Vale para `meus_turnos` e para a
-- exportação (`privado.meus_dados`, coleção `turnos`), que usam esta função. Sem mudança de assinatura, de contrato nem
-- de RPC pública.

create or replace function privado.turno_em_json(turno uuid, autor uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id',         t.id,
    'posicao_id', t.posicao_id,
    'confirmado_em', p.confirmado_em,
    'vaga', jsonb_build_object(
      'id',                    v.id,
      'origem',                v.origem,
      'funcao',                f.nome,
      'local',                 v.local,
      'regiao_administrativa', v.regiao_administrativa,
      'ponto',                 case
                                 -- 1. Membro do estabelecimento da vaga: lê coordenadas da própria casa
                                 when exists (
                                   select 1 from public.membro_estabelecimento m
                                    where m.estabelecimento_id = v.estabelecimento_id
                                      and m.usuario_id = autor
                                 )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 2. Profissional alocado no turno:
                                 --    - Visível enquanto confirmado (futuro / em andamento, LGPD art. 7º, V)
                                 --    - Visível se cumprido e presença verificada (LGPD art. 7º, VI)
                                 when privado.usuario_do_profissional(p.profissional_id) = autor
                                   and (
                                     p.estado = 'confirmada'
                                     or (p.estado = 'cumprida' and t.verificacao = 'verificado')
                                   )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 3. Nos demais casos (cancelado, não verificado, ou terceiros): nulo (LGPD art. 6º, III)
                                 else null
                               end,
      'inicio_em',             v.inicio_em,
      'fim_em',                v.fim_em,
      'valor_centavos',        v.valor_centavos),
    'contraparte', case
      when privado.usuario_do_profissional(p.profissional_id) = autor
        then privado.estabelecimento_publico(v.estabelecimento_id)
        -- 0.2.89: o nome segue o leitor (`autor`), não `auth.uid()`. A exportação (`privado.meus_dados`) roda pelo
        -- service_role, sem JWT; sem isto o nome saía curto ("Maria L.") para o contratante com turno (#519).
        else privado.perfil_publico_profissional(p.profissional_id)
             || jsonb_build_object('nome', privado.nome_do_profissional_para(p.profissional_id, autor)) end,
    'contato_visivel_ate',     p.fim_em + interval '7 days',
    'a_caminho_em',            t.a_caminho_em,
    'checkin_em',              t.checkin_em,
    'checkin_tipo',            t.checkin_tipo,
    'checkin_distancia_m',     t.checkin_distancia_m,
    'checkin_confirmado_em',   t.checkin_confirmado_em,
    'checkout_em',             t.checkout_em,
    'checkout_distancia_m',    t.checkout_distancia_m,
    'verificacao',             t.verificacao,
    'valor_acordado_centavos', t.valor_acordado_centavos,
    'pode_avaliar',            privado.pode_avaliar(t.id, autor),
    'estado',                  p.estado,
    'avaliacao',               (
      select jsonb_build_object(
        'turno_id',  a.turno_id,
        'resposta',  a.resposta,
        'criada_em', a.criada_em
      )
      from public.avaliacao a
      where a.turno_id = t.id
        and a.alvo_tipo = case
          when privado.usuario_do_profissional(p.profissional_id) = autor then 'estabelecimento'
          else 'profissional'
        end
    ),
    'cancelamento',            case
                                 when p.estado = 'cancelada'
                                   then privado.cancelamento_do_turno(p.id)
                                 else null
                               end)
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
    join public.vaga v    on v.id = p.vaga_id
    join public.funcao f  on f.id = v.funcao_id
   where t.id = turno
$$;

comment on function privado.turno_em_json(uuid, uuid) is
  'Turno com confirmado_em para janela simétrica do aviso a caminho (0.2.106); mantém coordenadas, cancelamento e avaliação. O nome da contraparte profissional segue o leitor `autor` (0.2.89, #519), não o JWT. A vaga leva `origem` (VagaResumo.origem, 0.2.55): sem a chave o app lê a vaga direta como publicação.';
revoke execute on function privado.turno_em_json(uuid, uuid) from public, anon, authenticated;
grant execute on function privado.turno_em_json(uuid, uuid) to service_role;

-- ═══ supabase/migrations/20261127100000_publicar_vaga_chave_antes_do_corpo.sql (byte a byte) ═══
-- ZFwcL4of: `public.publicar_vaga` confere a chave de idempotência (`chave_cliente`, RF04) ANTES do corpo (`privado.validar_nova_vaga`), como a `publicar_escala`.
--
-- Na definição vigente (20261117030000) o corpo inteiro era conferido antes da chave. No reenvio, nenhuma recusa de conteúdo provava que a primeira tentativa
-- não gravou: se a 1ª publicação gravou e a resposta se perdeu, e o reenvio chega depois que o início passou (ou sem a antecedência da seleção, ou com a função
-- desativada), a RPC recusava com 422, o app soltava a chave e a pessoa publicava OUTRA vaga. Android e iOS.
--
-- Corpo de 20261117030000 com o bloco da chave movido para antes de `validar_nova_vaga`; nada mais muda. A ordem das recusas que vêm antes do corpo
-- (401, perfil, conta suspensa, membro) é a mesma, então a chave só é consultada por quem é da casa. Sem chave (nula) nada casa e o corpo recusa como antes.
-- Assinatura, `security definer set search_path = ''`, grants e a forma da resposta (`vaga_id`, `posicoes`) não mudam.
-- contrato: corpo-sem-mudanca-de-superficie public.publicar_vaga 0.2.121

create or replace function public.publicar_vaga(
  estabelecimento_id      uuid,
  funcao_id               uuid,
  inicio_em               timestamptz,
  fim_em                  timestamptz,
  local                   text,
  ponto                   jsonb,
  valor_centavos          bigint,
  posicoes                integer,
  inclui_refeicao         boolean,
  inclui_transporte       boolean,
  exige_material_proprio  boolean,
  responsavel_local       text,
  modo                    public.modo_preenchimento,
  chave                   uuid,
  traje                   text    default null,
  participa_rateio        boolean default null,
  observacoes             text    default null,
  alerta_antecedencia_min int     default 180,
  regiao_administrativa   text    default null
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid       uuid := (select auth.uid());
  v_estab_id  uuid;
  v_nova      public.vaga;
  v_vaga      public.vaga%rowtype;
  v_posicoes  uuid[];
  v_eh_demo   boolean;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  perform privado.exigir_perfil('contratante');

  if exists (select 1 from public.usuario u
              where u.id = v_uid and u.estado = 'suspensa') then
    perform public.erro(403, 'sem_permissao', 'conta_suspensa');
  end if;

  v_eh_demo := privado.conta_de_demonstracao();

  -- Resolução resiliente do estabelecimento para demonstração
  if publicar_vaga.estabelecimento_id is null and v_eh_demo then
    select m.estabelecimento_id into v_estab_id
      from public.membro_estabelecimento m
     where m.usuario_id = v_uid
     limit 1;
    if v_estab_id is null then
      v_estab_id := 'de000000-0000-4000-8000-000000000010'::uuid;
    end if;
  else
    v_estab_id := publicar_vaga.estabelecimento_id;
  end if;

  if v_eh_demo and not privado.eh_membro(v_estab_id) then
    insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
    values (v_uid, v_estab_id, 'administrador')
    on conflict do nothing;
  end if;

  if not privado.eh_membro(v_estab_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  -- RF04: a chave de idempotência do cliente, ANTES do corpo (como a `publicar_escala`). O reenvio de uma publicação que já gravou devolve a vaga
  -- gravada sem conferir o corpo de novo: uma recusa de conteúdo que depende do relógio (início no passado, antecedência da seleção) ou do catálogo
  -- (função ou região desativada, piso e teto) não prova que a primeira tentativa não gravou, e o app soltaria a chave e publicaria OUTRA vaga.
  select * into v_vaga
    from public.vaga g
   where g.estabelecimento_id = v_estab_id
     and g.chave_cliente = publicar_vaga.chave;

  if found then
    select array_agg(p.id order by p.id) into v_posicoes
      from public.posicao p where p.vaga_id = v_vaga.id;
    return jsonb_build_object('vaga_id', v_vaga.id,
                              'posicoes', to_jsonb(coalesce(v_posicoes, '{}'::uuid[])));
  end if;

  -- O corpo: RN02, região, valores, horário, RN24, diretriz 1.2 e ponto, na ordem de sempre.
  v_nova := privado.validar_nova_vaga(
    null, 200, v_estab_id, v_eh_demo,
    publicar_vaga.funcao_id, publicar_vaga.inicio_em, publicar_vaga.fim_em,
    publicar_vaga.local, publicar_vaga.ponto, publicar_vaga.valor_centavos, publicar_vaga.posicoes,
    publicar_vaga.inclui_refeicao, publicar_vaga.inclui_transporte,
    publicar_vaga.exige_material_proprio, publicar_vaga.responsavel_local, publicar_vaga.modo,
    publicar_vaga.chave, publicar_vaga.traje, publicar_vaga.participa_rateio,
    publicar_vaga.observacoes, publicar_vaga.alerta_antecedencia_min,
    publicar_vaga.regiao_administrativa);

  begin
    insert into public.vaga (
      estabelecimento_id, funcao_id, inicio_em, fim_em, local, regiao_administrativa, ponto,
      valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
      exige_material_proprio, responsavel_local, traje, participa_rateio,
      observacoes, modo, alerta_antecedencia, publicado_por, chave_cliente)
    values (
      v_nova.estabelecimento_id, v_nova.funcao_id, v_nova.inicio_em, v_nova.fim_em,
      v_nova.local, v_nova.regiao_administrativa, v_nova.ponto,
      v_nova.valor_centavos, v_nova.posicoes, v_nova.inclui_refeicao, v_nova.inclui_transporte,
      v_nova.exige_material_proprio, v_nova.responsavel_local, v_nova.traje,
      v_nova.participa_rateio, v_nova.observacoes, v_nova.modo, v_nova.alerta_antecedencia,
      v_uid, v_nova.chave_cliente)
    returning * into v_vaga;
  exception
    when unique_violation then
      select * into v_vaga
        from public.vaga g
       where g.estabelecimento_id = v_estab_id
         and g.chave_cliente = publicar_vaga.chave;
      select array_agg(p.id order by p.id) into v_posicoes
        from public.posicao p where p.vaga_id = v_vaga.id;
      return jsonb_build_object('vaga_id', v_vaga.id,
                                'posicoes', to_jsonb(coalesce(v_posicoes, '{}'::uuid[])));
  end;

  insert into public.posicao (vaga_id, inicio_em, fim_em)
  select v_vaga.id, v_vaga.inicio_em, v_vaga.fim_em
    from generate_series(1, publicar_vaga.posicoes);

  select array_agg(p.id order by p.id) into v_posicoes
    from public.posicao p where p.vaga_id = v_vaga.id;

  -- Isolamento de demonstração: contas de demonstração não entram na fila de despacho
  if not v_eh_demo then
    perform pgmq.send('despacho', jsonb_build_object(
      'vaga_id',      v_vaga.id,
      'publicada_em', v_vaga.publicado_em));
  end if;

  return jsonb_build_object('vaga_id', v_vaga.id, 'posicoes', to_jsonb(v_posicoes));
end $$;

comment on function public.publicar_vaga(
  uuid, uuid, timestamptz, timestamptz, text, jsonb, bigint, integer,
  boolean, boolean, boolean, text, public.modo_preenchimento, uuid,
  text, boolean, text, int, text
) is
  'Publica uma vaga e enfileira o despacho no pgmq. Idempotente pela chave gerada pelo app. regiao_administrativa obrigatória (0.2.20) e validada contra o catálogo ativo (RN44). O corpo é conferido por privado.validar_nova_vaga, a mesma conferência de cada item de publicar_escala (0.2.96). Desde a ZFwcL4of a chave é conferida antes do corpo: o reenvio devolve a vaga gravada mesmo que o corpo já não seja válido.';

-- ═══ supabase/migrations/20261127110000_midia_enviada_em.sql (byte a byte) ═══
-- Z8V10ATg: `privado.midia_em_json` passa a devolver `enviada_em` (`Midia.enviada_em`, contrato 0.2.54), igual a `privado.midia.criado_em`.
--
-- O contrato `Midia` declara `enviada_em` e `decidida_em`; a definição vigente (20261108060000) não devolvia nenhum dos dois, e o iOS ordena as fotos
-- do dono por `enviadaEm`. Este PR faz só `enviada_em`. `decidida_em` precisa de decisão (usar `atualizado_em` nos estados decididos ou criar uma coluna
-- nova que guarde o instante da decisão) e fica de fora: ver o corpo do PR.
--
-- Corpo de 20261108060000 com uma chave a mais no fim do objeto. Assinatura, `stable security definer set search_path = ''` e permissões não mudam.
-- `privado.midia_em_json` alimenta `minhas_midias`, `confirmar_upload_midia`, `pedir_nova_analise_midia` e a exportação do titular (`privado.meus_dados`):
-- todas passam a trazer `enviada_em`. Função de `privado`: não toca a superfície pública do contrato (o campo já é declarado).

create or replace function privado.midia_em_json(m privado.midia) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', m.id,
    'tipo', m.tipo,
    'estado', case when m.estado = 'expurgada' then 'removida' else m.estado end,
    'motivo_recusa', m.motivo_recusa,
    'pode_pedir_nova_analise', privado.midia_pode_pedir_nova_analise(m),
    'estabelecimento_id', m.estabelecimento_id,
    -- `Midia.enviada_em` (contrato 0.2.54): quando a mídia foi enviada. O que o app usa para ordenar as fotos do dono.
    'enviada_em', m.criado_em)
$$;

-- ═══ supabase/migrations/20261202140000_painel_em_atraso_limiar_da_reabertura.sql (byte a byte) ═══
-- z4JBxNcv: `em_atraso` do painel passa a usar o mesmo limiar de `reabrir_por_atraso`.
--
-- O painel marcava `em_atraso` 15 minutos depois do INÍCIO da posição, sem check-in. `reabrir_por_atraso`
-- (20261122190000_regra4_aceite_tardio.sql) recusa com `reabertura_antes_da_tolerancia` até 15 minutos depois de
-- `greatest(inicio_em, confirmado_em)`. Para o substituto que confirma DEPOIS do início, os prazos se separavam: o app
-- oferecia "Reabrir vaga" e o servidor recusava. `privado.alertar_atrasos` (push `atraso_15min`) já usa `greatest`.
--
-- Corpo de 20261127070000 com uma única mudança: `em_atraso` compara com `greatest(p.inicio_em, p.confirmado_em) + 15 min`.
-- `greatest` ignora nulo; sem `confirmado_em` o limiar é o início, como antes. Quem confirmou antes do início não muda.
-- Assinatura, `security definer set search_path = ''`, grants e o resto ficam iguais.
--
-- Não muda a superfície: o campo `em_atraso` já é declarado no contrato; só o instante em que vira verdadeiro.
-- contrato: corpo-sem-mudanca-de-superficie public.painel_estabelecimento 0.2.123

create or replace function public.painel_estabelecimento(
  estabelecimento_id uuid,
  de                 timestamptz,
  ate                timestamptz
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid       uuid := (select auth.uid());
  v_estab     uuid := painel_estabelecimento.estabelecimento_id;
  v_de        timestamptz := painel_estabelecimento.de;
  v_ate       timestamptz := painel_estabelecimento.ate;
  v_agora     timestamptz;
  v_vagas     jsonb;
  v_pendentes jsonb;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  if exists (select 1 from public.usuario u where u.id = v_uid and u.estado = 'anonimizada') then
    perform public.erro(401, 'nao_autenticado');
  end if;

  if v_estab is null or not privado.eh_membro(v_estab) then
    perform public.erro(403, 'sem_permissao');
  end if;

  if v_de is null then
    perform public.erro(422, 'campo_obrigatorio', 'de');
  end if;
  if v_ate is null then
    perform public.erro(422, 'campo_obrigatorio', 'ate');
  end if;

  v_agora := privado.agora();

  select coalesce(jsonb_agg(jsonb_build_object(
           'vaga', jsonb_build_object(
              'id',                    v.id,
              'funcao',                f.nome,
              'local',                 v.local,
              'regiao_administrativa', v.regiao_administrativa,
              'inicio_em',             v.inicio_em,
              'fim_em',                v.fim_em,
              'valor_centavos',        v.valor_centavos,
              -- 0.2.55 (VagaResumo.origem): sem ele a vaga direta é lida como publicação e o "Acompanhar chamadas" nunca aparece.
              'origem',                v.origem),
           'modo',   v.modo,
           'estado', v.estado,
           -- 0.2.41: Quantas posições republicar_posicoes_restantes republicaria agora (ou nulo)
           'republicavel_em_urgencia',
              (select case when r.restantes > 0 and r.motivo is null then r.restantes else null end
                 from privado.republicacao_da_selecao(v.id) r),
           -- A casa vê "oculta pela Equipe"; o estado segue o do ciclo de vida (0.2.23).
           'oculta', privado.vaga_oculta(v.id),
           'alerta_vaga_vazia',
              v.estado = 'publicada'
              and v_agora >= v.inicio_em - v.alerta_antecedencia
              and v_agora <  v.inicio_em
              and exists (select 1 from public.posicao pa
                           where pa.vaga_id = v.id and pa.estado = 'aberta'),
           'candidatos_pendentes',
              (select count(distinct c.profissional_id)
                 from public.candidatura c
                 join public.posicao pc on pc.id = c.posicao_id
                where pc.vaga_id = v.id
                  and c.estado = 'pendente'
                  and not privado.bloqueado_com_estabelecimento(
                            privado.usuario_do_profissional(c.profissional_id), v_estab)),
           'posicoes',
              (select coalesce(jsonb_agg(jsonb_build_object(
                        'id',                    p.id,
                        'estado',                p.estado,
                        'profissional',          case when p.profissional_id is null then null
                                                      else privado.perfil_publico_profissional(p.profissional_id) end,
                        'turno_id',              t.id,
                        'verificacao',           t.verificacao,
                        -- D06: os 15 minutos contam de greatest(início, confirmação), o mesmo limiar de reabrir_por_atraso.
                        'em_atraso',             p.estado = 'confirmada'
                                                 and t.checkin_em is null
                                                 and v_agora >= greatest(p.inicio_em, p.confirmado_em) + interval '15 minutes'
                                                 and v_agora <  p.fim_em,
                        'a_caminho_em',          t.a_caminho_em,
                        'checkin_em',            t.checkin_em,
                        'checkin_tipo',          t.checkin_tipo,
                        'checkin_confirmado_em', t.checkin_confirmado_em,
                        'cancelamento',          case
                          when p.estado = 'cancelada' and p.profissional_id is not null then
                            (select jsonb_build_object(
                               'causa', case
                                 when o.motivo = 'reabertura_por_atraso' then 'reabertura_por_atraso'
                                 when o.motivo = 'no_show_sem_checkin' then 'no_show_sem_checkin'
                                 when o.motivo in ('exclusão de conta', 'suspensão de conta') then 'outro'
                                 when o.motivo = 'vaga_cancelada' then 'estabelecimento'
                                 when o.autor_id = privado.usuario_do_profissional(p.profissional_id) then 'profissional'
                                 else 'estabelecimento'
                               end,
                               'falta', p.falta,
                               'motivo', case
                                 when o.motivo in ('reabertura_por_atraso', 'no_show_sem_checkin', 'exclusão de conta', 'suspensão de conta', 'vaga_cancelada')
                                   then null
                                 else o.motivo
                               end,
                               'cancelada_em', o.criada_em)
                               from public.ocorrencia o
                              where o.posicao_id = p.id
                                and o.tipo = 'cancelamento'
                              order by o.criada_em desc
                              limit 1)
                          else null end)
                      order by p.id), '[]'::jsonb)
                 from public.posicao p
                 left join public.turno t on t.posicao_id = p.id
                where p.vaga_id = v.id))
         order by v.inicio_em, v.id), '[]'::jsonb)
    into v_vagas
    from public.vaga v
    join public.funcao f on f.id = v.funcao_id
   where v.estabelecimento_id = v_estab
     and v.inicio_em < v_ate
     and v.fim_em    > v_de;

  select coalesce(jsonb_agg(t.id order by t.checkin_em, t.id), '[]'::jsonb)
    into v_pendentes
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
    join public.vaga v    on v.id = p.vaga_id
   where v.estabelecimento_id = v_estab
     and v.inicio_em < v_ate
     and v.fim_em    > v_de
     and p.estado in ('confirmada', 'cumprida')
     and t.checkin_tipo = 'manual'
     and t.verificacao = 'pendente'
     and t.checkin_confirmado_em is null;

  return jsonb_build_object(
    'estabelecimento_id', v_estab,
    'vagas',              v_vagas,
    'checkins_pendentes', v_pendentes);
end $$;

comment on function public.painel_estabelecimento(uuid, timestamptz, timestamptz) is
  'Vagas, candidatos, contratados, check-ins, cancelamentos e republicável em urgência do estabelecimento (RF20, RF13, RF14, RN12, UC07, D1-C). Contrato 0.2.41. checkins_pendentes lista apenas turnos com verificacao = pendente. Desde 0.2.55 vaga.origem (publicacao ou chamada_direta). em_atraso conta 15 minutos de greatest(inicio_em, confirmado_em), como reabrir_por_atraso.';

revoke execute on function public.painel_estabelecimento(uuid, timestamptz, timestamptz) from public, anon;
grant  execute on function public.painel_estabelecimento(uuid, timestamptz, timestamptz) to authenticated;

-- ═══ supabase/migrations/20261216120000_cnpj_alfanumerico.sql (byte a byte) ═══
-- Aguarda locks por no máximo 2s; falha sem aplicar parcialmente.
select set_config('lock_timeout', '2s', true);

-- BE-1: CNPJ alfanumérico, preservando CPF e CNPJ numéricos.
-- Fonte oficial (exemplo 12.ABC.345/01DE-35 e valores ASCII - 48):
-- https://www.gov.br/receitafederal/pt-br/centrais-de-conteudo/publicacoes/documentos-tecnicos/cnpj/manual-dv-cnpj.pdf
-- Não consulta existência, titularidade ou situação cadastral na Receita.

-- Normalizar no limite de entrada; o validador continua exigindo forma canônica.
-- Remove somente a máscara e espaço ASCII; controles e outros caracteres continuam inválidos.
create or replace function privado.normalizar_documento(doc text)
returns text
language sql
immutable
strict
set search_path = ''
as $$
  select upper(translate(doc, '.-/ ', ''));
$$;

comment on function privado.normalizar_documento(text) is
  'Remove pontos, hífens, barras e espaço ASCII e converte para caixa alta; preserva controles para recusa. Não remove outros caracteres nem valida DV.';
revoke execute on function privado.normalizar_documento(text) from public, anon, authenticated;
grant execute on function privado.normalizar_documento(text) to service_role;

create or replace function privado.documento_valido(doc text)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  d      int[];
  n      int;
  soma   int;
  resto  int;
  dv1    int;
  dv2    int;
  pesos1 int[] := array[5,4,3,2,9,8,7,6,5,4,3,2];
  pesos2 int[] := array[6,5,4,3,2,9,8,7,6,5,4,3,2];
begin
  if doc is null or doc !~ '^([0-9]{11}|[0-9A-Z]{12}[0-9]{2})$' then
    return false;
  end if;
  -- Todos os dígitos iguais.
  if doc ~ '^(.)\1*$' then
    return false;
  end if;

  n := length(doc);
  d := array(select ascii(substr(doc, i, 1)) - 48 from generate_series(1, n) i);

  if n = 11 then
    soma := 0;
    for i in 1..9 loop soma := soma + d[i] * (11 - i); end loop;
    resto := soma % 11;
    dv1 := case when resto < 2 then 0 else 11 - resto end;
    soma := 0;
    for i in 1..10 loop soma := soma + d[i] * (12 - i); end loop;
    resto := soma % 11;
    dv2 := case when resto < 2 then 0 else 11 - resto end;
    return d[10] = dv1 and d[11] = dv2;
  end if;

  soma := 0;
  for i in 1..12 loop soma := soma + d[i] * pesos1[i]; end loop;
  resto := soma % 11;
  dv1 := case when resto < 2 then 0 else 11 - resto end;
  soma := 0;
  for i in 1..13 loop soma := soma + d[i] * pesos2[i]; end loop;
  resto := soma % 11;
  dv2 := case when resto < 2 then 0 else 11 - resto end;
  return d[13] = dv1 and d[14] = dv2;
end $$;

comment on function privado.documento_valido(text) is
  'CPF numérico ou CNPJ numérico/alfanumérico normalizado, com os dois dígitos verificadores certos e sem sequência repetida (RF02).';

-- Mantém a restrição de formato no armazenamento e o índice UNIQUE existente.
-- DV é validado pela RPC; não passamos a rejeitar fixtures históricas pelo CHECK.
alter table public.estabelecimento drop constraint estabelecimento_documento_check;
alter table public.estabelecimento add constraint estabelecimento_documento_check
  check (documento ~ '^([0-9]{11}|[0-9A-Z]{12}[0-9]{2})$') not valid;
alter table public.estabelecimento validate constraint estabelecimento_documento_check;

-- Normalização alinhada ao contrato de login por documento (PR separado no frila-docs).
-- contrato: corpo-sem-mudanca-de-superficie public.cadastrar_estabelecimento 0.2.123
create or replace function public.cadastrar_estabelecimento(
  nome                  text,
  documento             text,
  tipo                  public.tipo_estabelecimento,
  endereco              text,
  ponto                 jsonb,
  regiao_administrativa text default 'Plano Piloto'
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_uid    uuid := (select auth.uid());
  v_nome   text := btrim(cadastrar_estabelecimento.nome);
  v_doc    text := privado.normalizar_documento(cadastrar_estabelecimento.documento);
  v_end    text := btrim(cadastrar_estabelecimento.endereco);
  v_regiao text := btrim(coalesce(cadastrar_estabelecimento.regiao_administrativa, ''));
  v_ponto  jsonb := cadastrar_estabelecimento.ponto;
  v_lat    double precision;
  v_lon    double precision;
  v_linha  public.estabelecimento%rowtype;
  v_papel  public.papel_membro;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  perform privado.exigir_perfil('contratante');

  if v_nome is null or v_nome = '' then
    perform public.erro(422, 'campo_obrigatorio', 'nome');
  end if;

  if v_doc is null or v_doc = '' then
    perform public.erro(422, 'campo_obrigatorio', 'documento');
  end if;

  if cadastrar_estabelecimento.tipo is null then
    perform public.erro(422, 'campo_obrigatorio', 'tipo');
  end if;

  if v_end is null or v_end = '' then
    perform public.erro(422, 'campo_obrigatorio', 'endereco');
  end if;

  if v_regiao = '' then
    perform public.erro(422, 'campo_obrigatorio', 'regiao_administrativa');
  end if;

  -- Diretriz 1.2 da App Store nos textos livres
  perform privado.exigir_texto_aceitavel(jsonb_build_object(
    'nome',                  v_nome,
    'endereco',              v_end,
    'regiao_administrativa', v_regiao));

  -- Resolve variações e apelidos do catálogo aceitos pelo app legado (ex: 'SCIA / Estrutural' -> 'SCIA')
  v_regiao := coalesce(privado.resolver_regiao_administrativa(v_regiao), v_regiao);

  -- RN44: a região é uma das do catálogo oficial e está ativa. Texto livre não entra mais.
  if not exists (select 1 from public.regiao_administrativa r
                  where r.nome = v_regiao and r.ativo) then
    perform public.erro(422, 'campo_invalido', 'regiao_administrativa');
  end if;

  if v_ponto is null
     or jsonb_typeof(v_ponto -> 'latitude')  is distinct from 'number'
     or jsonb_typeof(v_ponto -> 'longitude') is distinct from 'number' then
    perform public.erro(422, 'campo_obrigatorio', 'ponto');
  end if;
  v_lat := (v_ponto ->> 'latitude')::double precision;
  v_lon := (v_ponto ->> 'longitude')::double precision;
  if v_lat not between -90 and 90 or v_lon not between -180 and 180 then
    perform public.erro(422, 'campo_obrigatorio', 'ponto');
  end if;

  if not privado.documento_valido(v_doc) then
    perform public.erro(422, 'campo_obrigatorio', 'documento');
  end if;

  select * into v_linha from public.estabelecimento e where e.documento = v_doc;
  if found then
    select m.papel into v_papel
      from public.membro_estabelecimento m
     where m.estabelecimento_id = v_linha.id and m.usuario_id = v_uid;
    if found then
      return privado.estabelecimento_em_json(v_linha, v_papel);
    end if;
    perform public.erro(409, 'documento_ja_cadastrado');
  end if;

  begin
    insert into public.estabelecimento (nome, documento, tipo, endereco, regiao_administrativa, ponto)
    values (v_nome, v_doc, cadastrar_estabelecimento.tipo, v_end, v_regiao,
            extensions.st_setsrid(extensions.st_makepoint(v_lon, v_lat), 4326)::extensions.geography)
    returning * into v_linha;
  exception
    when unique_violation then
      select e.* into v_linha from public.estabelecimento e where e.documento = v_doc;
      if found then
        select m.papel into v_papel
          from public.membro_estabelecimento m
         where m.estabelecimento_id = v_linha.id and m.usuario_id = v_uid;
        if found then
          return privado.estabelecimento_em_json(v_linha, v_papel);
        end if;
      end if;
      perform public.erro(409, 'documento_ja_cadastrado');
  end;

  insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
  values (v_uid, v_linha.id, 'administrador');

  return privado.estabelecimento_em_json(v_linha, 'administrador');
end $$;

comment on function public.cadastrar_estabelecimento(text, text, public.tipo_estabelecimento, text, jsonb, text) is
  'Cria o estabelecimento com quem chama como administrador (RF02, RF21). Só conta de contratante (RN25). CPF ou CNPJ conferido pelo dígito verificador; regiao_administrativa obrigatória (0.2.20) e conferida contra o catálogo ativo (RN44).';

revoke execute on function public.cadastrar_estabelecimento(text, text, public.tipo_estabelecimento, text, jsonb, text)
  from public, anon;
grant  execute on function public.cadastrar_estabelecimento(text, text, public.tipo_estabelecimento, text, jsonb, text)
  to authenticated;

-- Preserva a exibição pública de casas com CNPJ alfanumérico. CPF e vagas
-- fora das condições de exibição continuam respondendo nome null.
-- contrato: corpo-sem-mudanca-de-superficie public.vaga_publica 0.2.123
create or replace function public.vaga_publica(vaga_id text)
returns jsonb
language plpgsql
volatile
security definer set search_path = ''
as $$
declare
  v_id uuid;
  v    public.vaga%rowtype;
  v_f  public.funcao%rowtype;
  v_e  public.estabelecimento%rowtype;
begin
  -- Qualquer forma que o Postgres aceita como uuid vale; o resto é o 404 de vaga inexistente.
  begin
    v_id := vaga_publica.vaga_id::uuid;
  exception when invalid_text_representation then
    v_id := null;
  end;
  if v_id is null then
    perform public.erro(404, 'nao_encontrado');
  end if;

  select * into v from public.vaga g where g.id = v_id;

  -- Lista de permissão, e não de proibição: uma origem nova nasce fora da página pública. A conta
  -- que publicou tem de existir e ser real (a vaga herda a marca de demonstração dela).
  if not found
     or v.origem <> 'publicacao'
     or privado.vaga_oculta(v.id)
     or not exists (select 1 from public.usuario u
                     where u.id = v.publicado_por and not u.demonstracao) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  select * into v_f from public.funcao f where f.id = v.funcao_id;
  select * into v_e from public.estabelecimento e where e.id = v.estabelecimento_id;

  return jsonb_build_object(
    'id',                    v.id,
    'funcao',                privado.funcao_em_json(v_f.*),
    -- 0.2.101: o nome só de casa com CNPJ numérico ou alfanumérico (14 caracteres) e só com a vaga aberta e ainda não começada.
    -- Falha fechada: documento em qualquer outro formato, CPF, ou vaga fora de 'publicada' → null.
    'estabelecimento_nome',  case when v_e.documento ~ '^[0-9A-Z]{12}[0-9]{2}$'
                                   and v.estado = 'publicada'
                                   and v.inicio_em > privado.agora()
                                  then v_e.nome end,
    'regiao_administrativa', (select r.nome from public.regiao_administrativa r
                               where r.nome = v.regiao_administrativa and r.ativo),
    'inicio_em',             v.inicio_em,
    'fim_em',                v.fim_em,
    'valor_centavos',        v.valor_centavos,
    'publicado_em',          v.publicado_em,
    'inclusos',              privado.inclusos_em_json(v.*),
    'modo',                  v.modo,
    'posicoes_abertas',      privado.posicoes_candidataveis(v.id, privado.agora()),
    'estado',                v.estado);
end $$;

comment on function public.vaga_publica(text) is
  'Vaga pelo link, sem login (contrato 0.2.101). Só os campos de VagaPublica: o nome do estabelecimento só de casa com CNPJ e só com a vaga aberta (senão null); sem endereço, ponto, texto livre nem dado de pessoa. Vaga direta, oculta, de conta de demonstração, id que não é uuid e vaga inexistente: o mesmo 404 nao_encontrado. Fora disso, 200 com o estado real.';

-- ═══ supabase/migrations/20261216153000_documento_da_conta.sql (byte a byte) ═══
-- BE-2: documento pessoal e identificadores de casa para o login por documento.
-- O valor completo nunca é persistido na conta: só HMAC e máscara sem dígitos originais.
-- Identificadores de casa são um por membro ativo e podem compartilhar o mesmo HMAC.

select set_config('lock_timeout', '2s', true);

-- ── Índice privado por origem ────────────────────────────────────────────────

create table privado.identificador_documento (
  usuario_id         uuid not null references public.usuario(id) on delete cascade,
  origem             text not null, -- valores restritos por identificador_documento_origem_coerente
  perfil             public.perfil_conta not null,
  estabelecimento_id uuid references public.estabelecimento(id) on delete cascade,
  documento_hmac     bytea not null,
  documento_mascarado text,
  criado_em          timestamptz not null default privado.agora(),
  constraint identificador_documento_origem_coerente check (
    (origem = 'conta' and estabelecimento_id is null and documento_mascarado is not null)
    or
    (origem = 'estabelecimento' and estabelecimento_id is not null and documento_mascarado is null)
  )
);
comment on table privado.identificador_documento is
  'Índice privado para login por documento. Guarda HMAC com pepper do Vault; documento_mascarado é constante sem dígitos originais. Origem conta é única por perfil; origem estabelecimento é uma linha por membro ativo e não é única por HMAC.';
alter table privado.identificador_documento enable row level security;
revoke all on table privado.identificador_documento from public, anon, authenticated;
create unique index identificador_documento_conta_por_perfil
  on privado.identificador_documento(documento_hmac, perfil) where origem = 'conta';
create unique index identificador_documento_conta_por_usuario
  on privado.identificador_documento(usuario_id) where origem = 'conta';
create unique index identificador_documento_casa_por_membro
  on privado.identificador_documento(estabelecimento_id, usuario_id) where origem = 'estabelecimento';
create index identificador_documento_lookup
  on privado.identificador_documento(documento_hmac, perfil, usuario_id);

create table privado.documento_reindexamento (
  singleton boolean primary key default true check (singleton),
  pendente  boolean not null default false,
  atualizado_em timestamptz not null default privado.agora()
);
alter table privado.documento_reindexamento enable row level security;
revoke all on table privado.documento_reindexamento from public, anon, authenticated;
insert into privado.documento_reindexamento(singleton, pendente) values (true, false);

-- Máscara propositalmente constante: nenhuma parte do documento original é exposta.
create function privado.documento_em_mascara(p_documento text)
returns text language sql immutable strict set search_path = '' as $$
  select case length(p_documento)
    when 11 then '***.***.***-**'
    when 14 then '**.***.***/****-**'
    else null
  end
$$;
revoke all on function privado.documento_em_mascara(text) from public, anon, authenticated;
grant execute on function privado.documento_em_mascara(text) to service_role;

-- Sincronização que não bloqueia cadastro/alteração da casa quando o pepper ainda não
-- foi provisionado. Nesse caso a casa fica marcada para reindexação operacional.
create function privado.sincronizar_documentos_da_casa(p_estabelecimento_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_membro record;
  v_documento text;
  v_estado text;
begin
  delete from privado.identificador_documento
   where origem = 'estabelecimento' and estabelecimento_id = p_estabelecimento_id;

  select e.documento into v_documento
    from public.estabelecimento e where e.id = p_estabelecimento_id;
  if not found then
    return true;
  end if;

  for v_membro in
    select m.usuario_id, u.perfil
      from public.membro_estabelecimento m
      join public.usuario u on u.id = m.usuario_id
     where m.estabelecimento_id = p_estabelecimento_id
       and u.estado <> 'anonimizada'
  loop
    insert into privado.identificador_documento
      (usuario_id, origem, perfil, estabelecimento_id, documento_hmac)
    values
      (v_membro.usuario_id, 'estabelecimento', v_membro.perfil,
       p_estabelecimento_id, privado.documento_hmac(v_documento));
  end loop;

  update privado.documento_reindexamento
     set atualizado_em = privado.agora()
   where singleton and not pendente;
  return true;
exception when others then
  get stacked diagnostics v_estado = returned_sqlstate;
  if v_estado = 'P0002' then
    update privado.documento_reindexamento
       set pendente = true, atualizado_em = privado.agora()
     where singleton;
    return false;
  end if;
  raise;
end $$;
revoke all on function privado.sincronizar_documentos_da_casa(uuid) from public, anon, authenticated;
grant execute on function privado.sincronizar_documentos_da_casa(uuid) to service_role;

create function privado.acionar_sincronizacao_documento_casa()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'membro_estabelecimento' then
    if tg_op <> 'INSERT' then
      perform privado.sincronizar_documentos_da_casa(old.estabelecimento_id);
    end if;
    if tg_op <> 'DELETE' and (tg_op = 'INSERT' or new.estabelecimento_id is distinct from old.estabelecimento_id) then
      perform privado.sincronizar_documentos_da_casa(new.estabelecimento_id);
    elsif tg_op = 'UPDATE' and new.estabelecimento_id = old.estabelecimento_id then
      perform privado.sincronizar_documentos_da_casa(new.estabelecimento_id);
    end if;
  else
    perform privado.sincronizar_documentos_da_casa(new.id);
  end if;
  return null;
end $$;
revoke all on function privado.acionar_sincronizacao_documento_casa() from public, anon, authenticated;

create trigger documento_conta_sync_membro
after insert or update of usuario_id, estabelecimento_id, papel or delete
on public.membro_estabelecimento
for each row execute function privado.acionar_sincronizacao_documento_casa();
create trigger documento_conta_sync_estabelecimento
after update of documento on public.estabelecimento
for each row execute function privado.acionar_sincronizacao_documento_casa();

create function privado.limpar_documentos_conta_anonimizada()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.estado = 'anonimizada' and old.estado is distinct from new.estado then
    delete from privado.identificador_documento where usuario_id = new.id;
  end if;
  return new;
end $$;
revoke all on function privado.limpar_documentos_conta_anonimizada() from public, anon, authenticated;
create trigger documento_conta_limpa_anonimizada
after update of estado on public.usuario
for each row execute function privado.limpar_documentos_conta_anonimizada();

-- A função de reindexação é restrita a service_role para uso depois que o pepper estiver
-- provisionado. Ela também reconstrói todas as casas se uma sincronização falhou.
create function privado.reindexar_documentos_estabelecimento()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  update privado.documento_reindexamento
     set pendente = true, atualizado_em = privado.agora() where singleton;
  for v_id in select id from public.estabelecimento order by id loop
    if not privado.sincronizar_documentos_da_casa(v_id) then return false; end if;
  end loop;
  update privado.documento_reindexamento
     set pendente = false, atualizado_em = privado.agora() where singleton;
  return true;
end $$;
revoke all on function privado.reindexar_documentos_estabelecimento() from public, anon, authenticated;
grant execute on function privado.reindexar_documentos_estabelecimento() to service_role;

-- Backfill tolerante à ausência do pepper no reset local/CI. A função marca o índice
-- pendente; nenhum documento em claro é criado como alternativa.
select privado.reindexar_documentos_estabelecimento();

-- ── Recurso por versão, desligado por padrão ─────────────────────────────────

alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso
  check (recurso in ('foto_de_perfil', 'chamada_direta', 'perfil_rico', 'checkin_por_codigo', 'busca_profissionais', 'documento_profissional_obrigatorio'));
insert into privado.recurso(chave, ligado) values ('documento_profissional_obrigatorio', false)
on conflict (chave) do nothing;

create or replace function public.configuracao_do_app(plataforma text default null, versao_app text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_config privado.configuracao_app;
  v_versao text := case when versao_app ~ '^[0-9]{1,6}(\.[0-9]{1,6}){0,3}$' then versao_app end;
  v_cooldown integer := 60;
begin
  if plataforma is null or btrim(plataforma) = '' then perform public.erro(422,'campo_obrigatorio','plataforma'); end if;
  if not plataforma = any(enum_range(null::public.plataforma)::text[]) then
    perform public.erro(422,'campo_invalido','plataforma');
  end if;
  select c.* into v_config from privado.configuracao_app c where c.plataforma::text = configuracao_do_app.plataforma;
  if not found then perform public.erro(404,'nao_encontrado','plataforma'); end if;
  select coalesce(a.cooldown_reenvio_otp_segundos, 60) into v_cooldown
    from privado.config_auth a where a.unica = true;
  v_cooldown := case when v_cooldown in (30, 60) then v_cooldown else 60 end;
  return jsonb_build_object(
    'plataforma', v_config.plataforma, 'versao_minima', v_config.versao_minima,
    'versao_recomendada', v_config.versao_recomendada, 'url_da_loja', v_config.url_da_loja,
    'mensagem', v_config.mensagem, 'reenviar_otp_em_segundos', v_cooldown,
    'recursos', jsonb_build_object(
      'foto_de_perfil', privado.recurso_na_versao('foto_de_perfil', configuracao_do_app.plataforma, v_versao),
      'chamada_direta', privado.recurso_na_versao('chamada_direta', configuracao_do_app.plataforma, v_versao),
      'perfil_rico', privado.recurso_na_versao('perfil_rico', configuracao_do_app.plataforma, v_versao),
      'checkin_por_codigo', privado.recurso_na_versao('checkin_por_codigo', configuracao_do_app.plataforma, v_versao),
      'busca_profissionais', privado.recurso_na_versao('busca_profissionais', configuracao_do_app.plataforma, v_versao)
        and privado.recurso_na_versao('chamada_direta', configuracao_do_app.plataforma, v_versao),
      'documento_profissional_obrigatorio', privado.recurso_na_versao('documento_profissional_obrigatorio', configuracao_do_app.plataforma, v_versao)));
end $$;

-- ── Conta: máscara e sinal de pendência ──────────────────────────────────────

create or replace function public.conta_em_json(u public.usuario)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_mascara text;
  v_tem_casa boolean;
begin
  select d.documento_mascarado into v_mascara
    from privado.identificador_documento d
   where d.usuario_id = u.id and d.origem = 'conta';
  select exists(select 1 from public.membro_estabelecimento m where m.usuario_id = u.id)
    into v_tem_casa;
  return jsonb_build_object(
    'id', u.id, 'perfil', u.perfil, 'nome', u.nome, 'telefone', '', 'email', u.email,
    'nascimento', u.nascimento, 'estado', u.estado, 'termos_versao', u.termos_versao,
    'falta_documento', (v_mascara is null and not (u.perfil = 'contratante' and v_tem_casa)))
    || case when v_mascara is null then '{}'::jsonb
            else jsonb_build_object('documento_mascarado', v_mascara) end;
end $$;
revoke execute on function public.conta_em_json(public.usuario) from public, anon, authenticated;

-- ── criar_conta: argumentos novos opcionais, compatíveis com clientes antigos ─

drop function public.criar_conta(public.perfil_conta, text, text, date, text, text);
create function public.criar_conta(
  perfil public.perfil_conta, nome text, telefone text default null,
  nascimento date default null, termos_versao text default null, sinal_idade text default null,
  documento text default null, plataforma text default null, versao_app text default null
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_email text;
  v_linha public.usuario%rowtype;
  v_hoje_sp date;
  v_aferida_por text;
  v_aferida_em timestamptz;
  v_documento text;
  v_hmac bytea;
  v_gate boolean := false;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  select * into v_linha from public.usuario u where u.id = v_uid;
  if found then
    if v_linha.perfil is distinct from criar_conta.perfil then
      perform public.erro(409, 'conta_existente', 'perfil_divergente');
    end if;
    return public.conta_em_json(v_linha);
  end if;
  if criar_conta.nome is null or length(btrim(criar_conta.nome)) < 2 then perform public.erro(422, 'campo_obrigatorio', 'nome'); end if;
  if not privado.texto_aceitavel(criar_conta.nome) then perform public.erro(422, 'campo_invalido', 'nome'); end if;
  perform criar_conta.telefone;
  if criar_conta.nascimento is null then perform public.erro(422, 'campo_obrigatorio', 'nascimento'); end if;
  if criar_conta.termos_versao is null or btrim(criar_conta.termos_versao) = '' then perform public.erro(422, 'campo_obrigatorio', 'termos_versao'); end if;
  if criar_conta.sinal_idade is not null then
    if criar_conta.sinal_idade not in ('dezoito_ou_mais', 'recusou', 'indisponivel') then perform public.erro(422, 'campo_invalido', 'sinal_idade'); end if;
    v_aferida_por := case when criar_conta.sinal_idade = 'dezoito_ou_mais' then 'aparelho' else 'declaracao' end;
    v_aferida_em := privado.agora();
  end if;
  v_hoje_sp := (privado.agora() at time zone 'America/Sao_Paulo')::date;
  if criar_conta.nascimento > (v_hoje_sp - interval '18 years') then perform public.erro(422, 'menor_de_idade'); end if;

  v_gate := criar_conta.perfil = 'profissional'
    and criar_conta.plataforma is not null and criar_conta.versao_app is not null
    and privado.recurso_na_versao('documento_profissional_obrigatorio', criar_conta.plataforma, criar_conta.versao_app);
  if criar_conta.documento is null and v_gate then perform public.erro(422, 'campo_obrigatorio', 'documento'); end if;
  if criar_conta.documento is not null then
    v_documento := privado.normalizar_documento(criar_conta.documento);
    if not privado.documento_valido(v_documento)
       or (criar_conta.perfil = 'profissional' and length(v_documento) <> 11) then
      perform public.erro(422, 'documento_invalido', 'documento');
    end if;
    begin
      v_hmac := privado.documento_hmac(v_documento);
    exception when sqlstate 'P0002' then
      perform public.erro(503, 'indisponivel');
    end;
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;
  if v_email is null then perform public.erro(401, 'nao_autenticado', 'sem_email_confirmado'); end if;
  begin
    insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em,
                                sinal_idade, idade_aferida_por, idade_aferida_em)
    values (v_uid, criar_conta.perfil, btrim(criar_conta.nome), v_email, criar_conta.nascimento,
            btrim(criar_conta.termos_versao), privado.agora(), criar_conta.sinal_idade, v_aferida_por, v_aferida_em)
    returning * into v_linha;
  exception when unique_violation then
    perform public.erro(409, 'conta_existente', 'email_em_uso');
  end;
  if v_hmac is not null then
    begin
      insert into privado.identificador_documento(usuario_id, origem, perfil, documento_hmac, documento_mascarado)
      values (v_uid, 'conta', criar_conta.perfil, v_hmac, privado.documento_em_mascara(v_documento));
    exception when unique_violation then
      perform public.erro(409, 'documento_ja_em_uso');
    end;
  end if;
  return public.conta_em_json(v_linha);
end $$;
comment on function public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text) is
  'Cria a conta do produto. Os argumentos documento, plataforma e versao_app são opcionais para compatibilidade; versão declarada pelo cliente aciona o recurso por versão, mas não é controle de segurança. Documento pessoal é validado e indexado somente por HMAC; a resposta contém só máscara.';
revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text) from public, anon;
grant execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text) to authenticated;

-- ── Informar documento em conta existente ────────────────────────────────────

create function public.informar_documento(documento text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_linha public.usuario%rowtype;
  v_documento text;
  v_hmac bytea;
  v_atual bytea;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  select * into v_linha from public.usuario u where u.id = v_uid;
  if not found then perform public.erro(404, 'nao_encontrado'); end if;
  if v_linha.estado = 'anonimizada' then perform public.erro(401, 'nao_autenticado'); end if;
  if v_linha.estado = 'suspensa' then perform public.erro(403, 'sem_permissao', 'conta_suspensa'); end if;
  if exists(select 1 from public.membro_estabelecimento m where m.usuario_id = v_uid and m.papel = 'operador') then
    perform public.erro(422, 'perfil_incompativel');
  end if;
  if documento is null or btrim(documento) = '' then perform public.erro(422, 'campo_obrigatorio', 'documento'); end if;
  v_documento := privado.normalizar_documento(informar_documento.documento);
  if not privado.documento_valido(v_documento)
     or (v_linha.perfil = 'profissional' and length(v_documento) <> 11) then
    perform public.erro(422, 'documento_invalido', 'documento');
  end if;
  begin
    v_hmac := privado.documento_hmac(v_documento);
  exception when sqlstate 'P0002' then
    perform public.erro(503, 'indisponivel');
  end;
  select d.documento_hmac into v_atual from privado.identificador_documento d
   where d.usuario_id = v_uid and d.origem = 'conta';
  if found then
    if v_atual = v_hmac then return public.conta_em_json(v_linha); end if;
    perform public.erro(409, 'documento_ja_informado');
  end if;
  begin
    insert into privado.identificador_documento(usuario_id, origem, perfil, documento_hmac, documento_mascarado)
    values (v_uid, 'conta', v_linha.perfil, v_hmac, privado.documento_em_mascara(v_documento));
  exception when unique_violation then
    perform public.erro(409, 'documento_ja_em_uso');
  end;
  return public.conta_em_json(v_linha);
end $$;
revoke execute on function public.informar_documento(text) from public, anon;
grant execute on function public.informar_documento(text) to authenticated;
comment on function public.informar_documento(text) is
  'Grava o documento da própria conta como HMAC com pepper do Vault e devolve somente máscara. Documento completo não é persistido nem devolvido.';

-- A exportação do titular inclui a máscara sem copiar ou expor o documento completo.
alter function privado.meus_dados(uuid) rename to meus_dados_sem_documento;
create function privado.meus_dados(p_usuario uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_dados jsonb := privado.meus_dados_sem_documento(p_usuario);
  v_mascara text;
begin
  select documento_mascarado into v_mascara from privado.identificador_documento
   where usuario_id = p_usuario and origem = 'conta';
  if v_mascara is not null then
    v_dados := jsonb_set(v_dados, '{conta,documento_mascarado}', to_jsonb(v_mascara), true);
  end if;
  v_dados := jsonb_set(v_dados, '{conta,falta_documento}', to_jsonb(
    v_mascara is null and not exists(select 1 from public.membro_estabelecimento where usuario_id = p_usuario)), true);
  return v_dados;
end $$;
comment on function privado.meus_dados(uuid) is
  'Exportação dos dados do titular; inclui documento pessoal exclusivamente como máscara sem dígitos originais.';
revoke execute on function privado.meus_dados(uuid) from public, anon, authenticated;
grant execute on function privado.meus_dados(uuid) to service_role;

-- ═══ supabase/migrations/20261216170000_resolver_login_documento.sql (byte a byte) ═══
-- BE-3: resolução de candidatas de login por documento e limites de tentativa.
-- Entrada crua é estritamente normalizada e validada antes do HMAC; o documento
-- nunca é persistido nem devolvido pela função.

select set_config('lock_timeout', '2s', true);

-- R2 do Prumo: serializa coletas da mesma conta na linha do usuário, para que um
-- reenvio simultâneo do mesmo documento observe o HMAC já gravado e responda 200.
-- contrato: corpo-sem-mudanca-de-superficie public.informar_documento 0.2.124
create or replace function public.informar_documento(documento text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_linha public.usuario%rowtype;
  v_documento text;
  v_hmac bytea;
  v_atual bytea;
  v_inserida integer;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  select * into v_linha from public.usuario u where u.id = v_uid for update;
  if not found then perform public.erro(404, 'nao_encontrado'); end if;
  if v_linha.estado = 'anonimizada' then perform public.erro(401, 'nao_autenticado'); end if;
  if v_linha.estado = 'suspensa' then perform public.erro(403, 'sem_permissao', 'conta_suspensa'); end if;
  if exists(select 1 from public.membro_estabelecimento m where m.usuario_id = v_uid and m.papel = 'operador') then
    perform public.erro(422, 'perfil_incompativel');
  end if;
  if documento is null or btrim(documento) = '' then perform public.erro(422, 'campo_obrigatorio', 'documento'); end if;
  v_documento := privado.normalizar_documento(informar_documento.documento);
  if not privado.documento_valido(v_documento)
     or (v_linha.perfil = 'profissional' and length(v_documento) <> 11) then
    perform public.erro(422, 'documento_invalido', 'documento');
  end if;
  begin
    v_hmac := privado.documento_hmac(v_documento);
  exception when sqlstate 'P0002' then
    perform public.erro(503, 'indisponivel');
  end;

  select d.documento_hmac into v_atual from privado.identificador_documento d
   where d.usuario_id = v_uid and d.origem = 'conta' for update;
  if found then
    if v_atual = v_hmac then return public.conta_em_json(v_linha); end if;
    perform public.erro(409, 'documento_ja_informado');
  end if;

  begin
    insert into privado.identificador_documento(usuario_id, origem, perfil, documento_hmac, documento_mascarado)
    values (v_uid, 'conta', v_linha.perfil, v_hmac, privado.documento_em_mascara(v_documento))
    on conflict (usuario_id) where origem = 'conta' do nothing;
    get diagnostics v_inserida = row_count;
  exception when unique_violation then
    perform public.erro(409, 'documento_ja_em_uso');
  end;

  if v_inserida = 0 then
    select d.documento_hmac into v_atual from privado.identificador_documento d
     where d.usuario_id = v_uid and d.origem = 'conta' for update;
    if found and v_atual = v_hmac then return public.conta_em_json(v_linha); end if;
    if found then perform public.erro(409, 'documento_ja_informado'); end if;
    perform public.erro(401, 'nao_autenticado');
  end if;

  return public.conta_em_json(v_linha);
end
$$;

revoke execute on function public.informar_documento(text) from public, anon;
grant execute on function public.informar_documento(text) to authenticated;

create function privado.resolver_login_por_documento(
  p_documento text,
  p_ip_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_documento text;
  v_hmac bytea;
  v_hmac_hex text;
  v_documento_ip_ok boolean;
  v_candidatas jsonb;
begin
  if p_documento is null then
    return jsonb_build_object('status', 422, 'code', 'documento_invalido', 'details', 'identificador');
  end if;
  if p_ip_hash is null or p_ip_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('status', 503, 'code', 'indisponivel');
  end if;

  v_documento := privado.normalizar_documento(p_documento);
  if not privado.documento_valido(v_documento) then
    return jsonb_build_object('status', 422, 'code', 'documento_invalido', 'details', 'identificador');
  end if;

  begin
    v_hmac := privado.documento_hmac(v_documento);
  exception
    when sqlstate 'P0002' then
      return jsonb_build_object('status', 503, 'code', 'indisponivel');
    when sqlstate '22023' then
      return jsonb_build_object('status', 422, 'code', 'documento_invalido', 'details', 'identificador');
  end;
  v_hmac_hex := encode(v_hmac, 'hex');

  -- O bucket de documento/IP vem antes do global. Se já excedeu, não debita o
  -- global. As chaves guardam somente HMAC/hash, nunca o documento em claro.
  v_documento_ip_ok := privado.consumir_rate_limit_auth(
    'auth:senha:documento-ip:' || v_hmac_hex || ':' || p_ip_hash, 10, 600);
  if not v_documento_ip_ok then
    return jsonb_build_object('status', 429, 'code', 'limite_excedido');
  end if;

  if not privado.consumir_rate_limit_auth(
    'auth:senha:documento-global:' || v_hmac_hex, 100, 3600) then
    return jsonb_build_object('status', 429, 'code', 'limite_excedido');
  end if;

  -- Uma única consulta de resolução para documento existente, inexistente e rate limit.
  -- A união das origens deduplica a pessoa que tem documento pessoal e também o da casa.
  with usuarios_candidatos as (
    select distinct d.usuario_id
      from privado.identificador_documento d
      join public.usuario u on u.id = d.usuario_id
     where d.documento_hmac = v_hmac
       and u.estado <> 'anonimizada'
       and (
         d.origem = 'conta'
         or (
           d.origem = 'estabelecimento'
           and exists (
             select 1 from public.membro_estabelecimento m
              where m.usuario_id = d.usuario_id
                and m.estabelecimento_id = d.estabelecimento_id
           )
         )
       )
  ), ordenadas as (
    select u.id as usuario_id, u.criado_em, au.email::text as email
      from usuarios_candidatos c
      join public.usuario u on u.id = c.usuario_id
      join auth.users au on au.id = u.id
     where u.estado <> 'anonimizada' and au.email is not null
     order by u.criado_em asc, u.id asc
     limit 5
  )
  select coalesce(
    jsonb_agg(jsonb_build_object('usuario_id', usuario_id, 'email', email)
              order by criado_em asc, usuario_id asc),
    '[]'::jsonb
  )
    into v_candidatas
    from ordenadas;

  return jsonb_build_object('status', 200, 'candidatas', v_candidatas);
end
$$;

comment on function privado.resolver_login_por_documento(text, text) is
  'Resolve até cinco contas por CPF/CNPJ validado e HMAC, deduplicadas por usuário e ordenadas por criação/id. Depois do bucket IP compartilhado (20/600s, consumido pela Edge Function), consome limite por documento/IP (10/600s) e só então o global (100/3600s); limite anterior bloqueado não consome o global. O limite próprio por conta (10/600s) é consumido pela Edge Function após resolução. Retorna e-mails somente ao service_role; nunca persiste nem ecoa o documento.';
revoke all on function privado.resolver_login_por_documento(text, text) from public, anon, authenticated;
grant execute on function privado.resolver_login_por_documento(text, text) to service_role;

-- ═══ supabase/migrations/20261219230000_turno_sem_contato_reafirmado.sql (byte a byte) ═══
-- Reafirma `privado.turno_em_json` sem contato entre as partes (contrato 0.2.122), para a publicação no real.
--
-- O real recebeu 20261204210000 antes de 20261126120000 e 20261127072000, que têm nome anterior. Aplicadas
-- depois dela, as duas reescrevem a função a partir de um corpo antigo e voltam a devolver
-- `contato_visivel_ate` = fim + 7 dias. O `db reset` aplica pela ordem do nome e não mostra isso.
--
-- O corpo abaixo é o de 20261204210000, sem mudança: ele já parte de 20261127072000, então já traz o que as
-- duas acrescentam, o nome inteiro da contraparte para o leitor `autor` (#519) e `vaga.origem`. No real, a
-- função termina como está hoje mais nada; no banco montado do zero, nada muda além do comentário.
--
-- `scripts/ensaio-ordem-do-real.sh` compara as duas ordens.

create or replace function privado.turno_em_json(turno uuid, autor uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id',         t.id,
    'posicao_id', t.posicao_id,
    'confirmado_em', p.confirmado_em,
    'vaga', jsonb_build_object(
      'id',                    v.id,
      'origem',                v.origem,
      'funcao',                f.nome,
      'local',                 v.local,
      'regiao_administrativa', v.regiao_administrativa,
      'ponto',                 case
                                 -- 1. Membro do estabelecimento da vaga: lê coordenadas da própria casa
                                 when exists (
                                   select 1 from public.membro_estabelecimento m
                                    where m.estabelecimento_id = v.estabelecimento_id
                                      and m.usuario_id = autor
                                 )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 2. Profissional alocado no turno:
                                 --    - Visível enquanto confirmado (futuro / em andamento, LGPD art. 7º, V)
                                 --    - Visível se cumprido e presença verificada (LGPD art. 7º, VI)
                                 when privado.usuario_do_profissional(p.profissional_id) = autor
                                   and (
                                     p.estado = 'confirmada'
                                     or (p.estado = 'cumprida' and t.verificacao = 'verificado')
                                   )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 3. Nos demais casos (cancelado, não verificado, ou terceiros): nulo (LGPD art. 6º, III)
                                 else null
                               end,
      'inicio_em',             v.inicio_em,
      'fim_em',                v.fim_em,
      'valor_centavos',        v.valor_centavos),
    'contraparte', case
      when privado.usuario_do_profissional(p.profissional_id) = autor
        then privado.estabelecimento_publico(v.estabelecimento_id)
        -- 0.2.89: o nome segue o leitor (`autor`), não `auth.uid()`. A exportação (`privado.meus_dados`) roda pelo
        -- service_role, sem JWT; sem isto o nome saía curto ("Maria L.") para o contratante com turno (#519).
        else privado.perfil_publico_profissional(p.profissional_id)
             || jsonb_build_object('nome', privado.nome_do_profissional_para(p.profissional_id, autor)) end,
    'contato_visivel_ate',     null,
    'a_caminho_em',            t.a_caminho_em,
    'checkin_em',              t.checkin_em,
    'checkin_tipo',            t.checkin_tipo,
    'checkin_distancia_m',     t.checkin_distancia_m,
    'checkin_confirmado_em',   t.checkin_confirmado_em,
    'checkout_em',             t.checkout_em,
    'checkout_distancia_m',    t.checkout_distancia_m,
    'verificacao',             t.verificacao,
    'valor_acordado_centavos', t.valor_acordado_centavos,
    'pode_avaliar',            privado.pode_avaliar(t.id, autor),
    'estado',                  p.estado,
    'avaliacao',               (
      select jsonb_build_object(
        'turno_id',  a.turno_id,
        'resposta',  a.resposta,
        'criada_em', a.criada_em
      )
      from public.avaliacao a
      where a.turno_id = t.id
        and a.alvo_tipo = case
          when privado.usuario_do_profissional(p.profissional_id) = autor then 'estabelecimento'
          else 'profissional'
        end
    ),
    'cancelamento',            case
                                 when p.estado = 'cancelada'
                                   then privado.cancelamento_do_turno(p.id)
                                 else null
                               end)
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
    join public.vaga v    on v.id = p.vaga_id
    join public.funcao f  on f.id = v.funcao_id
   where t.id = turno
$$;

revoke execute on function privado.turno_em_json(uuid, uuid) from public, anon, authenticated;
grant execute on function privado.turno_em_json(uuid, uuid) to service_role;

comment on function privado.turno_em_json(uuid, uuid) is
  'Turno com confirmado_em para janela simétrica do aviso a caminho (0.2.106); mantém coordenadas, cancelamento e avaliação. O nome da contraparte profissional segue o leitor `autor` (0.2.89, #519), não o JWT. A vaga leva `origem` (VagaResumo.origem, 0.2.55): sem a chave o app lê a vaga direta como publicação. Sem contato entre as partes: contato_visivel_ate vem sempre null (0.2.122).';

-- ═══ supabase/migrations/20261220180000_pedido_de_exclusao_conta_sem_cadastro.sql (byte a byte) ═══
-- O pedido de exclusão de uma conta sem nada a anonimizar não fica "pendente" para sempre (RF25, LGPD).
--
-- Medido no frila-dev em 20/12/2026: 5 pedidos pendentes, todos de conta criada pela Apple ou pelo Google e
-- excluída antes de preencher o cadastro. O login foi apagado, e nenhuma dessas contas tinha linha em
-- public.usuario. No real, 14 concluídos e nenhum pendente: lá ainda não há login social.
--
-- A causa: `privado.excluir_conta` tem dois retornos antecipados, "a conta nem chegou a public.usuario" e "a
-- conta já está anonimizada", e nenhum fecha o pedido. A conclusão do pedido mora num gatilho
-- (pedido_de_exclusao_concluido, de 20260930090000) que dispara quando `usuario.estado` vira 'anonimizada'. Sem
-- linha em `usuario` esse update nunca acontece; e a conta que já estava anonimizada não faz a transição de novo.
-- A migração de 30/09 já dizia que o primeiro caminho existia e que o pedido dessa conta "tem de ficar
-- registrado igual", mas o fechamento dele ficou de fora.
--
-- O que muda: os dois retornos antecipados chamam `privado.concluir_pedido_de_exclusao(v_uid, v_agora)` antes de
-- devolver. É o mesmo ponto onde o gatilho fecha o pedido da conta com cadastro: na transação da exclusão, depois
-- da validação e antes de o login ser apagado pela Edge Function. A função é idempotente (só fecha pedido
-- 'pendente'), então repetir a chamada não sobrescreve a data. Nenhuma assinatura e nenhum retorno mudam.
--
-- Fora do escopo, de propósito: os 5 pedidos que já estão pendentes no frila-dev. Uma migração não corrige dado
-- de teste de um ambiente só; eles são listados no PR.
--
-- Corpo copiado da versão vigente (20261117010000), com só as duas chamadas acrescentadas acima.

select set_config('lock_timeout', '2s', true);

create or replace function privado.excluir_conta(p_usuario_id uuid default null::uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid        uuid := coalesce(p_usuario_id, (select auth.uid()));
  v_agora      timestamptz := privado.agora();
  v_usuario    public.usuario%rowtype;
  v_pos        public.posicao%rowtype;
  v_cand       record;
  v_estab      uuid;
  v_cancelados integer := 0;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  -- ── Ordem de aquisição: vaga -> chamada -> usuario, a do aceite (#522) ────────
  --
  -- Antes do usuario, cada uma por id: as vagas e depois as chamadas abertas que o gatilho
  -- trg_usuario_anonimizacao_chamada vai cancelar (o predicado dele, copiado: a conta é quem
  -- chamou ou a profissional chamada). As vagas da casa de membro único entram no mesmo
  -- comando, para a ordem por id valer sobre todas elas (CPD2c74A: a vaga antes do usuario).
  --
  -- A trava da vaga é o que serializa com o aceite, que começa por ela. As posições
  -- confirmadas só são lidas depois daqui: o aceite que terminou antes tem o turno reaberto
  -- logo abaixo, e o que chega depois espera e encontra a chamada cancelada.
  perform 1 from public.vaga g
   where (g.estado in ('publicada', 'preenchida')
          and g.estabelecimento_id in (
            select m.estabelecimento_id from public.membro_estabelecimento m
             where m.usuario_id = v_uid
               and not exists (
                 select 1 from public.membro_estabelecimento x
                  where x.estabelecimento_id = m.estabelecimento_id
                    and x.usuario_id <> v_uid)))
      or g.id in (
           select c.vaga_id from public.chamada c
            where (c.criada_por = v_uid
                   or c.profissional_id = (select p.id from public.profissional p where p.usuario_id = v_uid))
              and c.estado = 'aberta')
   order by g.id
     for update;

  perform 1 from public.chamada c
   where (c.criada_por = v_uid
          or c.profissional_id = (select p.id from public.profissional p where p.usuario_id = v_uid))
     and c.estado = 'aberta'
   order by c.id
     for update;

  select * into v_usuario from public.usuario u where u.id = v_uid for update;

  -- Idempotência: se a conta nem chegou a ser criada em public.usuario
  if not found then
    -- Não há o que anonimizar, e o pedido não pode ficar pendente para sempre: o gatilho que o fecha
    -- só dispara quando `usuario.estado` vira 'anonimizada', e esta conta nunca teve essa linha.
    perform privado.concluir_pedido_de_exclusao(v_uid, v_agora);
    return jsonb_build_object(
      'perfil_removido_em', v_agora,
      'dados_apagados_ate', (v_agora::date + 15),
      'turnos_cancelados', 0);
  end if;

  -- Idempotência: conta já anonimizada
  if v_usuario.estado = 'anonimizada' then
    -- Idem: o pedido registrado depois da anonimização não tem gatilho que o feche.
    perform privado.concluir_pedido_de_exclusao(v_uid, v_agora);
    return jsonb_build_object(
      'perfil_removido_em', coalesce(v_usuario.anonimizado_em, v_agora),
      'dados_apagados_ate', (coalesce(v_usuario.anonimizado_em, v_agora)::date + 15),
      'turnos_cancelados', 0);
  end if;

  -- Só há conflito quando a administração ficaria sem outro administrador (RF25).
  if exists (
    select 1
      from public.membro_estabelecimento m
     where m.usuario_id = v_uid
       and m.papel = 'administrador'
       and (select count(*) from public.membro_estabelecimento x
             where x.estabelecimento_id = m.estabelecimento_id) > 1
       and (select count(*) from public.membro_estabelecimento x
             where x.estabelecimento_id = m.estabelecimento_id
               and x.papel = 'administrador') = 1
  ) then
    perform public.erro(409, 'administrador_unico');
  end if;

  perform set_config('frila.exclusao_de_conta', 'on', true);
  perform set_config('frila.autor_da_exclusao', v_uid::text, true);

  -- 1. Se for profissional: reabre cada turno futuro através de privado.cancelar_uma_posicao
  if v_usuario.perfil = 'profissional' then
    for v_pos in
      select p.*
        from public.posicao p
       where p.estado = 'confirmada'
         and p.inicio_em > v_agora
         and p.profissional_id = (select x.id from public.profissional x where x.usuario_id = v_uid)
    loop
      perform privado.cancelar_uma_posicao(v_pos.id, v_uid, 'exclusão de conta', true);
      v_cancelados := v_cancelados + 1;
    end loop;
  end if;

  -- 2. Se for contratante: cancela turnos futuros confirmados de estabelecimentos onde for único membro
  if v_usuario.perfil = 'contratante' then
    for v_pos in
      select p.*
        from public.posicao p
        join public.vaga g on g.id = p.vaga_id
       where p.estado = 'confirmada'
         and p.inicio_em > v_agora
         and exists (
           select 1 from public.membro_estabelecimento m
            where m.estabelecimento_id = g.estabelecimento_id
              and m.usuario_id = v_uid
              and not exists (
                select 1 from public.membro_estabelecimento x
                 where x.estabelecimento_id = m.estabelecimento_id
                   and x.usuario_id <> v_uid))
    loop
      perform privado.cancelar_uma_posicao(v_pos.id, v_uid, 'exclusão de conta', false);
      v_cancelados := v_cancelados + 1;
    end loop;
  end if;

  -- Se for profissional: retirar candidaturas pendentes
  if v_usuario.perfil = 'profissional' then
    update public.candidatura
       set estado = 'retirada'
     where profissional_id = (select id from public.profissional where usuario_id = v_uid)
       and estado = 'pendente';
  end if;

  -- Se era o último membro, nenhuma vaga aberta pode continuar sem responsável.
  if v_usuario.perfil = 'contratante' then
    for v_estab in
      select m.estabelecimento_id
        from public.membro_estabelecimento m
       where m.usuario_id = v_uid
         and not exists (
           select 1 from public.membro_estabelecimento x
            where x.estabelecimento_id = m.estabelecimento_id
              and x.usuario_id <> v_uid)
    loop
      -- Retira candidaturas pendentes das vagas que serão canceladas e notifica os candidatos
      for v_cand in
        select c.id, c.profissional_id, p.vaga_id
          from public.candidatura c
          join public.posicao p on p.id = c.posicao_id
          join public.vaga g on g.id = p.vaga_id
         where g.estabelecimento_id = v_estab
           and c.estado = 'pendente'
      loop
        update public.candidatura set estado = 'retirada' where id = v_cand.id;
        perform privado.notificar(
          privado.usuario_do_profissional(v_cand.profissional_id),
          'cancelamento',
          v_cand.vaga_id,
          jsonb_build_object('vaga_id', v_cand.vaga_id, 'reaberta', false)
        );
      end loop;

      -- Ordem das travas (CPD2c74A): trava as vagas antes das posições.
      perform 1 from public.vaga g
       where g.estabelecimento_id = v_estab
         and g.estado in ('publicada', 'preenchida')
       order by g.id
         for update;

      update public.posicao p
         set estado = 'cancelada'
       where p.vaga_id in (
         select g.id from public.vaga g
          where g.estabelecimento_id = v_estab
            and g.estado in ('publicada', 'preenchida'))
         and p.estado = 'aberta';

      -- Cancela as vagas do estabelecimento solo e sanitiza o texto livre (K-001, K-001h).
      -- Se a vaga preenchida tiver turno em andamento (checkout_em is null e fim_em + 7 dias >= agora),
      -- a vaga vai para cancelada mas o texto livre é preservado até o término do turno
      -- para execução de contrato (LGPD art. 7º, V) e apoio ao profissional em serviço. Vagas sem turno em andamento
      -- têm o texto livre redigido/anulado imediatamente (LGPD art. 6º, III e art. 18, IV),
      -- preservando local apenas se o turno for verificado (LGPD art. 7º, VI).
      update public.vaga g
         set estado            = 'cancelada',
             responsavel_local = case
                                   when exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= v_agora
                                   ) then g.responsavel_local
                                   else '[removido por exclusão de conta]'
                                 end,
             traje             = case
                                   when exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= v_agora
                                   ) then g.traje
                                   else null
                                 end,
             observacoes       = case
                                   when exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= v_agora
                                   ) then g.observacoes
                                   else null
                                 end,
             local             = case
                                   when exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and (
                                          (tu.checkout_em is null and po.fim_em + interval '7 days' >= v_agora)
                                          or tu.verificacao = 'verificado'
                                        )
                                   ) then g.local
                                   else '[removido por exclusão de conta]'
                                 end
       where g.estabelecimento_id = v_estab
         and g.estado in ('publicada', 'preenchida');
    end loop;
    delete from public.membro_estabelecimento where usuario_id = v_uid;
  end if;

  perform set_config('frila.exclusao_de_conta', 'off', true);
  perform set_config('frila.autor_da_exclusao', '', true);

  -- Remove os aparelhos registrados
  delete from public.dispositivo where usuario_id = v_uid;

  -- Anonimiza usuario: nome 'Conta encerrada', telefone e e-mail nulos; nascimento e ponto base ficam para o job de retenção
  update public.usuario
     set nome = 'Conta encerrada',
         telefone = null,
         email = null,
         estado = 'anonimizada',
         anonimizado_em = v_agora
   where id = v_uid;

  return jsonb_build_object(
    'perfil_removido_em', v_agora,
    'dados_apagados_ate', (v_agora::date + 15),
    'turnos_cancelados', v_cancelados);
end $function$;

comment on function privado.excluir_conta(uuid) is
  'Exclui/anonimiza conta de usuário (RF25, direito de eliminação - LGPD art. 18, IV). Se contratante único membro, cancela turnos futuros, retira candidaturas pendentes, cancela vagas e sanitiza texto livre preservando turnos em andamento (LGPD art. 7º, V) e local de turnos verificados (LGPD art. 7º, VI). Conta sem nada a anonimizar (sem public.usuario, ou já anonimizada) também fecha o pedido de exclusão.';

revoke execute on function privado.excluir_conta(uuid) from public, anon, authenticated;
grant  execute on function privado.excluir_conta(uuid) to service_role;

-- ═══ supabase/migrations/20261223050000_exclusao_dados_casa_pf.sql (byte a byte) ═══
-- Exclusão de conta: anonimização dos dados identificadores da casa PF sem membros após 15 dias (LGPD, ADR-004).
--
-- Escopo conservador (apagar não tem volta):
-- 1. Só casas cujo documento é CPF (11 dígitos) e que ficaram sem nenhum membro por exclusão de conta
--    (`sem_membros_em` gravado por `privado.excluir_conta`). Casas com CNPJ ficam intocadas.
-- 2. Casas já órfãs anteriores a esta migração NÃO sofrem backfill automático.
-- 3. Na exclusão do último membro, `privado.excluir_conta` grava `sem_membros_em = v_agora` e expira
--    convites pendentes (`privado.convite_membro`); `public.aceitar_convite_membro` recusa aceite em
--    casa com `sem_membros_em is not null` (`422 convite_invalido`, sem mudança de contrato).
-- 4. Aos 15 dias, `privado.limpar_casas_pf_sem_membros(p_dias)` (invocada no fim de
--    `privado.limpar_contas_anonimizadas(p_dias)`) anonimiza:
--      - nome -> 'Conta encerrada'
--      - documento -> NULL (libera o CPF para novo cadastro sem colidir no UNIQUE)
--      - endereco -> '[removido por exclusão de conta]'
--      - ponto -> NULL
--      - anonimizado_em -> privado.agora()
--    Além disso, apaga convites restantes da casa PF e coloca a foto/logo da casa (`privado.midia`)
--    em 'removida' na fila `expurgo_midia` (original e miniatura no bucket `midia-perfil`).
-- 5. A linha, o id, vagas (`vaga.local`), turnos, avaliações e reputação permanecem intactos (Política 1.7.7 §6).

select set_config('lock_timeout', '2s', true);

-- ── 1. Colunas de ciclo de vida e nulabilidade pós-anonimização em public.estabelecimento ──

alter table public.estabelecimento
  alter column documento drop not null,
  alter column ponto drop not null,
  add column sem_membros_em timestamptz,
  add column anonimizado_em timestamptz;

alter table public.estabelecimento
  add constraint estabelecimento_anonimizacao_coerente check (
    (anonimizado_em is null and documento is not null and ponto is not null)
    or (anonimizado_em is not null and sem_membros_em is not null and documento is null and ponto is null)
  );

create index idx_estabelecimento_pf_sem_membros
  on public.estabelecimento (sem_membros_em)
  where sem_membros_em is not null and anonimizado_em is null;

comment on column public.estabelecimento.sem_membros_em is
  'Instante em que a casa ficou sem nenhum membro por exclusão de conta (privado.excluir_conta). Base do prazo de 15 dias para anonimização de casas PF.';

comment on column public.estabelecimento.anonimizado_em is
  'Instante em que os dados identificadores da casa PF sem membros foram anonimizados (documento e ponto nulos, nome Conta encerrada, endereço removido).';

-- ── 2. Guarda explícita em privado.sincronizar_documentos_da_casa quando documento é nulo ──

create or replace function privado.sincronizar_documentos_da_casa(p_estabelecimento_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_membro record;
  v_documento text;
  v_estado text;
begin
  delete from privado.identificador_documento
   where origem = 'estabelecimento' and estabelecimento_id = p_estabelecimento_id;

  select e.documento into v_documento
    from public.estabelecimento e where e.id = p_estabelecimento_id;
  if not found or v_documento is null then
    return true;
  end if;

  for v_membro in
    select m.usuario_id, u.perfil
      from public.membro_estabelecimento m
      join public.usuario u on u.id = m.usuario_id
     where m.estabelecimento_id = p_estabelecimento_id
       and u.estado <> 'anonimizada'
  loop
    insert into privado.identificador_documento
      (usuario_id, origem, perfil, estabelecimento_id, documento_hmac)
    values
      (v_membro.usuario_id, 'estabelecimento', v_membro.perfil,
       p_estabelecimento_id, privado.documento_hmac(v_documento));
  end loop;

  update privado.documento_reindexamento
     set atualizado_em = privado.agora()
   where singleton and not pendente;
  return true;
exception when others then
  get stacked diagnostics v_estado = returned_sqlstate;
  if v_estado = 'P0002' then
    update privado.documento_reindexamento
       set pendente = true, atualizado_em = privado.agora()
     where singleton;
    return false;
  end if;
  raise;
end $$;

revoke all on function privado.sincronizar_documentos_da_casa(uuid) from public, anon, authenticated;
grant execute on function privado.sincronizar_documentos_da_casa(uuid) to service_role;

-- ── 3. public.aceitar_convite_membro: recusa aceite em casa já sem membros ─────

-- contrato: corpo-sem-mudanca-de-superficie public.aceitar_convite_membro 0.2.126
create or replace function public.aceitar_convite_membro(
  token text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid            uuid := (select auth.uid());
  v_perfil         public.perfil_conta;
  v_token_hash     text;
  v_estab_id       uuid;
  v_convite        privado.convite_membro%rowtype;
  v_membro         public.membro_estabelecimento%rowtype;
  v_email          text;
  v_confirmado     timestamptz;
  v_sem_membros_em timestamptz;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_conta_ativa();

  select u.perfil into v_perfil from public.usuario u where u.id = v_uid;
  if v_perfil = 'profissional' or v_perfil is distinct from 'contratante' then
    perform public.erro(422, 'perfil_incompativel');
  end if;

  if aceitar_convite_membro.token is null or btrim(aceitar_convite_membro.token) = '' then
    perform public.erro(422, 'convite_invalido');
  end if;

  v_token_hash := encode(sha256(convert_to(btrim(aceitar_convite_membro.token), 'UTF8')), 'hex');

  -- Leitura sem trava apenas para localizar o estabelecimento e manter a ordem canônica
  -- estabelecimento (FOR NO KEY UPDATE) -> convite_membro, evitando deadlock 40P01 com excluir_conta.
  select c.estabelecimento_id
    into v_estab_id
    from privado.convite_membro c
   where c.token_hash = v_token_hash
     and c.usado_em is null
     and c.expira_em > privado.agora();

  if not found then
    perform public.erro(422, 'convite_invalido');
  end if;

  -- Serializa com remover_membro, excluir_conta e outro aceite no mesmo estabelecimento ANTES de tocar o convite.
  select e.sem_membros_em into v_sem_membros_em
    from public.estabelecimento e
   where e.id = v_estab_id
     for no key update;

  if not found or v_sem_membros_em is not null then
    perform public.erro(422, 'convite_invalido');
  end if;

  update privado.convite_membro
     set usado_em = privado.agora()
   where token_hash = v_token_hash
     and usado_em is null
     and expira_em > privado.agora()
  returning * into v_convite;

  if not found then
    perform public.erro(422, 'convite_invalido');
  end if;

  -- O convite é do e-mail dele: só a conta com esse e-mail, já confirmado, aceita. O erro() abaixo
  -- levanta exceção e desfaz o update acima, então a recusa não gasta o convite. Mensagem única
  -- (sem details): não diz qual e-mail o convite tem nem qual a conta tem.
  select u.email, u.email_confirmed_at into v_email, v_confirmado
    from auth.users u
   where u.id = v_uid;

  if v_confirmado is null
     or v_email is null
     or lower(btrim(v_email)) <> lower(btrim(v_convite.email)) then
    perform public.erro(403, 'convite_de_outro_email');
  end if;

  -- Quem já é membro e aceita convite de outro papel troca de papel (ON CONFLICT abaixo). Se for
  -- o único administrador, o rebaixamento deixaria a casa sem administrador: mesma regra e mesmo
  -- código de remover_membro.
  select * into v_membro
    from public.membro_estabelecimento m
   where m.estabelecimento_id = v_convite.estabelecimento_id
     and m.usuario_id = v_uid;

  if found and v_membro.papel = 'administrador' and v_convite.papel <> 'administrador' then
    if not exists (select 1 from public.membro_estabelecimento m
                    where m.estabelecimento_id = v_convite.estabelecimento_id
                      and m.papel = 'administrador'
                      and m.usuario_id <> v_uid) then
      perform public.erro(422, 'ultimo_administrador');
    end if;
  end if;

  insert into public.membro_estabelecimento (
    usuario_id, perfil, estabelecimento_id, papel, criado_em
  ) values (
    v_uid, 'contratante', v_convite.estabelecimento_id, v_convite.papel, privado.agora()
  )
  on conflict (usuario_id, estabelecimento_id) do update
    set papel = excluded.papel
  returning * into v_membro;

  return jsonb_build_object(
    'membro_id',          v_membro.id,
    'estabelecimento_id', v_membro.estabelecimento_id,
    'usuario_id',         v_membro.usuario_id,
    'papel',              v_membro.papel
  );
end $$;

comment on function public.aceitar_convite_membro(text) is
  'Aceita convite de membro com token de uso único (RF21). Exige conta de contratante ativa, e-mail confirmado igual ao do convite e estabelecimento ainda com membros (recusa 422 convite_invalido se a casa ficou sem membros por exclusão de conta).';

revoke all on function public.aceitar_convite_membro(text) from public, anon;
grant execute on function public.aceitar_convite_membro(text) to authenticated;

-- ── 4. privado.excluir_conta: marca sem_membros_em e expira convites pendentes ─

create or replace function privado.excluir_conta(p_usuario_id uuid default null::uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid        uuid := coalesce(p_usuario_id, (select auth.uid()));
  v_agora      timestamptz := privado.agora();
  v_usuario    public.usuario%rowtype;
  v_pos        public.posicao%rowtype;
  v_cand       record;
  v_estab      uuid;
  v_cancelados integer := 0;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  -- ── Ordem canônica de travas: estabelecimento (id) -> vaga (id) -> chamada (id) -> usuario ─
  -- Trava antes as casas onde o usuário é membro para serializar com aceitar_convite_membro e
  -- remover_membro antes de qualquer checagem de administrador_unico ou de último membro.
  perform 1 from public.estabelecimento e
   where e.id in (
     select m.estabelecimento_id
       from public.membro_estabelecimento m
      where m.usuario_id = v_uid
   )
   order by e.id
     for no key update;

  perform 1 from public.vaga g
   where (g.estado in ('publicada', 'preenchida')
          and g.estabelecimento_id in (
            select m.estabelecimento_id from public.membro_estabelecimento m
             where m.usuario_id = v_uid
               and not exists (
                 select 1 from public.membro_estabelecimento x
                  where x.estabelecimento_id = m.estabelecimento_id
                    and x.usuario_id <> v_uid)))
      or g.id in (
           select c.vaga_id from public.chamada c
            where (c.criada_por = v_uid
                   or c.profissional_id = (select p.id from public.profissional p where p.usuario_id = v_uid))
              and c.estado = 'aberta')
   order by g.id
     for update;

  perform 1 from public.chamada c
   where (c.criada_por = v_uid
          or c.profissional_id = (select p.id from public.profissional p where p.usuario_id = v_uid))
     and c.estado = 'aberta'
   order by c.id
     for update;

  select * into v_usuario from public.usuario u where u.id = v_uid for update;

  -- Idempotência: se a conta nem chegou a ser criada em public.usuario
  if not found then
    perform privado.concluir_pedido_de_exclusao(v_uid, v_agora);
    return jsonb_build_object(
      'perfil_removido_em', v_agora,
      'dados_apagados_ate', (v_agora::date + 15),
      'turnos_cancelados', 0);
  end if;

  -- Idempotência: conta já anonimizada
  if v_usuario.estado = 'anonimizada' then
    perform privado.concluir_pedido_de_exclusao(v_uid, v_agora);
    return jsonb_build_object(
      'perfil_removido_em', coalesce(v_usuario.anonimizado_em, v_agora),
      'dados_apagados_ate', (coalesce(v_usuario.anonimizado_em, v_agora)::date + 15),
      'turnos_cancelados', 0);
  end if;

  -- Só há conflito quando a administração ficaria sem outro administrador (RF25).
  if exists (
    select 1
      from public.membro_estabelecimento m
     where m.usuario_id = v_uid
       and m.papel = 'administrador'
       and (select count(*) from public.membro_estabelecimento x
             where x.estabelecimento_id = m.estabelecimento_id) > 1
       and (select count(*) from public.membro_estabelecimento x
             where x.estabelecimento_id = m.estabelecimento_id
               and x.papel = 'administrador') = 1
  ) then
    perform public.erro(409, 'administrador_unico');
  end if;

  perform set_config('frila.exclusao_de_conta', 'on', true);
  perform set_config('frila.autor_da_exclusao', v_uid::text, true);

  -- 1. Se for profissional: reabre cada turno futuro através de privado.cancelar_uma_posicao
  if v_usuario.perfil = 'profissional' then
    for v_pos in
      select p.*
        from public.posicao p
       where p.estado = 'confirmada'
         and p.inicio_em > v_agora
         and p.profissional_id = (select x.id from public.profissional x where x.usuario_id = v_uid)
    loop
      perform privado.cancelar_uma_posicao(v_pos.id, v_uid, 'exclusão de conta', true);
      v_cancelados := v_cancelados + 1;
    end loop;
  end if;

  -- 2. Se for contratante: cancela turnos futuros confirmados de estabelecimentos onde for único membro
  if v_usuario.perfil = 'contratante' then
    for v_pos in
      select p.*
        from public.posicao p
        join public.vaga g on g.id = p.vaga_id
       where p.estado = 'confirmada'
         and p.inicio_em > v_agora
         and exists (
           select 1 from public.membro_estabelecimento m
            where m.estabelecimento_id = g.estabelecimento_id
              and m.usuario_id = v_uid
              and not exists (
                select 1 from public.membro_estabelecimento x
                 where x.estabelecimento_id = m.estabelecimento_id
                   and x.usuario_id <> v_uid))
    loop
      perform privado.cancelar_uma_posicao(v_pos.id, v_uid, 'exclusão de conta', false);
      v_cancelados := v_cancelados + 1;
    end loop;
  end if;

  -- Se for profissional: retirar candidaturas pendentes
  if v_usuario.perfil = 'profissional' then
    update public.candidatura
       set estado = 'retirada'
     where profissional_id = (select id from public.profissional where usuario_id = v_uid)
       and estado = 'pendente';
  end if;

  -- Se era o último membro, nenhuma vaga aberta pode continuar sem responsável.
  if v_usuario.perfil = 'contratante' then
    for v_estab in
      select m.estabelecimento_id
        from public.membro_estabelecimento m
       where m.usuario_id = v_uid
         and not exists (
           select 1 from public.membro_estabelecimento x
            where x.estabelecimento_id = m.estabelecimento_id
              and x.usuario_id <> v_uid)
       order by m.estabelecimento_id
    loop
      -- Retira candidaturas pendentes das vagas que serão canceladas e notifica os candidatos
      for v_cand in
        select c.id, c.profissional_id, p.vaga_id
          from public.candidatura c
          join public.posicao p on p.id = c.posicao_id
          join public.vaga g on g.id = p.vaga_id
         where g.estabelecimento_id = v_estab
           and c.estado = 'pendente'
      loop
        update public.candidatura set estado = 'retirada' where id = v_cand.id;
        perform privado.notificar(
          privado.usuario_do_profissional(v_cand.profissional_id),
          'cancelamento',
          v_cand.vaga_id,
          jsonb_build_object('vaga_id', v_cand.vaga_id, 'reaberta', false)
        );
      end loop;

      -- Ordem das travas (CPD2c74A): trava as vagas antes das posições.
      perform 1 from public.vaga g
       where g.estabelecimento_id = v_estab
         and g.estado in ('publicada', 'preenchida')
       order by g.id
         for update;

      update public.posicao p
         set estado = 'cancelada'
       where p.vaga_id in (
         select g.id from public.vaga g
          where g.estabelecimento_id = v_estab
            and g.estado in ('publicada', 'preenchida'))
         and p.estado = 'aberta';

      update public.vaga g
         set estado            = 'cancelada',
             responsavel_local = case
                                   when exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= v_agora
                                   ) then g.responsavel_local
                                   else '[removido por exclusão de conta]'
                                 end,
             traje             = case
                                   when exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= v_agora
                                   ) then g.traje
                                   else null
                                 end,
             observacoes       = case
                                   when exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= v_agora
                                   ) then g.observacoes
                                   else null
                                 end,
             local             = case
                                   when exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and (
                                          (tu.checkout_em is null and po.fim_em + interval '7 days' >= v_agora)
                                          or tu.verificacao = 'verificado'
                                        )
                                   ) then g.local
                                   else '[removido por exclusão de conta]'
                                 end
       where g.estabelecimento_id = v_estab
         and g.estado in ('publicada', 'preenchida');

      -- Marca quando a casa ficou sem membros por exclusão de conta e expira convites pendentes.
      update public.estabelecimento
         set sem_membros_em = coalesce(sem_membros_em, v_agora)
       where id = v_estab;

      update privado.convite_membro
         set expira_em = least(expira_em, v_agora)
       where estabelecimento_id = v_estab
         and usado_em is null
         and expira_em > v_agora;
    end loop;
    delete from public.membro_estabelecimento where usuario_id = v_uid;
  end if;

  perform set_config('frila.exclusao_de_conta', 'off', true);
  perform set_config('frila.autor_da_exclusao', '', true);

  -- Remove os aparelhos registrados
  delete from public.dispositivo where usuario_id = v_uid;

  -- Anonimiza usuario: nome 'Conta encerrada', telefone e e-mail nulos; nascimento e ponto base ficam para o job de retenção
  update public.usuario
     set nome = 'Conta encerrada',
         telefone = null,
         email = null,
         estado = 'anonimizada',
         anonimizado_em = v_agora
   where id = v_uid;

  return jsonb_build_object(
    'perfil_removido_em', v_agora,
    'dados_apagados_ate', (v_agora::date + 15),
    'turnos_cancelados', v_cancelados);
end $function$;

comment on function privado.excluir_conta(uuid) is
  'Exclui/anonimiza conta de usuário (RF25, direito de eliminação - LGPD art. 18, IV). Se contratante único membro, cancela turnos futuros, retira candidaturas pendentes, cancela vagas, sanitiza texto livre, marca sem_membros_em na casa e expira convites pendentes. Conta sem nada a anonimizar também fecha o pedido de exclusão.';

revoke execute on function privado.excluir_conta(uuid) from public, anon, authenticated;
grant  execute on function privado.excluir_conta(uuid) to service_role;

-- ── 5. privado.limpar_casas_pf_sem_membros e integração em limpar_contas_anonimizadas ─

create or replace function privado.limpar_casas_pf_sem_membros(p_dias integer default 15)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_corte timestamptz;
  v_estab record;
  v_midia record;
  v_total integer := 0;
begin
  if p_dias is null or p_dias < 1 then
    raise exception 'p_dias inválido: %', p_dias;
  end if;

  v_corte := v_agora - make_interval(days => p_dias);
  perform set_config('privado.retencao', 'on', true);

  -- 1. Anonimiza casas PF (CPF 11 dígitos) marcadas sem membros há p_dias ou mais e ainda sem membros.
  for v_estab in
    select e.id
      from public.estabelecimento e
     where e.sem_membros_em is not null
       and e.sem_membros_em <= v_corte
       and e.anonimizado_em is null
       and e.documento ~ '^[0-9]{11}$'
       and not exists (
         select 1
           from public.membro_estabelecimento m
          where m.estabelecimento_id = e.id
       )
     order by e.id
       for update of e skip locked
  loop
    update public.estabelecimento
       set nome           = 'Conta encerrada',
           documento      = null,
           endereco       = '[removido por exclusão de conta]',
           ponto          = null,
           anonimizado_em = v_agora
     where id = v_estab.id;

    -- Remove convites de membros (expirados ou usados) da casa PF anonimizada.
    delete from privado.convite_membro
     where estabelecimento_id = v_estab.id;

    -- Enfileira expurgo físico da foto/logo da casa PF (bucket midia-perfil). A linha fica como marca.
    for v_midia in
      select m.id, m.storage_path
        from privado.midia m
       where m.estabelecimento_id = v_estab.id
         and m.estado not in ('removida', 'expurgada')
       order by m.id
         for update of m skip locked
    loop
      update privado.midia
         set estado        = 'removida',
             motivo_recusa = null,
             atualizado_em = v_agora
       where id = v_midia.id;

      perform pgmq.send(
        'expurgo_midia',
        jsonb_build_object(
          'verificacao_id', v_midia.id::text,
          'bucket', 'midia-perfil',
          'caminhos', jsonb_build_array(v_midia.storage_path, replace(v_midia.storage_path, '.jpg', '_thumb.jpg')),
          'origem', 'foto_perfil'
        )
      );
    end loop;

    v_total := v_total + 1;
  end loop;

  -- 2. Convergência de Storage: mídia de casa PF já anonimizada ainda com arquivo sem pedido na fila.
  for v_midia in
    select m.id, m.storage_path
      from privado.midia m
      join public.estabelecimento e on e.id = m.estabelecimento_id
     where e.anonimizado_em is not null
       and m.estado in ('removida', 'expurgada')
       and exists (
         select 1 from storage.objects o
          where o.bucket_id = 'midia-perfil'
            and o.name in (m.storage_path, replace(m.storage_path, '.jpg', '_thumb.jpg'))
       )
       and not exists (
         select 1 from pgmq.q_expurgo_midia q
          where q.message ->> 'verificacao_id' = m.id::text
       )
     limit 500
  loop
    update privado.midia
       set motivo_recusa = null
     where id = v_midia.id
       and motivo_recusa is not null;

    perform pgmq.send(
      'expurgo_midia',
      jsonb_build_object(
        'verificacao_id', v_midia.id::text,
        'bucket', 'midia-perfil',
        'caminhos', jsonb_build_array(v_midia.storage_path, replace(v_midia.storage_path, '.jpg', '_thumb.jpg')),
        'origem', 'foto_perfil'
      )
    );
  end loop;

  perform set_config('privado.retencao', 'off', true);
  return v_total;
end $$;

comment on function privado.limpar_casas_pf_sem_membros(integer) is
  'Anonimiza dados identificadores de casas PF (CPF 11 dígitos) marcadas sem membros por exclusão de conta há p_dias (padrão 15) ou mais: nome vira Conta encerrada, documento e ponto viram NULL (liberando o CPF), endereco vira marcador neutro, convites são removidos e mídias entram na fila expurgo_midia. Casas com CNPJ, com membros ou órfãs sem sem_membros_em ficam intocadas. Idempotente.';

revoke execute on function privado.limpar_casas_pf_sem_membros(integer) from public, anon, authenticated;
grant  execute on function privado.limpar_casas_pf_sem_membros(integer) to service_role;

create or replace function privado.limpar_contas_anonimizadas(p_dias integer default 15)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_candidato record;
  v_total     integer := 0;
begin
  for v_candidato in
    select u.id, p.id as profissional_id
      from public.usuario u
      left join public.profissional p on p.usuario_id = u.id
     where u.estado = 'anonimizada'
       and u.anonimizado_em <= privado.agora() - (p_dias || ' days')::interval
       and (
         u.nascimento is not null
         or p.ponto_base is not null
         or p.apresentacao is not null
         or p.onde_trabalhei is not null
         or p.experiencia_faixa is not null
         or p.cursos is not null
         or p.idiomas is not null
         or exists (select 1 from public.disponibilidade d where d.profissional_id = p.id)
         or exists (select 1 from public.profissional_funcao pf where pf.profissional_id = p.id)
         or exists (select 1 from public.dispositivo disp where disp.usuario_id = u.id)
         or exists (select 1 from public.ocorrencia o
                     where o.autor_id = u.id
                       and (o.motivo <> '[removido por exclusão de conta]' or o.relato is not null))
         or exists (
           select 1 from public.chamada c
            where (c.criada_por = u.id or c.profissional_id = p.id)
              and c.recado is not null
         )
         or exists (
           select 1 from public.vaga g
            where g.publicado_por = u.id
              and (
                (
                  not (
                    (g.estado = 'publicada' and g.inicio_em > privado.agora())
                    or exists (
                      select 1 from public.posicao po
                       join public.turno tu on tu.posicao_id = po.id
                      where po.vaga_id = g.id
                        and po.estado <> 'cancelada'
                        and tu.checkout_em is null
                        and po.fim_em + interval '7 days' >= privado.agora()
                    )
                  )
                  and (
                    g.responsavel_local <> '[removido por exclusão de conta]'
                    or g.traje is not null
                    or g.observacoes is not null
                  )
                )
                or (
                  g.local <> '[removido por exclusão de conta]'
                  and not (
                    (g.estado = 'publicada' and g.inicio_em > privado.agora())
                    or exists (
                      select 1 from public.posicao po
                       join public.turno tu on tu.posicao_id = po.id
                      where po.vaga_id = g.id
                        and (
                          (po.estado <> 'cancelada'
                           and tu.checkout_em is null
                           and po.fim_em + interval '7 days' >= privado.agora())
                          or tu.verificacao = 'verificado'
                        )
                    )
                  )
                )
              )
         )
       )
  loop
    perform set_config('privado.retencao', 'on', true);

    -- 1. Apaga disponibilidade semanal, funções e ponto base do profissional
    if v_candidato.profissional_id is not null then
      delete from public.disponibilidade where profissional_id = v_candidato.profissional_id;
      delete from public.profissional_funcao where profissional_id = v_candidato.profissional_id;
      update public.profissional
         set ponto_base = null,
             apresentacao = null,
             onde_trabalhei = null,
             experiencia_faixa = null,
             cursos = null,
             idiomas = null
       where id = v_candidato.profissional_id;
    end if;

    -- 2. Apaga aparelhos registrados
    delete from public.dispositivo where usuario_id = v_candidato.id;

    -- 3. Substitui o motivo das ocorrências de autoria dela pelo marcador neutro e apaga o relato
    update public.ocorrencia
       set motivo = '[removido por exclusão de conta]',
           relato = null
     where autor_id = v_candidato.id
       and (motivo <> '[removido por exclusão de conta]' or relato is not null);

    -- 4. Zera data de nascimento
    update public.usuario
       set nascimento = null
     where id = v_candidato.id;

    -- 5. Sanitiza recado de chamadas diretas (RN42, CD-C19)
    update public.chamada
       set recado = null
     where (criada_por = v_candidato.id or profissional_id = v_candidato.profissional_id)
       and recado is not null;

    -- B-069 (#565): as vagas que o update abaixo sanitiza são travadas antes, em ordem de id, a ordem do
    -- expirar_chamadas (20261117170000).
    perform 1
      from public.vaga g
     where g.publicado_por = v_candidato.id
       and (
         (
           not (
             (g.estado = 'publicada' and g.inicio_em > privado.agora())
             or exists (
               select 1 from public.posicao po
                join public.turno tu on tu.posicao_id = po.id
               where po.vaga_id = g.id
                 and po.estado <> 'cancelada'
                 and tu.checkout_em is null
                 and po.fim_em + interval '7 days' >= privado.agora()
             )
           )
           and (
             g.responsavel_local <> '[removido por exclusão de conta]'
             or g.traje is not null
             or g.observacoes is not null
           )
         )
         or (
           g.local <> '[removido por exclusão de conta]'
           and not (
             (g.estado = 'publicada' and g.inicio_em > privado.agora())
             or exists (
               select 1 from public.posicao po
                join public.turno tu on tu.posicao_id = po.id
               where po.vaga_id = g.id
                 and (
                   (po.estado <> 'cancelada'
                    and tu.checkout_em is null
                    and po.fim_em + interval '7 days' >= privado.agora())
                   or tu.verificacao = 'verificado'
                 )
             )
           )
         )
       )
     order by g.id
       for no key update of g;

    -- 6. Sanitiza texto livre das vagas publicadas pelo titular excluído
    update public.vaga g
       set responsavel_local = case
                                 when (g.estado = 'publicada' and g.inicio_em > privado.agora())
                                   or exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= privado.agora()
                                   ) then g.responsavel_local
                                 else '[removido por exclusão de conta]'
                               end,
           traje             = case
                                 when (g.estado = 'publicada' and g.inicio_em > privado.agora())
                                   or exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= privado.agora()
                                   ) then g.traje
                                 else null
                               end,
           observacoes       = case
                                 when (g.estado = 'publicada' and g.inicio_em > privado.agora())
                                   or exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and po.estado <> 'cancelada'
                                       and tu.checkout_em is null
                                       and po.fim_em + interval '7 days' >= privado.agora()
                                   ) then g.observacoes
                                 else null
                               end,
           local             = case
                                 when (g.estado = 'publicada' and g.inicio_em > privado.agora())
                                   or exists (
                                     select 1 from public.posicao po
                                      join public.turno tu on tu.posicao_id = po.id
                                     where po.vaga_id = g.id
                                       and (
                                         (po.estado <> 'cancelada'
                                          and tu.checkout_em is null
                                          and po.fim_em + interval '7 days' >= privado.agora())
                                         or tu.verificacao = 'verificado'
                                       )
                                   ) then g.local
                                 else '[removido por exclusão de conta]'
                               end
     where g.publicado_por = v_candidato.id
       and (
         (
           not (
             (g.estado = 'publicada' and g.inicio_em > privado.agora())
             or exists (
               select 1 from public.posicao po
                join public.turno tu on tu.posicao_id = po.id
               where po.vaga_id = g.id
                 and po.estado <> 'cancelada'
                 and tu.checkout_em is null
                 and po.fim_em + interval '7 days' >= privado.agora()
             )
           )
           and (
             g.responsavel_local <> '[removido por exclusão de conta]'
             or g.traje is not null
             or g.observacoes is not null
           )
         )
         or (
           g.local <> '[removido por exclusão de conta]'
           and not (
             (g.estado = 'publicada' and g.inicio_em > privado.agora())
             or exists (
               select 1 from public.posicao po
                join public.turno tu on tu.posicao_id = po.id
               where po.vaga_id = g.id
                 and (
                   (po.estado <> 'cancelada'
                    and tu.checkout_em is null
                    and po.fim_em + interval '7 days' >= privado.agora())
                   or tu.verificacao = 'verificado'
                 )
             )
           )
         )
       );

    perform set_config('privado.retencao', 'off', true);
    v_total := v_total + 1;
  end loop;

  -- 7. Anonimiza casas PF sem membros após p_dias da exclusão do último membro.
  perform privado.limpar_casas_pf_sem_membros(p_dias);

  return v_total;
end $$;

comment on function privado.limpar_contas_anonimizadas(integer) is
  'Limpa dados residuais de contas anonimizadas após o período de retenção (padrão 15 dias) e anonimiza casas PF sem membros há p_dias ou mais via privado.limpar_casas_pf_sem_membros(p_dias).';

revoke execute on function privado.limpar_contas_anonimizadas(integer) from public, anon, authenticated;
grant  execute on function privado.limpar_contas_anonimizadas(integer) to service_role;

-- ═══ supabase/migrations/20261223060000_marcar_casas_pf_orfas_anteriores.sql (byte a byte) ═══
-- Decisão do JP em 23/12/2026 (ADR-004): incluir as casas com CPF (11 dígitos) que JÁ estavam sem
-- nenhum membro antes da migração 20261223050000_exclusao_dados_casa_pf.sql.
--
-- Esta migração NÃO apaga nem anonimiza nada: apenas grava `sem_membros_em = privado.agora()`
-- (iniciando a carência de 15 dias para que a rotina existente `privado.limpar_casas_pf_sem_membros(15)`
-- faça a anonimização depois; após os 15 dias, a anonimização é irreversível) e expira eventuais
-- convites pendentes dessas casas, exatamente como `privado.excluir_conta` faz.
--
-- Escopo e garantias:
-- - Somente casas com CPF (`documento ~ '^[0-9]{11}$'`), ainda não marcadas (`sem_membros_em is null`),
--   não anonimizadas (`anonimizado_em is null`) e sem nenhum membro em `public.membro_estabelecimento`.
-- - Casas com CNPJ (numérico ou alfanumérico, inclusive MEI) ficam intocadas.
-- - Casas já marcadas ou já anonimizadas ficam intocadas.
-- - Ordem canônica de travas do #769: `public.estabelecimento (ORDER BY e.id FOR NO KEY UPDATE)` ->
--   reconfirma ausência de membros sob a trava -> `privado.convite_membro`. Zero deadlock com
--   `privado.excluir_conta` e `public.aceitar_convite_membro`.

select set_config('lock_timeout', '2s', true);

create or replace function privado.marcar_casas_pf_orfas_anteriores()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_estab record;
  v_total integer := 0;
begin
  -- Ordem canônica: trava public.estabelecimento (ORDER BY id, FOR NO KEY UPDATE) antes de
  -- reconfirmar ausência de membros e antes de expirar convites pendentes.
  for v_estab in
    select e.id
      from public.estabelecimento e
     where e.documento ~ '^[0-9]{11}$'
       and e.sem_membros_em is null
       and e.anonimizado_em is null
       and not exists (
         select 1
           from public.membro_estabelecimento m
          where m.estabelecimento_id = e.id
       )
     order by e.id
       for no key update of e
  loop
    -- Reconfirma após adquirir a trava (READ COMMITTED): se um aceitar_convite_membro concorrente
    -- inseriu membro antes da trava ser obtida, não marca a casa.
    if exists (
      select 1
        from public.membro_estabelecimento m
       where m.estabelecimento_id = v_estab.id
    ) then
      continue;
    end if;

    update public.estabelecimento
       set sem_membros_em = v_agora
     where id = v_estab.id
       and sem_membros_em is null
       and anonimizado_em is null;

    if not found then
      continue;
    end if;

    update privado.convite_membro
       set expira_em = least(expira_em, v_agora)
     where estabelecimento_id = v_estab.id
       and usado_em is null
       and expira_em > v_agora;

    v_total := v_total + 1;
  end loop;

  return v_total;
end $$;

comment on function privado.marcar_casas_pf_orfas_anteriores() is
  'Marca sem_membros_em = privado.agora() e expira convites pendentes em casas com CPF (11 dígitos) já órfãs (sem membros, sem sem_membros_em e não anonimizadas), iniciando os 15 dias de carência antes da anonimização por privado.limpar_casas_pf_sem_membros(15). Não apaga nem anonimiza dados. Idempotente.';

revoke execute on function privado.marcar_casas_pf_orfas_anteriores() from public, anon, authenticated;
grant  execute on function privado.marcar_casas_pf_orfas_anteriores() to service_role;

-- Marca casas PF já órfãs existentes no momento da migração (15 dias de carência a partir daqui).
select privado.marcar_casas_pf_orfas_anteriores();

-- ═══ histórico ═══
insert into supabase_migrations.schema_migrations (version, name, statements) values
  ('20261126120000', 'meus_dados_nome_inteiro_da_contraparte_519', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127041000', 'reenvio_otp_cooldown_30s', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127050000', 'criar_desafio_devolve_cooldown_efetivo', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127051000', 'configuracao_do_app_reenviar_otp_em_segundos', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127060000', 'solicitar_upload_midia_v2', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127070000', 'painel_estabelecimento_origem', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127071000', 'detalhe_vaga_origem', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127072000', 'turno_vaga_origem', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127100000', 'publicar_vaga_chave_antes_do_corpo', array['aplicada pelo pacote de 23/12/2026']),
  ('20261127110000', 'midia_enviada_em', array['aplicada pelo pacote de 23/12/2026']),
  ('20261202140000', 'painel_em_atraso_limiar_da_reabertura', array['aplicada pelo pacote de 23/12/2026']),
  ('20261216120000', 'cnpj_alfanumerico', array['aplicada pelo pacote de 23/12/2026']),
  ('20261216153000', 'documento_da_conta', array['aplicada pelo pacote de 23/12/2026']),
  ('20261216170000', 'resolver_login_documento', array['aplicada pelo pacote de 23/12/2026']),
  ('20261219230000', 'turno_sem_contato_reafirmado', array['aplicada pelo pacote de 23/12/2026']),
  ('20261220180000', 'pedido_de_exclusao_conta_sem_cadastro', array['aplicada pelo pacote de 23/12/2026']),
  ('20261223050000', 'exclusao_dados_casa_pf', array['aplicada pelo pacote de 23/12/2026']),
  ('20261223060000', 'marcar_casas_pf_orfas_anteriores', array['aplicada pelo pacote de 23/12/2026'])
on conflict (version) do nothing;

-- Conferência dentro da transação: se algo não ficou como no ensaio, nada entra.
do $confere$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261223060000'
     or (select count(*) from supabase_migrations.schema_migrations) <> 282
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261126120000','20261127041000','20261127050000','20261127051000','20261127060000','20261127070000','20261127071000','20261127072000','20261127100000','20261127110000','20261202140000','20261216120000','20261216153000','20261216170000','20261219230000','20261220180000','20261223050000','20261223060000')) <> 18 then
    raise exception 'recusado: o histórico não está como esperado (topo 20261223060000, 282 versões, 18 do pacote)';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'acionar_sincronizacao_documento_casa') <> '06f65bf77f9ab0b1218031dde4740ef5' then
    raise exception 'recusado: o corpo de privado.acionar_sincronizacao_documento_casa não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'criar_desafio_dispositivo') <> '3c4166ced0d11fe33b875dd7db26a139' then
    raise exception 'recusado: o corpo de privado.criar_desafio_dispositivo não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'documento_em_mascara') <> 'cb83b2d048ee1a1bb728513b61ec440e' then
    raise exception 'recusado: o corpo de privado.documento_em_mascara não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'documento_valido') <> '164c69cf20da6e232539b78d0f9feba9' then
    raise exception 'recusado: o corpo de privado.documento_valido não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'excluir_conta') <> 'fbe714710aeddfe726a462bf4e409d8b' then
    raise exception 'recusado: o corpo de privado.excluir_conta não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_casas_pf_sem_membros') <> 'd67154a910c4079d9590403dd516653b' then
    raise exception 'recusado: o corpo de privado.limpar_casas_pf_sem_membros não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_contas_anonimizadas') <> 'd6de948a18ae33fb1a5d191228bd1235' then
    raise exception 'recusado: o corpo de privado.limpar_contas_anonimizadas não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_documentos_conta_anonimizada') <> 'a90aa90aa05bd04134ff73f877ffbe3c' then
    raise exception 'recusado: o corpo de privado.limpar_documentos_conta_anonimizada não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'marcar_casas_pf_orfas_anteriores') <> '4aeae8ae19b56d63b252874efd087bb4' then
    raise exception 'recusado: o corpo de privado.marcar_casas_pf_orfas_anteriores não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'meus_dados') <> '08c47cad293b2589f5d73fbc1e86e122' then
    raise exception 'recusado: o corpo de privado.meus_dados não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'midia_em_json') <> '106c37fa9f8e3fc19a3ad30f7668bbe9' then
    raise exception 'recusado: o corpo de privado.midia_em_json não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'normalizar_documento') <> '5d26697ffd54cb8c04bc8c9e2a8be08d' then
    raise exception 'recusado: o corpo de privado.normalizar_documento não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'reindexar_documentos_estabelecimento') <> '80a9d456c033734a53b4c82a61222e49' then
    raise exception 'recusado: o corpo de privado.reindexar_documentos_estabelecimento não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'reservar_reenvio_desafio') <> '6726b805280bd58058744eed45c3ad16' then
    raise exception 'recusado: o corpo de privado.reservar_reenvio_desafio não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'resolver_login_por_documento') <> 'e6a4efdafc5c07eed1b4c345f2db4674' then
    raise exception 'recusado: o corpo de privado.resolver_login_por_documento não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'sincronizar_documentos_da_casa') <> '5c242cde30bf017d47f11b6b80eafd2c' then
    raise exception 'recusado: o corpo de privado.sincronizar_documentos_da_casa não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'turno_em_json') <> 'ce206b01a604bfad8132ca03f8823766' then
    raise exception 'recusado: o corpo de privado.turno_em_json não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'aceitar_convite_membro') <> '57e37dc1592bbaf6ebf543e34e786846' then
    raise exception 'recusado: o corpo de public.aceitar_convite_membro não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'cadastrar_estabelecimento') <> 'b8cccba79494d07053b20ef8e239eb1c' then
    raise exception 'recusado: o corpo de public.cadastrar_estabelecimento não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'configuracao_do_app') <> 'bea93ee75262524150f1324f87afc850' then
    raise exception 'recusado: o corpo de public.configuracao_do_app não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'conta_em_json') <> '7eb8b6fad755de7e3e331612d22cc8b4' then
    raise exception 'recusado: o corpo de public.conta_em_json não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'criar_conta') <> '8309398213aade5233ddaed49d778b3b' then
    raise exception 'recusado: o corpo de public.criar_conta não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'detalhe_vaga') <> '5416c75d73bb55fc11b874b568878eca' then
    raise exception 'recusado: o corpo de public.detalhe_vaga não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'informar_documento') <> 'd6e1a00d93ec45b9b1238e69963d3d6d' then
    raise exception 'recusado: o corpo de public.informar_documento não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'painel_estabelecimento') <> '4405d075c05df41450a5ae6dc316de14' then
    raise exception 'recusado: o corpo de public.painel_estabelecimento não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'publicar_vaga') <> 'c107012c09c4e1116b9c50bae1c6b0e0' then
    raise exception 'recusado: o corpo de public.publicar_vaga não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'solicitar_upload_midia_v2') <> '939ced7ade78d6d8cebeb4853270975d' then
    raise exception 'recusado: o corpo de public.solicitar_upload_midia_v2 não é o esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'vaga_publica') <> 'c1f74bd04aca0a8e0ce5d1659ec43349' then
    raise exception 'recusado: o corpo de public.vaga_publica não é o esperado';
  end if;
end $confere$;
commit;
