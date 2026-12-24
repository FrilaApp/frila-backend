-- APLICAR a parte 2-apagamento. Uma transação só; recusa, sem escrever nada, se o banco não estiver como no ensaio.
-- Gerado por scripts/gerar-pacote-entrada-documento.py; não edite à mão. Leia o ROTEIRO.md antes.
-- MARCA as casas com CPF sem ninguém: 15 dias depois, a rotina diária apaga os dados delas SEM VOLTA.
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261224000001);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$ begin
  if coalesce(current_setting('frila.apagamento_liberado', true), '') <> 'sim' then
    raise exception 'recusado: o apagamento não faz parte deste pacote (ver ROTEIRO.md)';
  end if;
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000')) <> 6 then
    raise exception 'recusado (antes): o histórico não tem 6 das 6 migrações da parte 1-entrada';
  end if;
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261223050000','20261223060000')) <> 0 then
    raise exception 'recusado (antes): o histórico não tem 0 das 2 migrações da parte 2-apagamento';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'excluir_conta') <> '8ed71b7dc02355d66aade43a21e53c67' then
    raise exception 'recusado (antes): privado.excluir_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_casas_pf_sem_membros') <> 'ausente' then
    raise exception 'recusado (antes): privado.limpar_casas_pf_sem_membros não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_contas_anonimizadas') <> '4badbaf62ac5a259f82474e3a302c073' then
    raise exception 'recusado (antes): privado.limpar_contas_anonimizadas não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'marcar_casas_pf_orfas_anteriores') <> 'ausente' then
    raise exception 'recusado (antes): privado.marcar_casas_pf_orfas_anteriores não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'sincronizar_documentos_da_casa') <> '225fb515e1b31c5ec2004165c29f21f9' then
    raise exception 'recusado (antes): privado.sincronizar_documentos_da_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'aceitar_convite_membro') <> '35dafaf2f51818a78b1d7430840c1086' then
    raise exception 'recusado (antes): public.aceitar_convite_membro não está como esperado';
  end if;
end $guarda$;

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
  ('20261223050000', 'exclusao_dados_casa_pf', array['aplicada pelo pacote da entrada com documento']),
  ('20261223060000', 'marcar_casas_pf_orfas_anteriores', array['aplicada pelo pacote da entrada com documento']);

do $confere$ begin
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261223050000','20261223060000')) <> 2 then
    raise exception 'recusado (depois): o histórico não tem 2 das 2 migrações da parte 2-apagamento';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'excluir_conta') <> 'fbe714710aeddfe726a462bf4e409d8b' then
    raise exception 'recusado (depois): privado.excluir_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_casas_pf_sem_membros') <> 'd67154a910c4079d9590403dd516653b' then
    raise exception 'recusado (depois): privado.limpar_casas_pf_sem_membros não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_contas_anonimizadas') <> 'd6de948a18ae33fb1a5d191228bd1235' then
    raise exception 'recusado (depois): privado.limpar_contas_anonimizadas não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'marcar_casas_pf_orfas_anteriores') <> '4aeae8ae19b56d63b252874efd087bb4' then
    raise exception 'recusado (depois): privado.marcar_casas_pf_orfas_anteriores não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'sincronizar_documentos_da_casa') <> '5c242cde30bf017d47f11b6b80eafd2c' then
    raise exception 'recusado (depois): privado.sincronizar_documentos_da_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'aceitar_convite_membro') <> '57e37dc1592bbaf6ebf543e34e786846' then
    raise exception 'recusado (depois): public.aceitar_convite_membro não está como esperado';
  end if;
end $confere$;
commit;
