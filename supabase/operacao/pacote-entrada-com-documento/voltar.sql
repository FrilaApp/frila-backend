-- VOLTAR o pacote. Uma transação só.
-- Gerado por scripts/gerar-pacote-entrada-documento.py; não edite à mão. Leia o ROTEIRO.md antes.
-- Exige o retrato guardado depois de aplicar (-v retrato=...), e recusa, antes da primeira mudança: se o banco mudou desde
-- ele; entrada ligada; CNPJ com letras; documento informado por alguém na própria conta.
\if :{?retrato}
\else
\set retrato ''
\endif
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261224000001);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
select set_config('frila.retrato', :'retrato', true) as retrato_recebido \gset
do $guarda$
declare caminho text := current_setting('search_path');
  v_retrato text;
  v_grupos text;
begin
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261223050000','20261223060000')) <> 0 then
    raise exception 'recusado (antes): o histórico não tem 0 das 2 migrações do apagamento da casa com CPF';
  end if;
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000','20261225140000','20261225150000')) <> 8 then
    raise exception 'recusado (antes): o histórico não tem 8 das 8 migrações deste pacote';
  end if;
  lock table privado.config_auth, privado.identificador_documento, privado.documento_reindexamento, privado.recurso,
             privado.recurso_versao_minima, public.estabelecimento, public.membro_estabelecimento, public.usuario in access exclusive mode;
  if coalesce(current_setting('frila.retrato', true), '') = '' then
    raise exception 'recusado (antes): falta o retrato guardado depois de aplicar; passe com -v retrato=...';
  end if;
  perform set_config('search_path', '', true);
  perform set_config('TimeZone', 'UTC', true);
  perform set_config('DateStyle', 'ISO, MDY', true);
  perform set_config('IntervalStyle', 'postgres', true);
  perform set_config('quote_all_identifiers', 'off', true);
  perform set_config('standard_conforming_strings', 'on', true);
  v_retrato := (with esquema as (select oid, nspname, nspowner, nspacl from pg_namespace where nspname in ('public', 'privado')),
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
             group by n.grupo) g);
  if v_retrato <> current_setting('frila.retrato') then
    select string_agg(split_part(a, ':', 1), ', ') into v_grupos from unnest(string_to_array(v_retrato, ';')) a
     where a <> all (string_to_array(current_setting('frila.retrato'), ';'));
    raise exception 'recusado (antes): o banco mudou desde o retrato, em: %. Desfaça a mudança antes, ou use desligar.sql', v_grupos;
  end if;
  select string_agg(x.objeto, '; ' order by x.objeto) into v_grupos from (
  select distinct pg_describe_object(d.classid, d.objid, d.objsubid) as objeto
    from (select 'pg_class'::regclass as classe, c.oid as objeto, 0 as sub from pg_class c where c.oid in ('privado.identificador_documento'::regclass::oid, 'privado.documento_reindexamento'::regclass::oid)
          union all
          select 'pg_type'::regclass, t.id, 0 from pg_class c join pg_type y on y.oid = c.reltype,
                 lateral (values (y.oid), (y.typarray)) t (id) where c.oid in ('privado.identificador_documento'::regclass::oid, 'privado.documento_reindexamento'::regclass::oid)
          union all
          select 'pg_class'::regclass, a.attrelid, a.attnum from pg_attribute a where (a.attrelid = 'privado.config_auth'::regclass and a.attname = 'cooldown_reenvio_otp_segundos')
          union all
          select 'pg_proc'::regclass, f.oid, 0 from pg_proc f
           where f.oid in ('public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text)'::regprocedure::oid, 'privado.meus_dados(uuid)'::regprocedure::oid) or f.pronamespace::regnamespace::text || '.' || f.proname in ('privado.acionar_sincronizacao_documento_casa', 'privado.conta_do_documento', 'privado.documento_em_mascara', 'privado.exigir_resposta_inteira', 'privado.limite_de_documento_excedido', 'privado.limpar_documentos_conta_anonimizada', 'privado.normalizar_documento', 'privado.recusar_sem_desfazer', 'privado.rede_da_requisicao', 'privado.reindexar_documentos_estabelecimento', 'privado.resolver_login_por_documento', 'privado.retirar_documento_da_conta', 'privado.sincronizar_documentos_da_casa', 'public.informar_documento')
          union all
          select 'pg_trigger'::regclass, g.oid, 0 from pg_trigger g where (g.tgrelid = 'public.membro_estabelecimento'::regclass and g.tgname = 'documento_conta_sync_membro') or (g.tgrelid = 'public.estabelecimento'::regclass and g.tgname = 'documento_conta_sync_estabelecimento') or (g.tgrelid = 'public.usuario'::regclass and g.tgname = 'documento_conta_limpa_anonimizada')) alvo
    join pg_depend d on d.refclassid = alvo.classe and d.refobjid = alvo.objeto and (alvo.sub = 0 or d.refobjsubid = alvo.sub)
   where d.deptype <> 'i'
     and pg_describe_object(d.classid, d.objid, d.objsubid) <> all (array[
           'constraint config_auth_cooldown_reenvio_otp_segundos_check on table privado.config_auth',
           'constraint documento_reindexamento_pkey on table privado.documento_reindexamento',
           'constraint documento_reindexamento_singleton_check on table privado.documento_reindexamento',
           'constraint identificador_documento_estabelecimento_id_fkey on table privado.identificador_documento',
           'constraint identificador_documento_origem_coerente on table privado.identificador_documento',
           'constraint identificador_documento_usuario_id_fkey on table privado.identificador_documento',
           'default value for column atualizado_em of table privado.documento_reindexamento',
           'default value for column cooldown_reenvio_otp_segundos of table privado.config_auth',
           'default value for column criado_em of table privado.identificador_documento',
           'default value for column pendente of table privado.documento_reindexamento',
           'default value for column singleton of table privado.documento_reindexamento',
           'index privado.identificador_documento_casa_por_membro',
           'index privado.identificador_documento_conta_por_perfil',
           'index privado.identificador_documento_conta_por_usuario',
           'index privado.identificador_documento_lookup',
           'trigger documento_conta_limpa_anonimizada on table public.usuario',
           'trigger documento_conta_sync_estabelecimento on table public.estabelecimento',
           'trigger documento_conta_sync_membro on table public.membro_estabelecimento'])) x;
  if v_grupos is not null then
    raise exception 'recusado (antes): há objeto de fora do pacote que depende do que a volta derruba: %. Desfaça antes, ou use desligar.sql', v_grupos;
  end if;
  perform set_config('search_path', caminho, true);
  if exists (select 1 from vault.secrets where name = 'documento_pepper') then
    raise exception 'recusado (antes): a entrada por documento está ligada; rode desligar.sql antes';
  end if;
  if exists (select 1 from public.estabelecimento where documento !~ '^([0-9]{11}|[0-9]{14})$') then
    raise exception 'recusado: já há CNPJ com letras cadastrado; a restrição antiga não o aceita';
  end if;
  if exists (select 1 from privado.identificador_documento where origem = 'conta') then
    raise exception 'recusado: já há documento informado em conta; apagar é decisão à parte (ver ROTEIRO.md)';
  end if;
end $guarda$;

drop trigger documento_conta_sync_membro on public.membro_estabelecimento;
drop trigger documento_conta_sync_estabelecimento on public.estabelecimento;
drop trigger documento_conta_limpa_anonimizada on public.usuario;
drop function public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text);
drop function privado.meus_dados(uuid);
alter function privado.meus_dados_sem_documento(uuid) rename to meus_dados;

-- ═══ privado.documento_valido: como antes ═══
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

-- ═══ privado.reservar_reenvio_desafio: como antes ═══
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


-- ═══ public.cadastrar_estabelecimento: como antes ═══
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

-- ═══ public.configuracao_do_app: como antes ═══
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

-- ═══ public.conta_em_json: como antes ═══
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

-- ═══ public.criar_conta: como antes ═══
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

-- ═══ public.vaga_publica: como antes ═══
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

-- ═══ privado.verificar_saude: o item das falhas de execução, como antes ═══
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
begin
  execute replace(pg_get_functiondef('privado.verificar_saude()'::regprocedure), c_novo, c_antes);
end $vigia$;
revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) from public, anon;
grant  execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) to authenticated;

do $novas$
declare r record;
begin
  for r in select p.oid::regprocedure as assinatura from pg_proc p
            where (p.pronamespace::regnamespace::text || '.' || p.proname) in ('privado.acionar_sincronizacao_documento_casa', 'privado.conta_do_documento', 'privado.documento_em_mascara', 'privado.exigir_resposta_inteira', 'privado.limite_de_documento_excedido', 'privado.limpar_documentos_conta_anonimizada', 'privado.normalizar_documento', 'privado.recusar_sem_desfazer', 'privado.rede_da_requisicao', 'privado.reindexar_documentos_estabelecimento', 'privado.resolver_login_por_documento', 'privado.retirar_documento_da_conta', 'privado.sincronizar_documentos_da_casa', 'public.informar_documento')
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
alter table public.estabelecimento drop constraint estabelecimento_documento_check;
alter table public.estabelecimento add constraint estabelecimento_documento_check
  check (documento ~ '^([0-9]{11}|[0-9]{14})$');

delete from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000','20261225140000','20261225150000')
   and statements = array['aplicada pelo pacote da entrada com documento'];
do $confere$
declare caminho text := current_setting('search_path');
begin
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000','20261225140000','20261225150000')) <> 0 then
    raise exception 'recusado (depois): o histórico não tem 0 das 8 migrações deste pacote';
  end if;
  perform set_config('search_path', '', true);
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'acionar_sincronizacao_documento_casa') <> 'ausente' then
    raise exception 'recusado (depois): privado.acionar_sincronizacao_documento_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'conta_do_documento') <> 'ausente' then
    raise exception 'recusado (depois): privado.conta_do_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_em_mascara') <> 'ausente' then
    raise exception 'recusado (depois): privado.documento_em_mascara não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_valido') <> '7282c2be7c5327dbe901d1b4e815bce8' then
    raise exception 'recusado (depois): privado.documento_valido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'exigir_resposta_inteira') <> 'ausente' then
    raise exception 'recusado (depois): privado.exigir_resposta_inteira não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limite_de_documento_excedido') <> 'ausente' then
    raise exception 'recusado (depois): privado.limite_de_documento_excedido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limpar_documentos_conta_anonimizada') <> 'ausente' then
    raise exception 'recusado (depois): privado.limpar_documentos_conta_anonimizada não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'meus_dados') <> '3be23a6c1f2616d207f5ae9aa9c7805f' then
    raise exception 'recusado (depois): privado.meus_dados não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'normalizar_documento') <> 'ausente' then
    raise exception 'recusado (depois): privado.normalizar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'recusar_sem_desfazer') <> 'ausente' then
    raise exception 'recusado (depois): privado.recusar_sem_desfazer não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'rede_da_requisicao') <> 'ausente' then
    raise exception 'recusado (depois): privado.rede_da_requisicao não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reindexar_documentos_estabelecimento') <> 'ausente' then
    raise exception 'recusado (depois): privado.reindexar_documentos_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reservar_reenvio_desafio') <> '84c75e70a294c4d52008d335e41be7cb' then
    raise exception 'recusado (depois): privado.reservar_reenvio_desafio não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'resolver_login_por_documento') <> 'ausente' then
    raise exception 'recusado (depois): privado.resolver_login_por_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'retirar_documento_da_conta') <> 'ausente' then
    raise exception 'recusado (depois): privado.retirar_documento_da_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'sincronizar_documentos_da_casa') <> 'ausente' then
    raise exception 'recusado (depois): privado.sincronizar_documentos_da_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'cadastrar_estabelecimento') <> '4e81ac18af5c5e2b71c2371381ba8cbd' then
    raise exception 'recusado (depois): public.cadastrar_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'configuracao_do_app') <> '6d756ff4c2adc12a1171b9250532dd29' then
    raise exception 'recusado (depois): public.configuracao_do_app não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'conta_em_json') <> 'f739a8cafe27bdcfdb00e75c5ab8829f' then
    raise exception 'recusado (depois): public.conta_em_json não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'criar_conta') <> '14f177f36fc6aa529fdb4c2e08da65bc' then
    raise exception 'recusado (depois): public.criar_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'informar_documento') <> 'ausente' then
    raise exception 'recusado (depois): public.informar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'vaga_publica') <> '71561af3cdd64de50c37a4f5d4ecad47' then
    raise exception 'recusado (depois): public.vaga_publica não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'verificar_saude') <> '7d319cc5b5f98cc6a81afea5a448d793' then
    raise exception 'recusado (depois): privado.verificar_saude não está como esperado';
  end if;
  if (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'public.estabelecimento'::regclass and conname = 'estabelecimento_documento_check') <> 'da7527d8a95b856f16503b9178d44bae' then
    raise exception 'recusado (depois): public.estabelecimento.estabelecimento_documento_check não está como esperado';
  end if;
  if (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso') <> '99c5d8ebf3c46f8473349887ba834eeb' then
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
    from pg_class c where c.oid = to_regclass('privado.identificador_documento')), 'ausente')) <> 'ausente' then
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
    from pg_class c where c.oid = to_regclass('privado.documento_reindexamento')), 'ausente')) <> 'ausente' then
    raise exception 'recusado (depois): privado.documento_reindexamento não está como esperado';
  end if;
  perform set_config('search_path', caminho, true);
end $confere$;
commit;
