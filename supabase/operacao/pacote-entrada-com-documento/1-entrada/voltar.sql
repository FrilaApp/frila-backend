-- VOLTAR a parte 1-entrada. Uma transação só. Volte antes a parte 2-apagamento, se ela tiver entrado.
-- Gerado por scripts/gerar-pacote-entrada-documento.py; não edite à mão. Leia o ROTEIRO.md antes.
-- Recusa se já houver CNPJ com letras cadastrado ou documento informado por alguém na própria conta.
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261224000001);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$ begin
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261223050000','20261223060000')) <> 0 then
    raise exception 'recusado (antes): o histórico não tem 0 das 2 migrações da parte 2-apagamento';
  end if;
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000')) <> 6 then
    raise exception 'recusado (antes): o histórico não tem 6 das 6 migrações da parte 1-entrada';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'acionar_sincronizacao_documento_casa') <> '06f65bf77f9ab0b1218031dde4740ef5' then
    raise exception 'recusado (antes): privado.acionar_sincronizacao_documento_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'conta_do_documento') <> '379b84e2ecc6295f139ed185caf9b113' then
    raise exception 'recusado (antes): privado.conta_do_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'documento_em_mascara') <> 'cb83b2d048ee1a1bb728513b61ec440e' then
    raise exception 'recusado (antes): privado.documento_em_mascara não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'documento_valido') <> '164c69cf20da6e232539b78d0f9feba9' then
    raise exception 'recusado (antes): privado.documento_valido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'exigir_resposta_inteira') <> '11d84371177ad157a5c01e73d06aaa44' then
    raise exception 'recusado (antes): privado.exigir_resposta_inteira não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limite_de_documento_excedido') <> '7f51c289d9ca7d0958082c6d3457b501' then
    raise exception 'recusado (antes): privado.limite_de_documento_excedido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_documentos_conta_anonimizada') <> 'a90aa90aa05bd04134ff73f877ffbe3c' then
    raise exception 'recusado (antes): privado.limpar_documentos_conta_anonimizada não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'meus_dados') <> '08c47cad293b2589f5d73fbc1e86e122' then
    raise exception 'recusado (antes): privado.meus_dados não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'normalizar_documento') <> '5d26697ffd54cb8c04bc8c9e2a8be08d' then
    raise exception 'recusado (antes): privado.normalizar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'recusar_sem_desfazer') <> '49c49b23daf82e9015c2da31315bd5b7' then
    raise exception 'recusado (antes): privado.recusar_sem_desfazer não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'rede_da_requisicao') <> 'e2a3178bef1e8821aa7aff2fa1cbdbf3' then
    raise exception 'recusado (antes): privado.rede_da_requisicao não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'reindexar_documentos_estabelecimento') <> '80a9d456c033734a53b4c82a61222e49' then
    raise exception 'recusado (antes): privado.reindexar_documentos_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'reservar_reenvio_desafio') <> '6726b805280bd58058744eed45c3ad16' then
    raise exception 'recusado (antes): privado.reservar_reenvio_desafio não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'resolver_login_por_documento') <> 'e6a4efdafc5c07eed1b4c345f2db4674' then
    raise exception 'recusado (antes): privado.resolver_login_por_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'retirar_documento_da_conta') <> '053530fb5a80a8932c51ef22f57e41f0' then
    raise exception 'recusado (antes): privado.retirar_documento_da_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'sincronizar_documentos_da_casa') <> '225fb515e1b31c5ec2004165c29f21f9' then
    raise exception 'recusado (antes): privado.sincronizar_documentos_da_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'cadastrar_estabelecimento') <> 'b8cccba79494d07053b20ef8e239eb1c' then
    raise exception 'recusado (antes): public.cadastrar_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'configuracao_do_app') <> 'bea93ee75262524150f1324f87afc850' then
    raise exception 'recusado (antes): public.configuracao_do_app não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'conta_em_json') <> '7eb8b6fad755de7e3e331612d22cc8b4' then
    raise exception 'recusado (antes): public.conta_em_json não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'criar_conta') <> 'fc6c24a54d5b1e0b4e8fd818b8eb2884' then
    raise exception 'recusado (antes): public.criar_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'informar_documento') <> '6eead8b0438301def91d139b3cac498b' then
    raise exception 'recusado (antes): public.informar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'vaga_publica') <> 'c1f74bd04aca0a8e0ce5d1659ec43349' then
    raise exception 'recusado (antes): public.vaga_publica não está como esperado';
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

delete from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000')
   and statements = array['aplicada pelo pacote da entrada com documento'];
do $confere$ begin
  if (select count(*) from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000')) <> 0 then
    raise exception 'recusado (depois): o histórico não tem 0 das 6 migrações da parte 1-entrada';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'acionar_sincronizacao_documento_casa') <> 'ausente' then
    raise exception 'recusado (depois): privado.acionar_sincronizacao_documento_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'conta_do_documento') <> 'ausente' then
    raise exception 'recusado (depois): privado.conta_do_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'documento_em_mascara') <> 'ausente' then
    raise exception 'recusado (depois): privado.documento_em_mascara não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'documento_valido') <> 'd2bd497fd6d4c97db4e8564ff6fa5cf1' then
    raise exception 'recusado (depois): privado.documento_valido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'exigir_resposta_inteira') <> 'ausente' then
    raise exception 'recusado (depois): privado.exigir_resposta_inteira não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limite_de_documento_excedido') <> 'ausente' then
    raise exception 'recusado (depois): privado.limite_de_documento_excedido não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'limpar_documentos_conta_anonimizada') <> 'ausente' then
    raise exception 'recusado (depois): privado.limpar_documentos_conta_anonimizada não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'meus_dados') <> '49f266143660f89538930d041381dc94' then
    raise exception 'recusado (depois): privado.meus_dados não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'normalizar_documento') <> 'ausente' then
    raise exception 'recusado (depois): privado.normalizar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'recusar_sem_desfazer') <> 'ausente' then
    raise exception 'recusado (depois): privado.recusar_sem_desfazer não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'rede_da_requisicao') <> 'ausente' then
    raise exception 'recusado (depois): privado.rede_da_requisicao não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'reindexar_documentos_estabelecimento') <> 'ausente' then
    raise exception 'recusado (depois): privado.reindexar_documentos_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'reservar_reenvio_desafio') <> '88d55e19b14509ecfe97b856257b48a9' then
    raise exception 'recusado (depois): privado.reservar_reenvio_desafio não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'resolver_login_por_documento') <> 'ausente' then
    raise exception 'recusado (depois): privado.resolver_login_por_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'retirar_documento_da_conta') <> 'ausente' then
    raise exception 'recusado (depois): privado.retirar_documento_da_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'sincronizar_documentos_da_casa') <> 'ausente' then
    raise exception 'recusado (depois): privado.sincronizar_documentos_da_casa não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'cadastrar_estabelecimento') <> '33a5df68a0f528ca913c1bdf9d20ed1c' then
    raise exception 'recusado (depois): public.cadastrar_estabelecimento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'configuracao_do_app') <> '33ac89edd7bf7467d1b35dab5c9efb74' then
    raise exception 'recusado (depois): public.configuracao_do_app não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'conta_em_json') <> '59dc0d104c4fda1f470023c6a1707cee' then
    raise exception 'recusado (depois): public.conta_em_json não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'criar_conta') <> 'bf642262b7f2c49bbce09c62ad677ebb' then
    raise exception 'recusado (depois): public.criar_conta não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'informar_documento') <> 'ausente' then
    raise exception 'recusado (depois): public.informar_documento não está como esperado';
  end if;
  if (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'vaga_publica') <> 'bf9e46d67d73d88583546c10f4eca7f3' then
    raise exception 'recusado (depois): public.vaga_publica não está como esperado';
  end if;
end $confere$;
commit;
