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
