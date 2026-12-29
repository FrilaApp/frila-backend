-- Na ordem sobre uma denúncia de texto do perfil, a equipe copia à mão trechos do texto escondido por outra denúncia do mesmo perfil.
--
-- 1. A equipe lê o texto antes de copiar, e cada leitura fica anotada. O banco só copia da lista que a pessoa leu.
-- 2. Copia só os trechos escolhidos. Se a denúncia da ordem tem código de conferência, o trecho tem de conferir com ele.
-- 3. Quem tem relação com uma das duas denúncias recebe a resposta de ordem inexistente, e o caso separado também.
-- 4. A cópia registra de qual denúncia veio, segue a ordem e não muda o prazo da outra denúncia.
-- 5. A leitura da guarda também barra quem não poderia fazer a cópia que está nela.
-- 6. Cada cópia à mão registra o nome de quem copiou e a hipótese, de uma lista fechada, própria de cada comando e de cada ordem.
--    Cada leitura do texto registra o nome de quem leu.
-- 7. Prazos, na rotina diária, no calendário de São Paulo: o motivo escrito sai 6 meses depois do fim da ordem; o registro da
--    cópia, 5 anos depois dela ou 6 meses depois do fim da ordem, o que vier por último; o de cada leitura, 5 anos depois dela.
--
-- Volta: supabase/operacao/voltar-texto-escondido-por-outra-denuncia.sql, antes da volta da 20261225416000.

select set_config('lock_timeout', '2s', true);

alter table privado.copia_manual_do_perfil add column if not exists denuncia_de_origem uuid;
comment on column privado.copia_manual_do_perfil.denuncia_de_origem is
  'A denúncia que escondeu o texto copiado. Nulo: a cópia é do que o perfil tinha no ar.';

-- A volta mantém o registro: reaplicar não o recria.
create table if not exists privado.leitura_do_escondido (
  id           bigint generated always as identity primary key,
  ordem_id     uuid not null references privado.ordem_de_autoridade (id),
  denuncia_id  uuid not null,
  operador_id  uuid not null references public.usuario (id),
  quem         text not null,
  motivo       text not null,
  versao       text,
  chave_resumo text not null,
  lida_em      timestamptz not null default privado.agora()
);
comment on table privado.leitura_do_escondido is
  'Quem da Equipe Frila leu o texto escondido por outra denúncia para uma ordem, quando e por quê. Sem o conteúdo.';
alter table privado.leitura_do_escondido enable row level security;
revoke all on privado.leitura_do_escondido from public, anon, authenticated, service_role;

-- ── O registro da cópia ──────────────────────────────────────────────────────

alter table privado.copia_manual_do_perfil add column if not exists quem text;
comment on column privado.copia_manual_do_perfil.quem is
  'O nome de quem copiou na hora da cópia, como em privado.equipe_registro: o registro diz quem foi até sair.';
alter table privado.copia_manual_do_perfil add column if not exists hipotese text;
alter table privado.copia_manual_do_perfil drop constraint if exists copia_manual_do_perfil_hipotese;
alter table privado.copia_manual_do_perfil add constraint copia_manual_do_perfil_hipotese
  check (hipotese in ('perfil_de_hoje', 'texto_escondido', 'prova_do_denunciado'));
comment on column privado.copia_manual_do_perfil.hipotese is
  'Por que a cópia cabia: a ordem pede o perfil como está hoje, a ordem pede o texto escondido, ou há prova de que é o texto denunciado.';
-- O motivo escrito tem prazo próprio e sai antes do registro.
alter table privado.copia_manual_do_perfil alter column motivo drop not null;
alter table privado.leitura_do_escondido alter column motivo drop not null;

-- Toda cópia anotada leva o nome e a hipótese.
create function privado.completar_registro_da_copia()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  new.hipotese := coalesce(new.hipotese, nullif(current_setting('privado.hipotese_da_copia', true), ''));
  if new.hipotese is null or new.hipotese not in ('perfil_de_hoje', 'texto_escondido', 'prova_do_denunciado') then
    perform public.erro(422, 'campo_invalido', 'hipotese');
  end if;
  select coalesce(u.nome, 'sem nome') into new.quem from public.usuario u where u.id = new.operador_id;
  return new;
end $$;
create trigger copia_manual_do_perfil_completa before insert on privado.copia_manual_do_perfil
  for each row execute function privado.completar_registro_da_copia();

-- A cópia do perfil passa a pedir a hipótese. A função anterior segue fazendo a cópia, com outro nome.
alter function privado.operacao_copiar_perfil_na_ordem(uuid, text, uuid, text) rename to copiar_perfil_na_ordem;
create function privado.operacao_copiar_perfil_na_ordem(p_ordem uuid, p_motivo text, p_operador uuid, p_confirmacao text, p_hipotese text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r jsonb;
begin
  if p_hipotese is null or p_hipotese not in ('perfil_de_hoje', 'texto_escondido', 'prova_do_denunciado') then
    perform public.erro(422, 'campo_invalido', 'hipotese');
  end if;
  perform set_config('privado.hipotese_da_copia', p_hipotese, true);
  v_r := privado.copiar_perfil_na_ordem(p_ordem, p_motivo, p_operador, p_confirmacao);
  perform set_config('privado.hipotese_da_copia', '', true);
  -- Depois das conferências de acesso: a recusa desfaz o que foi gravado. Na ordem sobre a conta só há o perfil de hoje.
  if p_hipotese <> 'perfil_de_hoje'
     and not (p_hipotese = 'prova_do_denunciado'
              and exists (select 1 from privado.ordem_de_autoridade m where m.id = p_ordem and m.alvo = 'ocorrencia')) then
    perform public.erro(422, 'campo_invalido', 'hipotese');
  end if;
  return v_r;
end $$;

-- ── Os prazos dos registros ──────────────────────────────────────────────────

-- O fim da ordem: o encerramento ou o fim do último dia dela, o que vier primeiro. Nulo: a ordem segue.
create function privado.fim_da_ordem(p_ordem uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select case when x.fim <= privado.agora() then x.fim end
    from (select least(m.encerrada_em, (m.vale_ate + 1)::timestamp at time zone 'America/Sao_Paulo') as fim
            from privado.ordem_de_autoridade m where m.id = p_ordem) x
$$;

-- Sem esperar por linha ocupada: o que estiver preso fica para a rodada seguinte.
create function privado.limpar_registros_das_copias()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_n     integer;
  v_total integer := 0;
begin
  update privado.copia_manual_do_perfil c set motivo = null
   where c.id in (
     select x.id from privado.copia_manual_do_perfil x
      where x.motivo is not null
        and ((privado.fim_da_ordem(x.ordem_id) at time zone 'America/Sao_Paulo') + interval '6 months') at time zone 'America/Sao_Paulo'
            <= privado.agora()
      for update skip locked);
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  update privado.leitura_do_escondido l set motivo = null, versao = null
   where l.id in (
     select x.id from privado.leitura_do_escondido x
      where (x.motivo is not null or x.versao is not null)
        and ((privado.fim_da_ordem(x.ordem_id) at time zone 'America/Sao_Paulo') + interval '6 months') at time zone 'America/Sao_Paulo'
            <= privado.agora()
      for update skip locked);
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  -- O que vier por último. Com a ordem em curso não há fim, e o registro fica.
  delete from privado.copia_manual_do_perfil c
   where c.id in (
     select x.id from privado.copia_manual_do_perfil x
      where ((x.copiada_em at time zone 'America/Sao_Paulo') + interval '5 years') at time zone 'America/Sao_Paulo' <= privado.agora()
        and ((privado.fim_da_ordem(x.ordem_id) at time zone 'America/Sao_Paulo') + interval '6 months') at time zone 'America/Sao_Paulo'
            <= privado.agora()
      for update skip locked);
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  delete from privado.leitura_do_escondido l
   where l.id in (
     select x.id from privado.leitura_do_escondido x
      where ((x.lida_em at time zone 'America/Sao_Paulo') + interval '5 years') at time zone 'America/Sao_Paulo' <= privado.agora()
      for update skip locked);
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  delete from privado.guarda_da_apuracao_leitura g
   where g.id in (
     select x.id from privado.guarda_da_apuracao_leitura x
      where ((x.lida_em at time zone 'America/Sao_Paulo') + interval '5 years') at time zone 'America/Sao_Paulo' <= privado.agora()
      for update skip locked);
  get diagnostics v_n = row_count;
  return v_total + v_n;
end $$;

-- ── Quem pode ────────────────────────────────────────────────────────────────

-- O que a leitura da guarda soma à regra que já tem: na ordem sobre a conta, a relação com qualquer denúncia contra ela; na cópia
-- que veio de outra denúncia, a relação com aquela.
create function privado.relacao_com_a_copia(p_caso uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.ordem_de_autoridade m
                   join public.ocorrencia o on o.usuario_id = m.alvo_id and o.tipo = 'denuncia'
                  where m.id = p_caso and m.alvo = 'conta' and privado.equipe_impedida(o.id, p_usuario))
      or exists (select 1 from privado.copia_manual_do_perfil c
                  where c.ordem_id = p_caso and c.denuncia_de_origem is not null
                    and privado.equipe_impedida(c.denuncia_de_origem, p_usuario))
$$;

-- O registro escondido por uma denúncia e as denúncias ligadas a ele.
create function privado.impedido_no_registro(p_escondido uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d
                  where d.escondido_id = p_escondido and privado.equipe_impedida(d.ocorrencia_id, p_usuario))
$$;

-- Confere a ordem, a outra denúncia e o operador. Devolve o registro escondido de onde se lê.
create function privado.escondido_para_a_ordem(p_ordem uuid, p_denuncia uuid, p_operador uuid)
returns uuid language plpgsql security definer set search_path to '' as $$
declare
  v_a uuid;
  v_e uuid;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  -- A linha da ordem em vigor fica presa até o fim da operação, antes de qualquer outra conferência. Quem a encerra espera, e
  -- quem chega depois do encerramento não a acha.
  perform 1 from privado.ordem_de_autoridade m
    where m.id = p_ordem and m.encerrada_em is null
      and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
    for share;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ordem_id');
  end if;
  select a.id, e.id into v_a, v_e
    from privado.ordem_de_autoridade m
    join public.ocorrencia a on a.id = m.alvo_id and a.tipo = 'denuncia'
    join privado.denuncia_detalhe da on da.ocorrencia_id = a.id and da.conteudo = 'texto_perfil'
    join public.ocorrencia b on b.id = p_denuncia and b.id <> a.id and b.tipo = 'denuncia' and b.usuario_id = a.usuario_id
    join privado.denuncia_detalhe db on db.ocorrencia_id = b.id and db.conteudo = 'texto_perfil'
    join privado.conteudo_escondido e on e.id = db.escondido_id and e.conteudo = 'texto_perfil'
    join public.profissional p on p.usuario_id = a.usuario_id and p.id = e.referencia
   where m.id = p_ordem and m.alvo = 'ocorrencia';
  -- Ordem ou denúncia que não serve, relação com uma das duas e caso separado: a mesma resposta.
  if v_e is null or privado.relacao_com_a_ordem(p_ordem, p_operador) or privado.equipe_impedida(p_denuncia, p_operador)
     or privado.impedido_no_registro(v_e, p_operador)
     or privado.denuncia_separada(v_a) or privado.denuncia_separada(p_denuncia) or privado.conteudo_separado(v_e) then
    perform public.erro(404, 'nao_encontrado', 'ordem_id');
  end if;
  return v_e;
end $$;

-- ── Os trechos ───────────────────────────────────────────────────────────────

-- Numerados numa ordem fixa. "confere" é nulo quando a denúncia da ordem não tem código.
create function privado.trechos_do_escondido(p_ordem uuid, p_escondido uuid)
returns table (n integer, fonte integer, caminho text[], texto text, confere boolean)
language sql stable security definer set search_path to '' as $$
  with i as (
    select x.* from privado.ordem_de_autoridade m join privado.impressao_do_perfil x on x.ocorrencia_id = m.alvo_id
     where m.id = p_ordem and x.marcas <> '[]'),
  t as (
    select min(v.fonte) as fonte, t.caminho, t.texto
      from privado.conteudo_escondido e
      -- A cópia da devolução só vale como fonte enquanto alguma ordem a pede (20261225414000).
      cross join lateral (values (1, e.original), (2, e.nao_voltou),
                                 (3, case when privado.ordem_sobre_a_copia(e.id) then e.copia_sob_ordem -> 'original' end)) v (fonte, peca)
      cross join lateral privado.trechos_do_texto(v.peca) t
     where e.id = p_escondido
     group by t.caminho, t.texto)
  select (row_number() over (order by array_position(array['apresentacao', 'onde_trabalhei', 'cursos', 'servicos'], t.caminho[1]),
                                      t.caminho, t.texto))::integer,
         t.fonte, t.caminho, t.texto,
         (select exists (select 1 from jsonb_array_elements(i.marcas) y
                          where array(select jsonb_array_elements_text(y -> 'c')) = t.caminho
                            and y ->> 'm' = privado.marca_do_trecho(i.sal, t.texto)) from i)
    from t
$$;

-- Qualquer gravação no registro muda a versão. Sem o texto.
create function privado.versao_do_escondido(p_escondido uuid)
returns text language sql stable security definer set search_path to '' as $$
  select e.xmin::text from privado.conteudo_escondido e where e.id = p_escondido
$$;

-- O texto é de uma pessoa e vai para um terminal: caractere de controle, de direção ou sem desenho aparece escrito pelo código
-- dele. Só a tela muda: a cópia leva o texto como está.
create function privado.texto_visivel(p_texto text)
returns text language sql immutable strict set search_path to '' as $$
  select coalesce(string_agg(
           case when n < 32 or n between 127 and 159 or n in (173, 1564, 6158, 65279) or n between 8203 and 8207
                     or n between 8232 and 8238 or n between 8288 and 8303 or n between 65529 and 65531 or n between 917504 and 917631
                then '⟨U+' || upper(lpad(to_hex(n), greatest(4, length(to_hex(n))), '0')) || '⟩'
                else c end, '' order by i), '')
    from (select x.c, x.i, ascii(x.c) as n from regexp_split_to_table(p_texto, '') with ordinality x (c, i)) y
$$;

-- A lista numerada, calculada uma vez: a tela e a cópia partem dela.
create function privado.lista_do_escondido(p_ordem uuid, p_escondido uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(to_jsonb(t) order by t.n), '[]') from privado.trechos_do_escondido(p_ordem, p_escondido) t
$$;

-- O que se guarda da leitura: o resumo criptográfico da chave dela, e o da versão do registro com a lista mostrada.
create function privado.versao_da_lista(p_escondido uuid, p_lista jsonb, p_chave uuid)
returns text language sql stable security definer set search_path to '' as $$
  select encode(sha256(convert_to(concat_ws('|', p_chave, privado.versao_do_escondido(p_escondido), p_lista::text), 'UTF8')), 'hex')
$$;

-- ── Ler e copiar ─────────────────────────────────────────────────────────────

-- As linhas para a tela da equipe. A leitura fica anotada antes de o texto sair, mesmo que nada seja copiado.
create function privado.operacao_ver_escondido(p_ordem uuid, p_denuncia uuid, p_motivo text, p_operador uuid, p_chave uuid)
returns setof text language plpgsql security definer set search_path to '' as $$
declare
  v_e      uuid;
  v_antes  boolean;
  v_data_a timestamptz;
  v_data_e timestamptz;
  v_lista  jsonb;
begin
  v_e := privado.escondido_para_a_ordem(p_ordem, p_denuncia, p_operador);
  if p_motivo is null or length(btrim(p_motivo)) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  select a.criada_em into v_data_a from privado.ordem_de_autoridade m join public.ocorrencia a on a.id = m.alvo_id where m.id = p_ordem;
  -- O registro também fica preso: a versão anotada é a do texto que sai.
  select e.escondido_em into v_data_e from privado.conteudo_escondido e where e.id = v_e for share;
  if p_chave is null then
    perform public.erro(422, 'campo_obrigatorio', 'chave');
  end if;
  v_lista := privado.lista_do_escondido(p_ordem, v_e);
  if v_lista = '[]' then
    perform public.erro(409, 'nada_a_copiar');
  end if;
  insert into privado.leitura_do_escondido (ordem_id, denuncia_id, operador_id, quem, motivo, versao, chave_resumo)
  select p_ordem, p_denuncia, u.id, coalesce(u.nome, 'sem nome'), btrim(p_motivo), privado.versao_da_lista(v_e, v_lista, p_chave), encode(sha256(convert_to(p_chave::text, 'UTF8')), 'hex')
    from public.usuario u where u.id = p_operador;
  return next 'Denúncia da ordem feita em ' || to_char(v_data_a at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') || '.';
  return next 'Texto escondido pela outra denúncia em ' || to_char(v_data_e at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') || '.';
  v_antes := v_data_e <= v_data_a;
  if v_antes then
    return next 'ATENÇÃO: este texto foi escondido antes de a denúncia da ordem existir. Em regra, não é o mesmo.';
  end if;
  return query
    select '[' || t.n || '] '
           || case t.caminho[1] when 'apresentacao' then 'Apresentação' when 'onde_trabalhei' then 'Onde trabalhei' when 'cursos' then 'Curso'
                else 'Serviço ' || coalesce((select f.nome from public.funcao f where f.id::text = t.caminho[2]), '')
                     || case t.caminho[3] when 'inclui' then ', o que inclui' else ', descrição' end end
           || case t.confere when true then ' (confere com o código)' when false then ' (não confere: não pode ser copiado)'
                else ' (a denúncia da ordem não tem código)' end
           || ': ' || privado.texto_visivel(t.texto)
      from jsonb_to_recordset(v_lista) t (n integer, caminho text[], texto text, confere boolean) order by t.n;
end $$;

-- Copia os trechos escolhidos pelo número. Só depois de lidos, na versão lida, e pela chave daquela leitura.
create function privado.operacao_copiar_escondido_na_ordem(p_ordem uuid, p_denuncia uuid, p_trechos integer[], p_motivo text, p_operador uuid,
  p_hipotese text, p_chave uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_e      uuid;
  v_prof   uuid;
  v_motivo text := btrim(p_motivo);
  v_dados  jsonb;
  v_n      integer;
  v_c      integer;
  v_lista  jsonb;
begin
  -- A ordem das travas: primeiro a tabela das ordens, depois o registro.
  lock table privado.ordem_de_autoridade in row exclusive mode;
  v_e := privado.escondido_para_a_ordem(p_ordem, p_denuncia, p_operador);
  select e.referencia into v_prof from privado.conteudo_escondido e where e.id = v_e for share;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if p_hipotese is null or p_hipotese not in ('texto_escondido', 'prova_do_denunciado') then
    perform public.erro(422, 'campo_invalido', 'hipotese');
  end if;
  v_lista := privado.lista_do_escondido(p_ordem, v_e);
  if not exists (select 1 from privado.leitura_do_escondido l
                  where l.ordem_id = p_ordem and l.denuncia_id = p_denuncia and l.operador_id = p_operador
                    and l.chave_resumo = encode(sha256(convert_to(p_chave::text, 'UTF8')), 'hex') and l.versao = privado.versao_da_lista(v_e, v_lista, p_chave)) then
    perform public.erro(409, 'leia_antes');
  end if;
  if coalesce(cardinality(p_trechos), 0) = 0
     or exists (select 1 from unnest(p_trechos) x
                 where x is null or not exists (select 1 from jsonb_to_recordset(v_lista) t (n integer, caminho text[], texto text, confere boolean) where t.n = x)) then
    perform public.erro(422, 'campo_invalido', 'trechos');
  end if;
  if exists (select 1 from jsonb_to_recordset(v_lista) t (n integer, caminho text[], texto text, confere boolean) where t.n = any (p_trechos) and t.confere is false) then
    perform public.erro(409, 'trecho_nao_confere');
  end if;
  -- Campo de um valor só não aceita dois trechos.
  if exists (select 1 from jsonb_to_recordset(v_lista) t (n integer, caminho text[], texto text, confere boolean) where t.n = any (p_trechos) and t.caminho[1] <> 'cursos'
              group by t.caminho having count(*) > 1) then
    perform public.erro(422, 'campo_invalido', 'trechos');
  end if;
  with s as (select * from jsonb_to_recordset(v_lista) t (n integer, caminho text[], texto text, confere boolean) where t.n = any (p_trechos))
  select jsonb_strip_nulls(jsonb_build_object(
           'apresentacao', (select s.texto from s where s.caminho = array['apresentacao']),
           'onde_trabalhei', (select s.texto from s where s.caminho = array['onde_trabalhei']),
           'cursos', (select jsonb_agg(s.texto order by s.n) from s where s.caminho = array['cursos']),
           'servicos', (select jsonb_object_agg(q.funcao, q.campos)
                          from (select s.caminho[2] as funcao, jsonb_object_agg(s.caminho[3], s.texto) as campos
                                  from s where s.caminho[1] = 'servicos' group by 1) q))),
         (select count(*) from s), (select coalesce(sum(length(s.texto)), 0) from s)
    into v_dados, v_n, v_c;
  insert into privado.guarda_da_apuracao (origem, origem_id, dados, ordens, nunca_antes_de)
  values ('perfil', gen_random_uuid(), v_dados || jsonb_build_object('profissional_id', v_prof), array[p_ordem], privado.agora());
  insert into privado.copia_manual_do_perfil (ordem_id, operador_id, motivo, trechos, caracteres, denuncia_de_origem, hipotese)
  values (p_ordem, p_operador, v_motivo, v_n, v_c, p_denuncia, p_hipotese);
  return jsonb_build_object('ordem', p_ordem, 'trechos', v_n, 'caracteres', v_c);
end $$;

-- ── O aviso no resumo ────────────────────────────────────────────────────────

-- Quando o texto escondido deixa de existir, se nada o segurar. Nulo: sem data marcada.
create function privado.escondido_vence_em(p_escondido uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select case
           when e.nao_voltou is not null or e.decisao = 'retirar' and e.devolvido_em is null
             then privado.vence_o_original(e.decisao::text, e.decidido_em)
         end
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

-- Com a cópia incompleta: as outras denúncias que escondem texto deste perfil. Sem quem denunciou.
create function privado.texto_em_outra_denuncia(p_ordem uuid, p_operador uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('protocolo', b.id, 'vence_em', privado.escondido_vence_em(e.id),
                    'so_com_ordem', privado.texto_da_peca(e.original) is null and privado.texto_da_peca(e.nao_voltou) is null)
                  order by b.criada_em, b.id), '[]')
    from privado.copia_do_perfil_incompleta c
    join privado.ordem_de_autoridade m on m.id = c.ordem_id and m.alvo = 'ocorrencia'
    join public.ocorrencia a on a.id = m.alvo_id
    join public.ocorrencia b on b.usuario_id = a.usuario_id and b.id <> a.id and b.tipo = 'denuncia'
    join privado.denuncia_detalhe d on d.ocorrencia_id = b.id and d.conteudo = 'texto_perfil'
    join privado.conteudo_escondido e on e.id = d.escondido_id and e.conteudo = 'texto_perfil'
   where c.ordem_id = p_ordem
     and (privado.texto_da_peca(e.original) is not null or privado.texto_da_peca(e.nao_voltou) is not null
          or privado.texto_da_peca(e.copia_sob_ordem -> 'original') is not null and privado.ordem_sobre_a_copia(e.id))
     and not privado.equipe_impedida(b.id, p_operador) and not privado.impedido_no_registro(e.id, p_operador)
     and not privado.denuncia_separada(a.id) and not privado.denuncia_separada(b.id)
$$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_resumo_da_ordem(uuid,uuid)',
     $a$'texto_de_perfil', v_o.alvo$a$,
     $b$'outra_denuncia', privado.texto_em_outra_denuncia(v_o.id, p_operador),
      'texto_de_perfil', v_o.alvo$b$),
    ('privado.operacao_ler_guarda(uuid,text,uuid)',
     $a$if privado.tem_relacao_com_o_caso(p_caso, p_operador) or privado.relacao_com_a_ordem(p_caso, p_operador) or privado.equipe_impedida(p_caso, p_operador) then$a$,
     $b$perform 1 from privado.ordem_de_autoridade m where m.id = p_caso for share;
  if privado.tem_relacao_com_o_caso(p_caso, p_operador) or privado.relacao_com_a_ordem(p_caso, p_operador) or privado.equipe_impedida(p_caso, p_operador)
     or privado.relacao_com_a_copia(p_caso, p_operador) then$b$),
    ('privado.operacao_ler_guarda(uuid,text,uuid)',
     $a$v_linhas integer;
begin$a$,
     $b$v_linhas integer;
  v_pecas jsonb;
  v_impedido boolean;
begin$b$),
    ('privado.operacao_ler_guarda(uuid,text,uuid)',
     $a$select count(*) into v_linhas from privado.guarda_da_apuracao g where p_caso = any (g.casos || g.ordens);
  insert into privado.guarda_da_apuracao_leitura (operador_id, caso_id, motivo, linhas) values (p_operador, p_caso, btrim(p_motivo), v_linhas);
  return query select g.origem, g.origem_id, g.dados, g.guardado_em from privado.guarda_da_apuracao g
                where p_caso = any (g.casos || g.ordens) order by g.guardado_em, g.id;$a$,
     $b$-- O impedimento e as peças, na mesma consulta: o que se conta, se anota e se entrega é o que foi conferido.
  select privado.tem_relacao_com_o_caso(p_caso, p_operador) or privado.relacao_com_a_ordem(p_caso, p_operador)
           or privado.equipe_impedida(p_caso, p_operador) or privado.relacao_com_a_copia(p_caso, p_operador),
         (select coalesce(jsonb_agg(jsonb_build_object('origem', g.origem, 'origem_id', g.origem_id, 'dados', g.dados, 'guardado_em', g.guardado_em)
                                    order by g.guardado_em, g.id), '[]')
            from privado.guarda_da_apuracao g where p_caso = any (g.casos || g.ordens))
    into v_impedido, v_pecas;
  if v_impedido then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  v_linhas := jsonb_array_length(v_pecas);
  insert into privado.guarda_da_apuracao_leitura (operador_id, caso_id, motivo, linhas) values (p_operador, p_caso, btrim(p_motivo), v_linhas);
  return query select x.origem, x.origem_id, x.dados, x.guardado_em
                 from jsonb_to_recordset(v_pecas) x (origem text, origem_id uuid, dados jsonb, guardado_em timestamptz);$b$),
    -- A cópia da devolução (20261225414000) sai quando nenhuma ordem a pede: a ordem sobre outra denúncia do perfil não a alcança.
    ('privado.denuncia_da_versao(uuid,uuid)',
     'and privado.texto_da_peca(e.nao_voltou) is null',
     'and privado.texto_da_peca(e.nao_voltou) is null and privado.texto_da_peca(e.copia_sob_ordem -> ''original'') is null'),
    -- Os prazos dos registros entram na rotina diária.
    ('privado.executar_retencao_diaria()',
     $a$['guarda_da_apuracao_vencida',$a$,
     $b$['registros_da_copia_vencidos',     'privado.limpar_registros_das_copias()'],
    ['guarda_da_apuracao_vencida',$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só. Outra migração mudou esta função: junte as duas mudanças antes de aplicar.',
        r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

revoke all on function privado.relacao_com_a_copia(uuid, uuid), privado.impedido_no_registro(uuid, uuid),
  privado.escondido_para_a_ordem(uuid, uuid, uuid), privado.trechos_do_escondido(uuid, uuid), privado.versao_do_escondido(uuid), privado.texto_visivel(text),
  privado.lista_do_escondido(uuid, uuid), privado.versao_da_lista(uuid, jsonb, uuid),
  privado.operacao_ver_escondido(uuid, uuid, text, uuid, uuid),
  privado.operacao_copiar_escondido_na_ordem(uuid, uuid, integer[], text, uuid, text, uuid),
  privado.completar_registro_da_copia(), privado.operacao_copiar_perfil_na_ordem(uuid, text, uuid, text, text),
  privado.fim_da_ordem(uuid), privado.limpar_registros_das_copias(),
  privado.escondido_vence_em(uuid), privado.texto_em_outra_denuncia(uuid, uuid)
  from public, anon, authenticated;
