-- APLICAR o pacote. Uma transação só; recusa, sem escrever nada, se o banco não estiver como no ensaio.
-- Gerado por scripts/gerar-pacote-entrada-documento.py; não edite à mão. Leia o ROTEIRO.md antes.
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261224000001);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$
declare caminho text := current_setting('search_path');
begin
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000','20261225140000','20261225150000')) <> 0 then
    raise exception 'recusado (antes): o histórico não tem 0 das 8 migrações deste pacote';
  end if;
  if exists (select 1 from vault.secrets where name in ('documento_pepper', 'documento_pepper_desligada')) then
    raise exception 'recusado (antes): já há chave da entrada por documento no cofre; pare e apure de onde veio';
  end if;
  if exists (select 1 from vault.secrets where name in ('storage_url', 'storage_jwt_secret')) then
    raise exception 'recusado (antes): há chave de envio de documento no cofre; pare e apure de onde veio';
  end if;
  if exists (select 1 from privado.verificacao_identidade) then
    raise exception 'recusado (antes): há pedido de verificação de identidade; pare e apure de onde veio';
  end if;
  if exists (select 1 from pg_attribute where attrelid = 'privado.config_auth'::regclass
              and attname = 'cooldown_reenvio_otp_segundos' and not attisdropped) then
    raise exception 'recusado (antes): a coluna privado.config_auth.cooldown_reenvio_otp_segundos já existe';
  end if;
  if exists (select 1 from privado.recurso where chave = 'documento_profissional_obrigatorio')
     or exists (select 1 from privado.recurso_versao_minima where recurso = 'documento_profissional_obrigatorio') then
    raise exception 'recusado (antes): o recurso documento_profissional_obrigatorio já existe';
  end if;
  perform set_config('search_path', '', true);
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'acionar_sincronizacao_documento_casa') <> 'ausente' then
    raise exception 'recusado (antes): privado.acionar_sincronizacao_documento_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'conta_do_documento') <> 'ausente' then
    raise exception 'recusado (antes): privado.conta_do_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_em_mascara') <> 'ausente' then
    raise exception 'recusado (antes): privado.documento_em_mascara não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_valido') <> '7282c2be7c5327dbe901d1b4e815bce8' then
    raise exception 'recusado (antes): privado.documento_valido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'exigir_resposta_inteira') <> 'ausente' then
    raise exception 'recusado (antes): privado.exigir_resposta_inteira não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limite_de_documento_excedido') <> 'ausente' then
    raise exception 'recusado (antes): privado.limite_de_documento_excedido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limpar_documentos_conta_anonimizada') <> 'ausente' then
    raise exception 'recusado (antes): privado.limpar_documentos_conta_anonimizada não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'meus_dados') <> '3be23a6c1f2616d207f5ae9aa9c7805f' then
    raise exception 'recusado (antes): privado.meus_dados não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'normalizar_documento') <> 'ausente' then
    raise exception 'recusado (antes): privado.normalizar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'recusar_sem_desfazer') <> 'ausente' then
    raise exception 'recusado (antes): privado.recusar_sem_desfazer não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'rede_da_requisicao') <> 'ausente' then
    raise exception 'recusado (antes): privado.rede_da_requisicao não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reindexar_documentos_estabelecimento') <> 'ausente' then
    raise exception 'recusado (antes): privado.reindexar_documentos_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reservar_reenvio_desafio') <> '84c75e70a294c4d52008d335e41be7cb' then
    raise exception 'recusado (antes): privado.reservar_reenvio_desafio não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'resolver_login_por_documento') <> 'ausente' then
    raise exception 'recusado (antes): privado.resolver_login_por_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'retirar_documento_da_conta') <> 'ausente' then
    raise exception 'recusado (antes): privado.retirar_documento_da_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'sincronizar_documentos_da_casa') <> 'ausente' then
    raise exception 'recusado (antes): privado.sincronizar_documentos_da_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'cadastrar_estabelecimento') <> '4e81ac18af5c5e2b71c2371381ba8cbd' then
    raise exception 'recusado (antes): public.cadastrar_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'configuracao_do_app') <> '6d756ff4c2adc12a1171b9250532dd29' then
    raise exception 'recusado (antes): public.configuracao_do_app não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'conta_em_json') <> 'f739a8cafe27bdcfdb00e75c5ab8829f' then
    raise exception 'recusado (antes): public.conta_em_json não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'criar_conta') <> '14f177f36fc6aa529fdb4c2e08da65bc' then
    raise exception 'recusado (antes): public.criar_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'informar_documento') <> 'ausente' then
    raise exception 'recusado (antes): public.informar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'vaga_publica') <> '71561af3cdd64de50c37a4f5d4ecad47' then
    raise exception 'recusado (antes): public.vaga_publica não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'verificar_saude') <> '7d319cc5b5f98cc6a81afea5a448d793' then
    raise exception 'recusado (antes): privado.verificar_saude não está como esperado';
  end if;
  if (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'public.estabelecimento'::regclass and conname = 'estabelecimento_documento_check') <> 'da7527d8a95b856f16503b9178d44bae' then
    raise exception 'recusado (antes): public.estabelecimento.estabelecimento_documento_check não está como esperado';
  end if;
  if (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso') <> '99c5d8ebf3c46f8473349887ba834eeb' then
    raise exception 'recusado (antes): privado.recurso_versao_minima.recurso_versao_minima_recurso não está como esperado';
  end if;
  if (select coalesce((select md5(concat_ws(' | ', pg_get_userbyid(c.relowner), c.relrowsecurity, c.relforcerowsecurity,
      obj_description(c.oid, 'pg_class'), (select string_agg(a, ',' order by a) from unnest(c.relacl::text[]) a),
      (select string_agg(concat_ws(':', t.attname, format_type(t.atttypid, t.atttypmod), t.attnotnull, t.attidentity, t.attgenerated,
              pg_get_expr(d.adbin, d.adrelid), col_description(c.oid, t.attnum), (select string_agg(a, ',' order by a) from unnest(t.attacl::text[]) a)), ';' order by t.attname)
         from pg_attribute t left join pg_attrdef d on d.adrelid = t.attrelid and d.adnum = t.attnum
        where t.attrelid = c.oid and t.attnum > 0 and not t.attisdropped),
      (select string_agg(conname || ' ' || pg_get_constraintdef(oid), ';' order by conname) from pg_constraint where conrelid = c.oid),
      (select string_agg(pg_get_indexdef(indexrelid), ';' order by pg_get_indexdef(indexrelid)) from pg_index where indrelid = c.oid),
      (select string_agg(pg_get_triggerdef(oid), ';' order by tgname) from pg_trigger where tgrelid = c.oid and not tgisinternal),
      (select string_agg(concat_ws(':', polname, polcmd, pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid), polroles::regrole[]), ';' order by polname)
         from pg_policy where polrelid = c.oid)))
    from pg_class c where c.oid = to_regclass('privado.identificador_documento')), 'ausente')) <> 'ausente' then
    raise exception 'recusado (antes): privado.identificador_documento não está como esperado';
  end if;
  if (select coalesce((select md5(concat_ws(' | ', pg_get_userbyid(c.relowner), c.relrowsecurity, c.relforcerowsecurity,
      obj_description(c.oid, 'pg_class'), (select string_agg(a, ',' order by a) from unnest(c.relacl::text[]) a),
      (select string_agg(concat_ws(':', t.attname, format_type(t.atttypid, t.atttypmod), t.attnotnull, t.attidentity, t.attgenerated,
              pg_get_expr(d.adbin, d.adrelid), col_description(c.oid, t.attnum), (select string_agg(a, ',' order by a) from unnest(t.attacl::text[]) a)), ';' order by t.attname)
         from pg_attribute t left join pg_attrdef d on d.adrelid = t.attrelid and d.adnum = t.attnum
        where t.attrelid = c.oid and t.attnum > 0 and not t.attisdropped),
      (select string_agg(conname || ' ' || pg_get_constraintdef(oid), ';' order by conname) from pg_constraint where conrelid = c.oid),
      (select string_agg(pg_get_indexdef(indexrelid), ';' order by pg_get_indexdef(indexrelid)) from pg_index where indrelid = c.oid),
      (select string_agg(pg_get_triggerdef(oid), ';' order by tgname) from pg_trigger where tgrelid = c.oid and not tgisinternal),
      (select string_agg(concat_ws(':', polname, polcmd, pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid), polroles::regrole[]), ';' order by polname)
         from pg_policy where polrelid = c.oid)))
    from pg_class c where c.oid = to_regclass('privado.documento_reindexamento')), 'ausente')) <> 'ausente' then
    raise exception 'recusado (antes): privado.documento_reindexamento não está como esperado';
  end if;
  perform set_config('search_path', caminho, true);
end $guarda$;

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

-- ═══ supabase/migrations/20261224280000_documento_limite_e_retirada.sql (byte a byte) ═══
-- Documento da conta (CPF ou CNPJ): limite de tentativas ao informar e operações do suporte.
--
-- 1. informar_documento e criar_conta com documento passam a contar as tentativas: 5 por hora por conta e 200 por hora por
--    rede. Acima disso, 429 limite_excedido. Repetir o documento que a conta já tem não conta.
-- 2. A recusa documento_ja_em_uso passa a responder por response.status, sem exceção, para a contagem não ser desfeita
--    junto (o mesmo motivo de validar_codigo_checkin, 20261111201000). O app recebe o mesmo status e o mesmo corpo. Em
--    criar_conta, o documento só é comparado depois de a conta poder ser gravada.
-- 3. O suporte passa a poder retirar o documento de uma conta, a pedido da pessoa, para corrigir ou por contestação. A
--    pessoa continua entrando com o e-mail e pode informar o documento de novo.
--
-- Por que 200 por rede: uma equipe inteira pode informar o documento na mesma rede, no mesmo dia. A escala de evento vai a
-- 100 posições, e 200 dá duas tentativas a cada pessoa. Quem passar disso recebe o 429, continua entrando com o e-mail e
-- pode se cadastrar sem documento; na hora seguinte, informa.
--
-- Nada é apagado por esta migração, e nenhum recurso é ligado.

select set_config('lock_timeout', '2s', true);

create function privado.recusar_sem_desfazer(p_status integer, p_codigo text)
returns jsonb language plpgsql set search_path = '' as $$
begin
  perform set_config('response.status', p_status::text, true);
  return jsonb_build_object('code', p_codigo, 'message', p_codigo, 'details', null, 'hint', null);
end $$;
comment on function privado.recusar_sem_desfazer(integer, text) is
  'Recusa com o envelope de public.erro, por response.status e sem exceção: o que a operação gravou antes dela fica.';
revoke all on function privado.recusar_sem_desfazer(integer, text) from public, anon, authenticated;
grant execute on function privado.recusar_sem_desfazer(integer, text) to service_role;

create function privado.exigir_resposta_inteira()
returns void language plpgsql set search_path = '' as $$
begin
  if (strpos(current_query(), 'pgrst_') > 0 and current_query() ~* '\mwhere\M')
     or coalesce(current_setting('request.path', true), '') !~ '^((/rest/v1)?/rpc/(informar_documento|criar_conta))?$' then
    perform public.erro(422, 'campo_invalido', 'filtro');
  end if;
end $$;
comment on function privado.exigir_resposta_inteira() is
  'A operação responde sempre inteira e só pela sua rota. Fora da API (sem rota), vale igual.';
revoke all on function privado.exigir_resposta_inteira() from public, anon, authenticated;
grant execute on function privado.exigir_resposta_inteira() to service_role;

create function privado.rede_da_requisicao(p_uid uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_cabecalhos text := nullif(current_setting('request.headers', true), '');
  v_ip         text;
  v_motivo     text;
  v_inet       inet;
begin
  if v_cabecalhos is null then return null; end if;
  if strpos(v_cabecalhos, 'x-frila-ip-') > 0 then
    -- Pela web, só vale o endereço assinado. Sem assinatura válida, o endereço é o do servidor da web, de todo mundo.
    select a.p_ip, a.p_motivo into v_ip, v_motivo from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a;
    if v_motivo is not null then return null; end if;
  else
    v_ip := v_cabecalhos::json ->> 'cf-connecting-ip';
  end if;
  if v_ip is null or not pg_input_is_valid(v_ip, 'inet') then return null; end if;
  v_inet := v_ip::inet;
  if family(v_inet) = 6 then
    if v_inet << '::ffff:0.0.0.0/96'::inet then
      return host('0.0.0.0'::inet + (v_inet - '::ffff:0.0.0.0'::inet));
    end if;
    return network(set_masklen(v_inet, 64))::text;  -- a mesma casa ou aparelho troca de endereço dentro do /64
  end if;
  return host(v_inet);
end $$;
comment on function privado.rede_da_requisicao(uuid) is
  'A rede de quem chama: o IPv4, ou o /64 do IPv6. Na web, só o endereço assinado pelo servidor dela. Nulo quando não dá para saber.';
revoke all on function privado.rede_da_requisicao(uuid) from public, anon, authenticated;
grant execute on function privado.rede_da_requisicao(uuid) to service_role;

create function privado.limite_de_documento_excedido(p_uid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_rede text := privado.rede_da_requisicao(p_uid);
begin
  if not privado.consumir_rate_limit_auth('documento:conta:' || p_uid::text, 5, 3600) then
    return true;
  end if;
  return v_rede is not null
     and not privado.consumir_rate_limit_auth(
           'documento:rede:' || encode(sha256(convert_to(v_rede, 'UTF8')), 'hex'), 200, 3600);
end $$;
comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede. Sem rede conhecida, conta só por conta. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
revoke all on function privado.limite_de_documento_excedido(uuid) from public, anon, authenticated;
grant execute on function privado.limite_de_documento_excedido(uuid) to service_role;

-- contrato: corpo-sem-mudanca-de-superficie public.informar_documento 0.2.138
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
  perform privado.exigir_resposta_inteira();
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

  if privado.limite_de_documento_excedido(v_uid) then perform public.erro(429, 'limite_excedido'); end if;

  begin
    insert into privado.identificador_documento(usuario_id, origem, perfil, documento_hmac, documento_mascarado)
    values (v_uid, 'conta', v_linha.perfil, v_hmac, privado.documento_em_mascara(v_documento))
    on conflict (usuario_id) where origem = 'conta' do nothing;
    get diagnostics v_inserida = row_count;
  exception when unique_violation then
    return privado.recusar_sem_desfazer(409, 'documento_ja_em_uso');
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

-- criar_conta: a troca é feita sobre a definição em vigor, porque outra migração (20261224190000) também mexe num trecho dela.
-- Para se algum trecho não estiver lá exatamente uma vez. A conta e o documento passam a ser gravados num bloco só: com o
-- documento já em uso, a conta sai junto e a contagem fica.
do $troca$
declare
  v_funcao constant regprocedure := 'public.criar_conta(public.perfil_conta,text,text,date,text,text,text,text,text)'::regprocedure;
  v_def text := pg_get_functiondef(v_funcao);
  v_par text[];
begin
  foreach v_par slice 1 in array array[
    [E'  begin\n    insert into public.usuario (',
     $novo$  if v_hmac is not null then
    perform privado.exigir_resposta_inteira();
    if privado.limite_de_documento_excedido(v_uid) then perform public.erro(429, 'limite_excedido'); end if;
  end if;
  begin
  begin
    insert into public.usuario ($novo$],
    [E'      perform public.erro(409, ''documento_ja_em_uso'');\n    end;\n  end if;\n',
     $novo$      raise exception using errcode = 'FRDUP', message = 'documento_ja_em_uso';
    end;
  end if;
  exception when sqlstate 'FRDUP' then
    return privado.recusar_sem_desfazer(409, 'documento_ja_em_uso');
  end;
$novo$]]
  loop
    if (length(v_def) - length(replace(v_def, v_par[1], ''))) <> length(v_par[1]) then
      raise exception 'public.criar_conta mudou: não achei uma vez só %', v_par[1];
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
end $troca$;

-- ── Operações do suporte (supabase/operacao/documento-da-conta.md) ───────────

create function privado.conta_do_documento(p_documento text, p_perfil public.perfil_conta)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare
  v_documento text := privado.normalizar_documento(p_documento);
begin
  if not coalesce(privado.documento_valido(v_documento), false) then
    raise exception 'documento_invalido' using errcode = '22023';
  end if;
  return (select d.usuario_id from privado.identificador_documento d
           where d.documento_hmac = privado.documento_hmac(v_documento) and d.perfil = p_perfil and d.origem = 'conta');
end $$;
comment on function privado.conta_do_documento(text, public.perfil_conta) is
  'Suporte: a conta desse tipo que informou o documento, ou nulo. Só para documento contestado. Não devolve nem grava o número.';
revoke all on function privado.conta_do_documento(text, public.perfil_conta) from public, anon, authenticated;
grant execute on function privado.conta_do_documento(text, public.perfil_conta) to service_role;

create function privado.retirar_documento_da_conta(p_usuario uuid, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_agora constant timestamptz := privado.agora();
  v_hmac  bytea;
  v_casa  boolean;
  v_audit uuid;
begin
  if p_usuario is null then perform public.erro(422, 'campo_obrigatorio', 'usuario_id'); end if;
  if p_motivo is null or p_motivo not in ('pedido_do_titular', 'correcao', 'contestado') then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  perform privado.operacao_exigir_operador(p_operador, p_usuario);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;

  -- A mesma trava de informar_documento.
  perform 1 from public.usuario u where u.id = p_usuario for update;
  if not found then perform public.erro(404, 'nao_encontrado', 'usuario_id'); end if;

  delete from privado.identificador_documento where usuario_id = p_usuario and origem = 'conta' returning documento_hmac into v_hmac;
  if v_hmac is null then perform public.erro(404, 'nao_encontrado', 'documento'); end if;
  v_casa := exists (select 1 from privado.identificador_documento d
                     where d.usuario_id = p_usuario and d.origem = 'estabelecimento' and d.documento_hmac = v_hmac);

  -- Sem apontar a pessoa atendida em usuario_id: quem é apontado lê a ocorrência.
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', p_operador, 'Retirada do documento da conta ' || p_usuario || ': ' || p_motivo, v_agora, v_agora,
          'Documento retirado pela Equipe Frila via procedimento operacional.')
  returning id into v_audit;

  return jsonb_build_object('conta', p_usuario, 'motivo', p_motivo, 'retirado_em', v_agora, 'auditoria_id', v_audit)
    || case when v_casa then jsonb_build_object('aviso',
         'A casa desta pessoa usa o mesmo documento: ela continua podendo entrar com ele. O documento da casa segue o procedimento do estabelecimento.')
       else '{}'::jsonb end;
end $$;
comment on function privado.retirar_documento_da_conta(uuid, text, uuid) is
  'Suporte: tira o código e a máscara do documento da conta (motivo pedido_do_titular, correcao ou contestado). Exige operador da Equipe Frila e grava a ocorrência, sem o número. A pessoa segue entrando com o e-mail e pode informar de novo. Não toca o documento da casa, e avisa quando ele é o mesmo.';
revoke all on function privado.retirar_documento_da_conta(uuid, text, uuid) from public, anon, authenticated;
grant execute on function privado.retirar_documento_da_conta(uuid, text, uuid) to service_role;

-- ═══ supabase/migrations/20261225140000_contagem_do_documento_sem_rede.sql (byte a byte) ═══
-- A contagem de tentativas ao informar o documento vale também quando a rede não é conhecida.
--
-- Volta: supabase/operacao/voltar-contagem-do-documento-sem-rede.sql.

select set_config('lock_timeout', '2s', true);

create or replace function privado.rede_da_requisicao(p_uid uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_cabecalhos text := nullif(current_setting('request.headers', true), '');
  v_ip         text;
  v_inet       inet;
begin
  if v_cabecalhos is null then return null; end if;
  if strpos(v_cabecalhos, 'x-frila-ip-') > 0 then
    -- Pela web, o endereço assinado; sem assinatura que valha, a avaliação já devolve o da conexão.
    select a.p_ip into v_ip from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a;
  else
    v_ip := v_cabecalhos::json ->> 'cf-connecting-ip';
  end if;
  if v_ip is null or not pg_input_is_valid(v_ip, 'inet') then return null; end if;
  v_inet := v_ip::inet;
  if family(v_inet) = 6 then
    if v_inet << '::ffff:0.0.0.0/96'::inet then
      return host('0.0.0.0'::inet + (v_inet - '::ffff:0.0.0.0'::inet));
    end if;
    return network(set_masklen(v_inet, 64))::text;  -- a mesma casa ou aparelho troca de endereço dentro do /64
  end if;
  return host(v_inet);
end $$;
comment on function privado.rede_da_requisicao(uuid) is
  'A rede de quem chama: o IPv4, ou o /64 do IPv6. Na web, o endereço assinado pelo servidor dela; sem assinatura que valha, o da conexão. Nulo quando não dá para saber.';
revoke all on function privado.rede_da_requisicao(uuid) from public, anon, authenticated;
grant execute on function privado.rede_da_requisicao(uuid) to service_role;

create or replace function privado.limite_de_documento_excedido(p_uid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_cabecalhos jsonb := nullif(current_setting('request.headers', true), '')::jsonb;
  v_rede       text;
  v_chave      text;
  v_assinada   boolean;
begin
  if not privado.consumir_rate_limit_auth('documento:conta:' || p_uid::text, 5, 3600) then
    return true;
  end if;
  v_rede := privado.rede_da_requisicao(p_uid);
  v_chave := 'documento:rede:' || coalesce(encode(sha256(convert_to(v_rede, 'UTF8')), 'hex'), 'desconhecida');
  if v_rede is null then
    -- O endereço da conexão veio e não se lê: recusa.
    if v_cabecalhos ? 'cf-connecting-ip' then return true; end if;
    -- Não veio: conta à parte, não recusa, e avisa uma vez por hora.
    perform privado.consumir_rate_limit_auth(v_chave, 200, 3600);
    if privado.consumir_rate_limit_auth('documento:aviso:rede-nao-conhecida', 1, 3600) then
      perform privado.registrar_falha_execucao('limite_documento', 'rede_nao_conhecida');
    end if;
    return false;
  end if;
  if not privado.consumir_rate_limit_auth(v_chave, 200, 3600) then
    return true;
  end if;
  -- Aos 100 numa conexão sem assinatura que valha, um aviso por hora, sem endereço nem conta.
  if v_cabecalhos ? 'x-frila-ip-assinatura' then
    select a.p_motivo is null into v_assinada from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a;
  end if;
  if v_assinada is not true then
    if (select r.contagem from privado.rate_limit_auth r where r.chave = v_chave order by r.janela desc limit 1) >= 100 then
      if privado.consumir_rate_limit_auth('documento:aviso:contagem-na-metade', 1, 3600) then
        perform privado.registrar_falha_execucao('limite_documento', 'contagem_na_metade');
      end if;
    end if;
  end if;
  return false;
end $$;
comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede; a contagem vale também quando a rede não é conhecida. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
revoke all on function privado.limite_de_documento_excedido(uuid) from public, anon, authenticated;
grant execute on function privado.limite_de_documento_excedido(uuid) to service_role;

-- ═══ supabase/migrations/20261225150000_alerta_do_limite_de_documento.sql (byte a byte) ═══
-- Alerta próprio para o limite de tentativas ao informar o documento.
--
-- Volta: supabase/operacao/voltar-alerta-do-limite-de-documento.sql.

select set_config('lock_timeout', '2s', true);

create or replace function privado.limite_de_documento_excedido(p_uid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_cabecalhos jsonb := nullif(current_setting('request.headers', true), '')::jsonb;
  v_rede       text;
  v_chave      text;
  v_assinada   boolean;
  v_aviso      text := 'contagem_na_metade';
begin
  if not privado.consumir_rate_limit_auth('documento:conta:' || p_uid::text, 5, 3600) then
    return true;
  end if;
  v_rede := privado.rede_da_requisicao(p_uid);
  v_chave := 'documento:rede:' || coalesce(encode(sha256(convert_to(v_rede, 'UTF8')), 'hex'), 'desconhecida');
  if v_rede is null then
    -- O endereço da conexão veio e não se lê: recusa.
    if v_cabecalhos ? 'cf-connecting-ip' then return true; end if;
    -- Não veio: conta à parte, não recusa, e avisa uma vez por hora.
    perform privado.consumir_rate_limit_auth(v_chave, 200, 3600);
    if privado.consumir_rate_limit_auth('documento:aviso:rede-nao-conhecida', 1, 3600) then
      perform privado.registrar_falha_execucao('limite_documento', 'rede_nao_conhecida');
    end if;
    return false;
  end if;
  if not privado.consumir_rate_limit_auth(v_chave, 200, 3600) then
    return true;
  end if;
  -- Aos 100 numa conexão sem assinatura que valha, um aviso por hora, sem endereço nem conta. O da web tem a vez dele,
  -- separada da das outras conexões: web é a assinatura presente que não vale, ou a rede abaixo.
  if v_cabecalhos ? 'x-frila-ip-assinatura' then
    select a.p_motivo is null into v_assinada from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a;
    v_aviso := 'contagem_na_metade_web';
  end if;
  -- A rede de saída dos Workers da Cloudflare também conta como web, para o aviso. A contagem e o teto não mudam.
  if v_rede = '2a06:98c0:3600::/64' then
    v_aviso := 'contagem_na_metade_web';
  end if;
  if v_assinada is not true then
    if (select r.contagem from privado.rate_limit_auth r where r.chave = v_chave order by r.janela desc limit 1) >= 100 then
      if privado.consumir_rate_limit_auth('documento:aviso:' || v_aviso, 1, 3600) then
        perform privado.registrar_falha_execucao('limite_documento', v_aviso);
      end if;
    end if;
  end if;
  return false;
end $$;
comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede; a contagem vale também quando a rede não é conhecida. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
revoke all on function privado.limite_de_documento_excedido(uuid) from public, anon, authenticated;
grant execute on function privado.limite_de_documento_excedido(uuid) to service_role;

do $vigia$
declare
  c_antes constant text := $antes$    from privado.falha_execucao
   where criada_em > v_agora - interval '15 minutes';
  if v_falhas_exec > 0 then
    if privado.emitir_alerta('falha_execucao_edge_function', v_falhas_exec) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
$antes$;
  c_novo  constant text := $novo$    from privado.falha_execucao
   where criada_em > v_agora - interval '15 minutes' and origem <> 'limite_documento';
  if v_falhas_exec > 0 then
    if privado.emitir_alerta('falha_execucao_edge_function', v_falhas_exec) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- Alerta próprio para o limite de tentativas ao informar o documento: um por código, sem disputar a vez de outra falha.
  declare v_limite record;
  begin
    for v_limite in
      select f.codigo, count(*) as total from privado.falha_execucao f
       where f.origem = 'limite_documento' and f.criada_em > v_agora - interval '15 minutes'
       group by f.codigo
    loop
      if privado.emitir_alerta(left('limite_documento_' || v_limite.codigo, 60), v_limite.total) then
        v_alertas := v_alertas + 1;
      end if;
    end loop;
  end;
$novo$;
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'verificar_saude mudou: confira o item das falhas de execução';
  end if;
  execute replace(v_def, c_antes, c_novo);
end $vigia$;

-- ═══ histórico ═══
insert into supabase_migrations.schema_migrations (version, name, statements) values
  ('20261127041000', 'reenvio_otp_cooldown_30s', array['aplicada pelo pacote da entrada com documento']),
  ('20261127051000', 'configuracao_do_app_reenviar_otp_em_segundos', array['aplicada pelo pacote da entrada com documento']),
  ('20261216120000', 'cnpj_alfanumerico', array['aplicada pelo pacote da entrada com documento']),
  ('20261216153000', 'documento_da_conta', array['aplicada pelo pacote da entrada com documento']),
  ('20261216170000', 'resolver_login_documento', array['aplicada pelo pacote da entrada com documento']),
  ('20261224280000', 'documento_limite_e_retirada', array['aplicada pelo pacote da entrada com documento']),
  ('20261225140000', 'contagem_do_documento_sem_rede', array['aplicada pelo pacote da entrada com documento']),
  ('20261225150000', 'alerta_do_limite_de_documento', array['aplicada pelo pacote da entrada com documento']);

do $confere$
declare caminho text := current_setting('search_path');
begin
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000','20261225140000','20261225150000')) <> 8 then
    raise exception 'recusado (depois): o histórico não tem 8 das 8 migrações deste pacote';
  end if;
  perform set_config('search_path', '', true);
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'acionar_sincronizacao_documento_casa') <> 'b0340f3a4128c00839bb76509f07ebd2' then
    raise exception 'recusado (depois): privado.acionar_sincronizacao_documento_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'conta_do_documento') <> 'b35dd460f1a97d1769d2c6e2d671a509' then
    raise exception 'recusado (depois): privado.conta_do_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_em_mascara') <> '02c38bd45eb2a0c13e58934c59ce5cae' then
    raise exception 'recusado (depois): privado.documento_em_mascara não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_valido') <> 'c8d8d274bc9248bc33558e83c8fd3f2a' then
    raise exception 'recusado (depois): privado.documento_valido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'exigir_resposta_inteira') <> '390582ad6dad39f95e96e7fdd4476ca2' then
    raise exception 'recusado (depois): privado.exigir_resposta_inteira não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limite_de_documento_excedido') <> '54c0321c541dd16e91f2d0ced5abecf1' then
    raise exception 'recusado (depois): privado.limite_de_documento_excedido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limpar_documentos_conta_anonimizada') <> '2195b9461784c0718caf75d7c5dad2e3' then
    raise exception 'recusado (depois): privado.limpar_documentos_conta_anonimizada não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'meus_dados') <> 'c9ff261e951e1ae9424bf2badea16772' then
    raise exception 'recusado (depois): privado.meus_dados não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'normalizar_documento') <> 'acb9e5a7f4350b8e99af31b5724de79b' then
    raise exception 'recusado (depois): privado.normalizar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'recusar_sem_desfazer') <> '6f13a23408f3e4f881b150c741c1e4e8' then
    raise exception 'recusado (depois): privado.recusar_sem_desfazer não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'rede_da_requisicao') <> 'e971404a2c2b339dcde81bd36775db5b' then
    raise exception 'recusado (depois): privado.rede_da_requisicao não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reindexar_documentos_estabelecimento') <> '99f2b0e8521941dd99e7b9d78c3ba848' then
    raise exception 'recusado (depois): privado.reindexar_documentos_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reservar_reenvio_desafio') <> 'd0f7d913dc44d6ef5a54a74a2c28e760' then
    raise exception 'recusado (depois): privado.reservar_reenvio_desafio não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'resolver_login_por_documento') <> '4057d8b21f8503fd9f792bac99d68f5f' then
    raise exception 'recusado (depois): privado.resolver_login_por_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'retirar_documento_da_conta') <> 'e044d54068c316d054a92476e054a00a' then
    raise exception 'recusado (depois): privado.retirar_documento_da_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'sincronizar_documentos_da_casa') <> '43d658ef1e9a0b68ae82afbb939911d5' then
    raise exception 'recusado (depois): privado.sincronizar_documentos_da_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'cadastrar_estabelecimento') <> '0ecfcff2f47895707b5400c6874297a2' then
    raise exception 'recusado (depois): public.cadastrar_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'configuracao_do_app') <> 'd658521873ed97e9a1f70e104dd5dec7' then
    raise exception 'recusado (depois): public.configuracao_do_app não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'conta_em_json') <> '42e02352a21be0f027ac7b68ba3bfeba' then
    raise exception 'recusado (depois): public.conta_em_json não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'criar_conta') <> '11b506e6e437b8e6f91beae0ad803688' then
    raise exception 'recusado (depois): public.criar_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'informar_documento') <> 'fca4a69e8d732e12fa2c451f5f155eb9' then
    raise exception 'recusado (depois): public.informar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'vaga_publica') <> '54d0d2ef980d72e126ad7921eb9d15fb' then
    raise exception 'recusado (depois): public.vaga_publica não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'verificar_saude') <> '860a50e41d21fcda7514d11c55321137' then
    raise exception 'recusado (depois): privado.verificar_saude não está como esperado';
  end if;
  if (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'public.estabelecimento'::regclass and conname = 'estabelecimento_documento_check') <> '77940defdbbb8cb13e05c98bb7aec465' then
    raise exception 'recusado (depois): public.estabelecimento.estabelecimento_documento_check não está como esperado';
  end if;
  if (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso') <> 'fb0963b4d1723243ef2416d0fce251f0' then
    raise exception 'recusado (depois): privado.recurso_versao_minima.recurso_versao_minima_recurso não está como esperado';
  end if;
  if (select coalesce((select md5(concat_ws(' | ', pg_get_userbyid(c.relowner), c.relrowsecurity, c.relforcerowsecurity,
      obj_description(c.oid, 'pg_class'), (select string_agg(a, ',' order by a) from unnest(c.relacl::text[]) a),
      (select string_agg(concat_ws(':', t.attname, format_type(t.atttypid, t.atttypmod), t.attnotnull, t.attidentity, t.attgenerated,
              pg_get_expr(d.adbin, d.adrelid), col_description(c.oid, t.attnum), (select string_agg(a, ',' order by a) from unnest(t.attacl::text[]) a)), ';' order by t.attname)
         from pg_attribute t left join pg_attrdef d on d.adrelid = t.attrelid and d.adnum = t.attnum
        where t.attrelid = c.oid and t.attnum > 0 and not t.attisdropped),
      (select string_agg(conname || ' ' || pg_get_constraintdef(oid), ';' order by conname) from pg_constraint where conrelid = c.oid),
      (select string_agg(pg_get_indexdef(indexrelid), ';' order by pg_get_indexdef(indexrelid)) from pg_index where indrelid = c.oid),
      (select string_agg(pg_get_triggerdef(oid), ';' order by tgname) from pg_trigger where tgrelid = c.oid and not tgisinternal),
      (select string_agg(concat_ws(':', polname, polcmd, pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid), polroles::regrole[]), ';' order by polname)
         from pg_policy where polrelid = c.oid)))
    from pg_class c where c.oid = to_regclass('privado.identificador_documento')), 'ausente')) <> '1f746c26b54ea4cf0b1f737771e775dc' then
    raise exception 'recusado (depois): privado.identificador_documento não está como esperado';
  end if;
  if (select coalesce((select md5(concat_ws(' | ', pg_get_userbyid(c.relowner), c.relrowsecurity, c.relforcerowsecurity,
      obj_description(c.oid, 'pg_class'), (select string_agg(a, ',' order by a) from unnest(c.relacl::text[]) a),
      (select string_agg(concat_ws(':', t.attname, format_type(t.atttypid, t.atttypmod), t.attnotnull, t.attidentity, t.attgenerated,
              pg_get_expr(d.adbin, d.adrelid), col_description(c.oid, t.attnum), (select string_agg(a, ',' order by a) from unnest(t.attacl::text[]) a)), ';' order by t.attname)
         from pg_attribute t left join pg_attrdef d on d.adrelid = t.attrelid and d.adnum = t.attnum
        where t.attrelid = c.oid and t.attnum > 0 and not t.attisdropped),
      (select string_agg(conname || ' ' || pg_get_constraintdef(oid), ';' order by conname) from pg_constraint where conrelid = c.oid),
      (select string_agg(pg_get_indexdef(indexrelid), ';' order by pg_get_indexdef(indexrelid)) from pg_index where indrelid = c.oid),
      (select string_agg(pg_get_triggerdef(oid), ';' order by tgname) from pg_trigger where tgrelid = c.oid and not tgisinternal),
      (select string_agg(concat_ws(':', polname, polcmd, pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid), polroles::regrole[]), ';' order by polname)
         from pg_policy where polrelid = c.oid)))
    from pg_class c where c.oid = to_regclass('privado.documento_reindexamento')), 'ausente')) <> '6770693ef557ea68ee6ae549a24e16df' then
    raise exception 'recusado (depois): privado.documento_reindexamento não está como esperado';
  end if;
  perform set_config('search_path', caminho, true);
end $confere$;
set local search_path = '';
set local TimeZone = 'UTC';
set local DateStyle = 'ISO, MDY';
set local IntervalStyle = 'postgres';
set local quote_all_identifiers = 'off';
set local standard_conforming_strings = 'on';
select 'RETRATO (guarde; a volta o exige): ' || (with esquema as (select oid, nspname, nspowner, nspacl from pg_namespace where nspname in ('public', 'privado')),
    de_extensao as (select classid, objid from pg_depend where deptype = 'e'),
    rel as (select c.* from pg_class c join esquema e on e.oid = c.relnamespace
             where not exists (select 1 from de_extensao x where x.classid = 'pg_class'::regclass and x.objid = c.oid)),
    fn as (select f.* from pg_proc f join esquema e on e.oid = f.pronamespace
            where not exists (select 1 from de_extensao x where x.classid = 'pg_proc'::regclass and x.objid = f.oid)),
    tipo as (select t.* from pg_type t join esquema e on e.oid = t.typnamespace
              where t.typtype in ('e', 'd', 'r') or (t.typtype = 'c' and t.typrelid in (select oid from rel where relkind = 'c'))),
    linha (grupo, t) as (
      select 'tabelas', concat_ws('|', r.oid::regclass, r.relkind, r.relpersistence, r.relrowsecurity, r.relforcerowsecurity, r.reloptions,
             case when r.relkind in ('v', 'm') then pg_get_viewdef(r.oid) end) from rel r where r.relkind not in ('i', 'I')
      union all
      select 'colunas', concat_ws('|', r.oid::regclass, a.attname, format_type(a.atttypid, a.atttypmod), a.attnotnull, a.attidentity, a.attgenerated,
             a.attcollation, pg_get_expr(d.adbin, d.adrelid))
        from rel r join pg_attribute a on a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped
        left join pg_attrdef d on d.adrelid = r.oid and d.adnum = a.attnum where r.relkind not in ('i', 'I')
      union all
      select 'sequencias', concat_ws('|', r.oid::regclass, q.seqstart, q.seqincrement, q.seqmin, q.seqmax, q.seqcache, q.seqcycle)
        from rel r join pg_sequence q on q.seqrelid = r.oid
      union all
      select 'restricoes', concat_ws('|', c.conrelid::regclass, c.contypid::regtype, c.conname, pg_get_constraintdef(c.oid), c.convalidated)
        from pg_constraint c join esquema e on e.oid = c.connamespace
      union all
      select 'indices', concat_ws('|', pg_get_indexdef(i.indexrelid), i.indisvalid) from pg_index i join rel r on r.oid = i.indrelid
      union all
      select 'gatilhos', concat_ws('|', pg_get_triggerdef(g.oid), g.tgenabled) from pg_trigger g join rel r on r.oid = g.tgrelid
       where not g.tgisinternal
      union all
      select 'funcoes', case when f.prokind = 'a' then f.oid::regprocedure::text else pg_get_functiondef(f.oid) end from fn f
      union all
      select 'politicas', concat_ws('|', o.polrelid::regclass, o.polname, o.polcmd, o.polpermissive, o.polroles::regrole[],
             pg_get_expr(o.polqual, o.polrelid), pg_get_expr(o.polwithcheck, o.polrelid)) from pg_policy o join rel r on r.oid = o.polrelid
      union all
      select 'tipos', concat_ws('|', t.oid::regtype, t.typtype, format_type(t.typbasetype, t.typtypmod), t.typnotnull, t.typdefault,
             (select string_agg(enumlabel, ',' order by enumsortorder) from pg_enum where enumtypid = t.oid)) from tipo t
      union all
      select 'donos', concat_ws('|', e.nspname, pg_get_userbyid(e.nspowner)) from esquema e
      union all
      select 'donos', concat_ws('|', r.oid::regclass, pg_get_userbyid(r.relowner)) from rel r
      union all
      select 'donos', concat_ws('|', f.oid::regprocedure, pg_get_userbyid(f.proowner)) from fn f
      union all
      select 'donos', concat_ws('|', t.oid::regtype, pg_get_userbyid(t.typowner)) from tipo t
      union all
      select 'permissoes', concat_ws('|', e.nspname, coalesce((select string_agg(a, ',' order by a) from unnest(e.nspacl::text[]) a), 'padrao')) from esquema e
      union all
      select 'permissoes', concat_ws('|', r.oid::regclass, coalesce((select string_agg(a, ',' order by a) from unnest(r.relacl::text[]) a), 'padrao')) from rel r
      union all
      select 'permissoes', concat_ws('|', r.oid::regclass, a.attname, coalesce((select string_agg(a, ',' order by a) from unnest(a.attacl::text[]) a), 'padrao'))
        from rel r join pg_attribute a on a.attrelid = r.oid where a.attacl is not null and not a.attisdropped
      union all
      select 'permissoes', concat_ws('|', f.oid::regprocedure, coalesce((select string_agg(a, ',' order by a) from unnest(f.proacl::text[]) a), 'padrao')) from fn f
      union all
      select 'permissoes', concat_ws('|', t.oid::regtype, coalesce((select string_agg(a, ',' order by a) from unnest(t.typacl::text[]) a), 'padrao')) from tipo t
      union all
      select 'permissoes', concat_ws('|', pg_get_userbyid(d.defaclrole), d.defaclnamespace::regnamespace, d.defaclobjtype, coalesce((select string_agg(a, ',' order by a) from unnest(d.defaclacl::text[]) a), 'padrao'))
        from pg_default_acl d join esquema e on e.oid = d.defaclnamespace
      union all
      select 'comentarios', concat_ws('|', pg_describe_object(d.classoid, d.objoid, d.objsubid), d.description) from pg_description d
       where (d.classoid = 'pg_namespace'::regclass and d.objoid in (select oid from esquema))
          or (d.classoid = 'pg_class'::regclass and d.objoid in (select oid from rel))
          or (d.classoid = 'pg_proc'::regclass and d.objoid in (select oid from fn))
          or (d.classoid = 'pg_type'::regclass and d.objoid in (select oid from tipo))
          or (d.classoid = 'pg_constraint'::regclass and d.objoid in (select c.oid from pg_constraint c join esquema e on e.oid = c.connamespace))
          or (d.classoid = 'pg_trigger'::regclass and d.objoid in (select g.oid from pg_trigger g join rel r on r.oid = g.tgrelid))
          or (d.classoid = 'pg_policy'::regclass and d.objoid in (select o.oid from pg_policy o join rel r on r.oid = o.polrelid))
      union all
      select 'configuracao', to_jsonb(x)::text from privado.config_auth x
      union all
      select 'configuracao', to_jsonb(x)::text from privado.recurso x where x.chave = 'documento_profissional_obrigatorio'
      union all
      select 'configuracao', to_jsonb(x)::text from privado.recurso_versao_minima x where x.recurso = 'documento_profissional_obrigatorio'
    )
    select string_agg(g.grupo || ':' || g.resumo, ';' order by g.grupo)
      from (select n.grupo, md5(coalesce(string_agg(l.t, E'\n' order by l.t collate "C"), '')) as resumo
              from unnest(array['tabelas', 'colunas', 'sequencias', 'restricoes', 'indices', 'gatilhos', 'funcoes', 'politicas', 'tipos', 'donos', 'permissoes', 'comentarios', 'configuracao']) n(grupo) left join linha l on l.grupo = n.grupo
             group by n.grupo) g) as retrato;
commit;
