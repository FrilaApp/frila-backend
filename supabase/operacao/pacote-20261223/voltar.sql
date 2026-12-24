-- VOLTAR o pacote de 23/12/2026. Uma transação só; só roda no estado que o aplicar.sql deixou.
-- Gerado por scripts/gerar-pacote-20261223.py; não edite à mão.
-- NÃO VOLTA: casa já anonimizada (o script recusa), convites expirados pela marcação, documentos de conta
-- coletados depois do pacote (a tabela é apagada) e pedidos de exclusão já concluídos.
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261223060000);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$ begin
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
  if exists (select 1 from public.estabelecimento where anonimizado_em is not null) then
    raise exception 'recusado: já há casa anonimizada; a volta exigiria o backup (ver ROTEIRO.md)';
  end if;
  if exists (select 1 from public.estabelecimento where documento !~ '^([0-9]{11}|[0-9]{14})$') then
    raise exception 'recusado: já há CNPJ alfanumérico cadastrado; a restrição antiga não o aceita';
  end if;
  if exists (select 1 from privado.identificador_documento where origem = 'conta') then
    raise exception 'recusado: já há documento de conta coletado; apagar é decisão à parte';
  end if;
end $guarda$;

-- gatilhos e objetos novos
drop trigger documento_conta_sync_membro on public.membro_estabelecimento;
drop trigger documento_conta_sync_estabelecimento on public.estabelecimento;
drop trigger documento_conta_limpa_anonimizada on public.usuario;
drop function public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text);

-- ═══ privado.criar_desafio_dispositivo: como na main ═══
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
  v_agora  timestamptz := privado.agora();
  v_expira timestamptz := v_agora + interval '10 minutes';
  v_id     uuid;
begin
  insert into privado.desafios_dispositivo (
    usuario_id, email_normalizado, email_hash, plataforma, criado_em, expira_em
  )
  values (
    p_usuario_id, lower(btrim(p_email)), p_email_hash, p_plataforma, v_agora, v_expira
  )
  returning id into v_id;

  return jsonb_build_object(
    'desafio_id', v_id,
    'expira_em',  v_expira
  );
end $$;

-- ═══ privado.documento_valido: como na main ═══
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
  if doc is null or doc !~ '^([0-9]{11}|[0-9]{14})$' then
    return false;
  end if;
  -- Todos os dígitos iguais.
  if doc ~ '^(.)\1*$' then
    return false;
  end if;

  n := length(doc);
  d := array(select substr(doc, i, 1)::int from generate_series(1, n) i);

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
  'CPF ou CNPJ, só dígitos, com os dois dígitos verificadores certos e sem sequência repetida (RF02).';

-- ═══ privado.excluir_conta: como na main ═══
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
    return jsonb_build_object(
      'perfil_removido_em', v_agora,
      'dados_apagados_ate', (v_agora::date + 15),
      'turnos_cancelados', 0);
  end if;

  -- Idempotência: conta já anonimizada
  if v_usuario.estado = 'anonimizada' then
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
  'Exclui/anonimiza conta de usuário (RF25, direito de eliminação - LGPD art. 18, IV). Se contratante único membro, cancela turnos futuros, retira candidaturas pendentes, cancela vagas e sanitiza texto livre preservando turnos em andamento (LGPD art. 7º, V) e local de turnos verificados (LGPD art. 7º, VI).';

-- ═══ privado.limpar_contas_anonimizadas: como na main ═══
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
    -- expirar_chamadas (20261117170000); o update, sem ordem própria, pegava várias vagas fora de ordem.
    -- O filtro é o do update, igual. O modo é o do update (FOR NO KEY UPDATE). O update segue com o
    -- filtro dele, inteiro, e sanitiza tudo o que sanitizava.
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

  return v_total;
end $$;
comment on function privado.limpar_contas_anonimizadas(integer) is
  'Limpa dados residuais de contas anonimizadas após o período de retenção (padrão 15 dias). Apaga disponibilidade, funções, aparelhos, zera nascimento, sanitiza recado de chamada direta e textos livres de vagas publicadas pelo titular excluído. As vagas que sanitiza são travadas antes, em ordem de id, a ordem do expirar_chamadas (B-069, #565).';

-- ═══ privado.midia_em_json: como na main ═══
create or replace function privado.midia_em_json(m privado.midia) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', m.id,
    'tipo', m.tipo,
    'estado', case when m.estado = 'expurgada' then 'removida' else m.estado end,
    'motivo_recusa', m.motivo_recusa,
    'pode_pedir_nova_analise', privado.midia_pode_pedir_nova_analise(m),
    'estabelecimento_id', m.estabelecimento_id)
$$;

-- ═══ privado.reservar_reenvio_desafio: como na main ═══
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
  v_row        privado.desafios_dispositivo%rowtype;
begin
  -- Mantém o mesmo desafio_id e NÃO incrementa tentativas de verificação OTP.
  -- Exige cooldown mínimo de 60s entre reenvios e teto de 3 reenvios por desafio.
  update privado.desafios_dispositivo
     set reenvios          = reenvios + 1,
         ultimo_reenvio_em = v_agora,
         expira_em         = v_nova_exp
   where id = p_desafio_id
     and usado_em is null
     and expira_em > v_agora
     and reenvios < 3
     and coalesce(ultimo_reenvio_em, criado_em) <= v_agora - interval '60 seconds'
  returning * into v_row;

  if found then
    return jsonb_build_object(
      'status',            'ok',
      'desafio_id',        v_row.id,
      'email_normalizado', v_row.email_normalizado,
      'email_hash',        v_row.email_hash,
      'expira_em',         v_row.expira_em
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

-- ═══ privado.turno_em_json: como na main ═══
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
comment on function privado.turno_em_json(uuid, uuid) is
  'Turno com confirmado_em para janela simétrica do aviso a caminho (0.2.106); mantém coordenadas, cancelamento e avaliação.';

-- ═══ public.aceitar_convite_membro: como na main ═══
create or replace function public.aceitar_convite_membro(
  token text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid        uuid := (select auth.uid());
  v_perfil     public.perfil_conta;
  v_token_hash text;
  v_convite    privado.convite_membro%rowtype;
  v_membro     public.membro_estabelecimento%rowtype;
  v_email      text;
  v_confirmado timestamptz;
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

  -- Serializa com remover_membro e com outro aceite no mesmo estabelecimento: a contagem de
  -- administradores abaixo só vale com a linha trancada. FOR NO KEY UPDATE não bloqueia as
  -- chaves estrangeiras que apontam para o estabelecimento (vaga, membro).
  perform 1 from public.estabelecimento e where e.id = v_convite.estabelecimento_id for no key update;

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
  'Aceita convite de membro com token de uso único (RF21). Exige conta de contratante ativa e o e-mail da conta (confirmado) igual ao do convite, sem diferenciar maiúsculas e espaços; outro e-mail: 403 convite_de_outro_email, sem consumir o convite.';

-- ═══ public.cadastrar_estabelecimento: como na main ═══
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
  v_doc    text := btrim(cadastrar_estabelecimento.documento);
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

-- ═══ public.configuracao_do_app: como na main ═══
create or replace function public.configuracao_do_app(plataforma text default null, versao_app text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_config privado.configuracao_app;
  -- De 1 a 4 partes (0.2.67, a mesma regra de versao_minima e registrar_dispositivo.versao_app); fora
  -- disso vale como ausente, sem erro, porque é a chamada da abertura.
  v_versao text := case when versao_app ~ '^[0-9]{1,6}(\.[0-9]{1,6}){0,3}$' then versao_app end;
begin
  if plataforma is null or btrim(plataforma) = '' then perform public.erro(422,'campo_obrigatorio','plataforma'); end if;
  if not plataforma = any(enum_range(null::public.plataforma)::text[]) then
    perform public.erro(422,'campo_invalido','plataforma');
  end if;
  select c.* into v_config from privado.configuracao_app c where c.plataforma::text = configuracao_do_app.plataforma;
  if not found then perform public.erro(404,'nao_encontrado','plataforma'); end if;
  return jsonb_build_object('plataforma',v_config.plataforma,'versao_minima',v_config.versao_minima,
    'versao_recomendada',v_config.versao_recomendada,'url_da_loja',v_config.url_da_loja,'mensagem',v_config.mensagem,
    'recursos', jsonb_build_object(
      'foto_de_perfil', privado.recurso_na_versao('foto_de_perfil', configuracao_do_app.plataforma, v_versao),
      'chamada_direta', privado.recurso_na_versao('chamada_direta', configuracao_do_app.plataforma, v_versao),
      'perfil_rico',    privado.recurso_na_versao('perfil_rico',    configuracao_do_app.plataforma, v_versao),
      -- 0.2.68: a chave global e o mínimo por plataforma, como os outros. A lista de casas do piloto
      -- (privado.recurso_estabelecimento) não entra aqui: ela vale por turno, nas duas operações.
      'checkin_por_codigo', privado.recurso_na_versao('checkin_por_codigo', configuracao_do_app.plataforma, v_versao),
      -- 0.2.88: a busca e o "Aceito chamadas diretas", só com a chamada direta também ligada.
      'busca_profissionais', privado.recurso_na_versao('busca_profissionais', configuracao_do_app.plataforma, v_versao)
                             and privado.recurso_na_versao('chamada_direta', configuracao_do_app.plataforma, v_versao)));
end $$;
comment on function public.configuracao_do_app(text, text) is
  'Versão mínima, versão recomendada, URL da loja e mensagem opcional da plataforma (contrato: ConfiguracaoDoApp). Única função de public liberada para anon: o app abaixo da mínima precisa saber disso antes de ter sessão. 422 para plataforma ausente ou fora do enum; 404 para plataforma sem configuração. Desde 0.2.65, os recursos dependem de versao_app (privado.recurso_na_versao).';

-- ═══ public.conta_em_json: como na main ═══
create or replace function public.conta_em_json(u public.usuario)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id',            u.id,
    'perfil',        u.perfil,
    'nome',          u.nome,
    'telefone',      '',
    'email',         u.email,
    'nascimento',    u.nascimento,
    'estado',        u.estado,
    'termos_versao', u.termos_versao)
$$;
comment on function public.conta_em_json(public.usuario) is
  'A conta no formato Usuario do contrato (criar_conta e minha_conta). Desde a 0.2.123 `telefone` é sempre texto vazio, nunca o número gravado nem null: a chave fica só porque os apps já instalados a leem como texto obrigatório.';

-- ═══ public.detalhe_vaga: como na main ═══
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
    'publicado_em',          v.publicado_em);
end $$;
comment on function public.detalhe_vaga(uuid) is
  'Detalhe da vaga para quem ainda não se candidatou (RF04, UC03). Sem documento e sem contato (RN10). Vaga escondida por bloqueio ou por demonstração responde 404, e não 403: o 403 confirmaria que ela existe. Depois do início, posicoes_abertas conta só as reabertas por atraso dentro do prazo (contrato 0.2.19). Expõe regiao_administrativa no schema Vaga / VagaDetalhe. Vaga direta (origem chamada_direta, 0.2.55): 404 a quem não é da casa nem ocupa a posição.';

-- ═══ public.painel_estabelecimento: como na main ═══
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
              'valor_centavos',        v.valor_centavos),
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
  'Vagas, candidatos, contratados, check-ins, cancelamentos e republicável em urgência do estabelecimento (RF20, RF13, RF14, RN12, UC07, D1-C). Contrato 0.2.41. checkins_pendentes lista apenas turnos com verificacao = pendente.';

-- ═══ public.publicar_vaga: como na main ═══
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

  -- RF04: chave de idempotência do cliente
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
  'Publica uma vaga e enfileira o despacho no pgmq. Idempotente pela chave gerada pelo app. regiao_administrativa obrigatória (0.2.20) e validada contra o catálogo ativo (RN44). O corpo é conferido por privado.validar_nova_vaga, a mesma conferência de cada item de publicar_escala (0.2.96).';

-- ═══ public.vaga_publica: como na main ═══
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
    -- 0.2.101: o nome só de casa com CNPJ (14 dígitos) e só com a vaga aberta e ainda não começada.
    -- Falha fechada: documento em qualquer outro formato, CPF, ou vaga fora de 'publicada' → null.
    'estabelecimento_nome',  case when v_e.documento ~ '^[0-9]{14}$'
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

-- ═══ privado.meus_dados: a 20261216153000 renomeou a da main e criou outra por cima ═══
drop function privado.meus_dados(uuid);
alter function privado.meus_dados_sem_documento(uuid) rename to meus_dados;

-- ═══ privado.nome_do_profissional_para: comentário como na main ═══
comment on function privado.nome_do_profissional_para(uuid, uuid) is
  'O nome do profissional como o leitor o vê (contrato 0.2.89): inteiro para o próprio profissional e para o contratante com vínculo vigente (candidatura, turno ou equipe); "Maria L." para todo outro leitor; "Conta encerrada" para conta anonimizada. perfil_publico_profissional o usa com auth.uid(). Quem lê sem sessão (a exportação, privado.meus_dados, pela Edge Function) recebe o nome curto até o ajuste do turno_em_json, que o JP reescreve nos PRs #513 e #516.';

-- ═══ public.criar_conta: a de seis argumentos, como na main ═══
create or replace function public.criar_conta(
  perfil        public.perfil_conta,
  nome          text,
  telefone      text default null,
  nascimento    date default null,
  termos_versao text default null,
  sinal_idade   text default null
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_uid         uuid := (select auth.uid());
  v_email       text;
  v_linha       public.usuario%rowtype;
  v_hoje_sp     date;
  v_aferida_por text;
  v_aferida_em  timestamptz;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  select * into v_linha from public.usuario u where u.id = v_uid;
  if found then
    if v_linha.perfil is distinct from criar_conta.perfil then
      perform public.erro(409, 'conta_existente', 'perfil_divergente');
    end if;
    return public.conta_em_json(v_linha);
  end if;

  if criar_conta.nome is null or length(btrim(criar_conta.nome)) < 2 then
    perform public.erro(422, 'campo_obrigatorio', 'nome');
  end if;

  -- Diretriz 1.2: o nome aparece para a contraparte no turno e no perfil público.
  if not privado.texto_aceitavel(criar_conta.nome) then
    perform public.erro(422, 'campo_invalido', 'nome');
  end if;

  -- 0.2.123: `telefone` é aceito e ignorado (o app já instalado ainda o manda). O `perform` só o referencia, para
  -- o lint do plpgsql não acusar parâmetro sem uso.
  perform criar_conta.telefone;
  if criar_conta.nascimento is null then
    perform public.erro(422, 'campo_obrigatorio', 'nascimento');
  end if;
  if criar_conta.termos_versao is null or btrim(criar_conta.termos_versao) = '' then
    perform public.erro(422, 'campo_obrigatorio', 'termos_versao');
  end if;

  -- Sinal de idade (cartão LQlwDaYZ): opcional; presente, só os três valores do contrato.
  -- `abaixo_de_18` não está na lista de propósito — o app bloqueia antes de chamar, e um
  -- valor que o servidor não sabe gravar como prova é erro do cliente, não dado.
  if criar_conta.sinal_idade is not null then
    if criar_conta.sinal_idade not in ('dezoito_ou_mais', 'recusou', 'indisponivel') then
      perform public.erro(422, 'campo_invalido', 'sinal_idade');
    end if;
    v_aferida_por := case when criar_conta.sinal_idade = 'dezoito_ou_mais'
                          then 'aparelho' else 'declaracao' end;
    v_aferida_em  := privado.agora();
  end if;

  v_hoje_sp := (privado.agora() at time zone 'America/Sao_Paulo')::date;
  if criar_conta.nascimento > (v_hoje_sp - interval '18 years') then
    perform public.erro(422, 'menor_de_idade');
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;
  if v_email is null then
    perform public.erro(401, 'nao_autenticado', 'sem_email_confirmado');
  end if;

  begin
    insert into public.usuario (id, perfil, nome, email, nascimento,
                                termos_versao, termos_aceite_em,
                                sinal_idade, idade_aferida_por, idade_aferida_em)
    values (v_uid, criar_conta.perfil, btrim(criar_conta.nome),
            v_email, criar_conta.nascimento,
            btrim(criar_conta.termos_versao), privado.agora(),
            criar_conta.sinal_idade, v_aferida_por, v_aferida_em)
    returning * into v_linha;
  exception
    when unique_violation then
      perform public.erro(409, 'conta_existente', 'email_em_uso');
  end;

  return public.conta_em_json(v_linha);
end $$;
comment on function public.criar_conta(public.perfil_conta, text, text, date, text, text) is
  'Cria a conta do produto depois que o código do e-mail foi confirmado. Perfil fixo (RN25), maioridade verificada em horário de Brasília (RN20), aceite registrado, o nome passa pelo filtro da diretriz 1.2 e, se o app enviar sinal_idade (dezoito_ou_mais, recusou, indisponivel), grava a faixa, o método e o instante da aferição (ECA Digital, cartão LQlwDaYZ) — nada disso volta na resposta. O telefone não é pedido desde a 0.2.123: o parâmetro continua na assinatura por causa do app já instalado e é ignorado, sem conferir nem gravar.';
revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) from public, anon;
grant  execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) to authenticated;

-- funções que não existiam
do $novas$
declare r record;
begin
  for r in select p.oid::regprocedure as assinatura from pg_proc p
            where (p.pronamespace::regnamespace::text || '.' || p.proname) in ('privado.acionar_sincronizacao_documento_casa', 'privado.documento_em_mascara', 'privado.limpar_casas_pf_sem_membros', 'privado.limpar_documentos_conta_anonimizada', 'privado.marcar_casas_pf_orfas_anteriores', 'privado.normalizar_documento', 'privado.reindexar_documentos_estabelecimento', 'privado.resolver_login_por_documento', 'privado.sincronizar_documentos_da_casa', 'public.informar_documento', 'public.solicitar_upload_midia_v2')
  loop
    execute 'drop function ' || r.assinatura;
  end loop;
end $novas$;

drop table privado.identificador_documento;
drop table privado.documento_reindexamento;
delete from privado.recurso_versao_minima where recurso = 'documento_profissional_obrigatorio';
delete from privado.recurso where chave = 'documento_profissional_obrigatorio';
alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso
  check (recurso in ('foto_de_perfil', 'chamada_direta', 'perfil_rico', 'checkin_por_codigo', 'busca_profissionais'));
alter table privado.config_auth drop column cooldown_reenvio_otp_segundos;
alter table public.estabelecimento drop constraint estabelecimento_anonimizacao_coerente;
drop index public.idx_estabelecimento_pf_sem_membros;
alter table public.estabelecimento drop column sem_membros_em, drop column anonimizado_em;
alter table public.estabelecimento alter column documento set not null, alter column ponto set not null;
alter table public.estabelecimento drop constraint estabelecimento_documento_check;
alter table public.estabelecimento add constraint estabelecimento_documento_check
  check (documento ~ '^([0-9]{11}|[0-9]{14})$');

-- Se a 20261220180000 foi aplicada à parte, antes, ela fica.
do $sozinha$ begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261220180000'
                 and statements = array['aplicada pelo pacote da 20261220180000, sozinha']) then
    execute $corpo$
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
$corpo$;
    execute $comentario$
comment on function privado.excluir_conta(uuid) is
  'Exclui/anonimiza conta de usuário (RF25, direito de eliminação - LGPD art. 18, IV). Se contratante único membro, cancela turnos futuros, retira candidaturas pendentes, cancela vagas e sanitiza texto livre preservando turnos em andamento (LGPD art. 7º, V) e local de turnos verificados (LGPD art. 7º, VI). Conta sem nada a anonimizar (sem public.usuario, ou já anonimizada) também fecha o pedido de exclusão.';
$comentario$;
  end if;
end $sozinha$;

delete from supabase_migrations.schema_migrations where version in ('20261126120000','20261127041000','20261127050000','20261127051000','20261127060000','20261127070000','20261127071000','20261127072000','20261127100000','20261127110000','20261202140000','20261216120000','20261216153000','20261216170000','20261219230000','20261220180000','20261223050000','20261223060000')
   and statements = array['aplicada pelo pacote de 23/12/2026'];
do $confere$ begin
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
end $confere$;
commit;
