-- Aviso de quem não tem conta: quando o servidor não esconde sozinho, e como a equipe é avisada. Só vale para o aviso sem conta:
-- a denúncia de quem tem conta segue como estava.
--
--   * Há limite diário do que sai do ar sozinho, por origem e no total, com o total de cada motivo à parte. Conta conteúdo escondido,
--     e não aviso. Os valores ficam numa linha de privado.aviso_sem_conta_limite, gravada na operação; sem ela, nada sai sozinho.
--   * Sem a origem assinada, nada sai sozinho.
--   * Depois de uma pessoa manter, o conteúdo idêntico não sai sozinho, com duas exceções, cada uma uma vez por conteúdo: a imagem
--     íntima avisada por quem é a vítima ou a representa, e a criança ou o adolescente quando a idade não foi examinada. Conteúdo
--     mudado é novo. Quem já tinha avisado como vítima antes de a equipe manter está contestando: quem decide é uma pessoa.
--   * O aviso entra sempre, com o mesmo recibo e o mesmo prazo, e a resposta não diz nada disto.
--   * O primeiro alerta de cada conteúdo no ar sai sozinho, e o fato novo também. Repetições e o que já saiu do ar se juntam num só.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

create table privado.aviso_sem_conta_limite (
  unica               boolean primary key default true constraint aviso_sem_conta_limite_unica check (unica),
  por_origem          integer not null constraint aviso_limite_por_origem check (por_origem >= 0),
  total_intimo        integer not null constraint aviso_limite_total_intimo check (total_intimo >= 0),
  total_violencia     integer not null constraint aviso_limite_total_violencia check (total_violencia >= 0),
  sem_origem_seguidos integer not null constraint aviso_limite_sem_origem check (sem_origem_seguidos >= 1),
  mudado_em           timestamptz not null default privado.agora(),
  motivo              text not null
);
alter table privado.aviso_sem_conta_limite enable row level security;
revoke all on privado.aviso_sem_conta_limite from public, anon, authenticated;
comment on table privado.aviso_sem_conta_limite is
  'Limites diários do que o aviso sem conta tira do ar sozinho, em linha única. Sem a linha, nada sai sozinho. Só privado.mudar_limite_do_aviso grava.';

create function privado.mudar_limite_do_aviso(p_por_origem integer, p_total_intimo integer, p_total_violencia integer,
                                              p_sem_origem_seguidos integer, p_motivo text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if nullif(btrim(p_motivo), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  insert into privado.aviso_sem_conta_limite (unica, por_origem, total_intimo, total_violencia, sem_origem_seguidos, motivo)
  values (true, p_por_origem, p_total_intimo, p_total_violencia, p_sem_origem_seguidos, btrim(p_motivo))
  on conflict (unica) do update set por_origem = excluded.por_origem, total_intimo = excluded.total_intimo,
    total_violencia = excluded.total_violencia, sem_origem_seguidos = excluded.sem_origem_seguidos,
    mudado_em = privado.agora(), motivo = excluded.motivo;
end $$;
revoke execute on function privado.mudar_limite_do_aviso(integer, integer, integer, integer, text) from public, anon, authenticated;
grant  execute on function privado.mudar_limite_do_aviso(integer, integer, integer, integer, text) to service_role;

-- A vez de cada exceção, por conteúdo. A ocorrência pode ser apagada no prazo dela; a vez gasta, não.
create table privado.aviso_vez (
  conteudo      text not null,
  referencia    uuid not null,
  impressao     text not null,
  tipo          text not null constraint aviso_vez_tipo check (tipo in ('vitima', 'menor')),
  ocorrencia_id uuid references public.ocorrencia (id) on delete set null,
  usada_em      timestamptz not null default privado.agora(),
  primary key (conteudo, referencia, impressao, tipo)
);
alter table privado.aviso_vez enable row level security;
revoke all on privado.aviso_vez from public, anon, authenticated;
comment on table privado.aviso_vez is
  'Exceções já usadas para esconder, sozinho, conteúdo que a equipe tinha mantido. Uma de cada tipo por conteúdo; conteúdo mudado tem outra impressão.';

create table privado.aviso_citacao (
  ocorrencia_id uuid not null references public.ocorrencia (id) on delete cascade,
  operador_id   uuid not null references public.usuario (id) on delete cascade,
  anotada_em    timestamptz not null default privado.agora(),
  primary key (ocorrencia_id, operador_id)
);
alter table privado.aviso_citacao enable row level security;
revoke all on privado.aviso_citacao from public, anon, authenticated;
comment on table privado.aviso_citacao is
  'Quem da equipe agiu num aviso que traz o e-mail da própria conta. O e-mail não é verificado: é anotação, não impedimento.';

alter table privado.aviso_sem_conta
  add column juntado boolean not null default false,
  add column ordem   bigint generated always as identity;
comment on column privado.aviso_sem_conta.ordem is 'A ordem de chegada, para saber quais foram os últimos.';
comment on column privado.aviso_sem_conta.juntado is 'Repetição, ou o que já saiu do ar: a equipe sabe pelo alerta junto, sem e-mail nem alerta próprios.';

alter table privado.denuncia_detalhe
  drop constraint denuncia_detalhe_automatico,
  add constraint denuncia_detalhe_automatico
    check (automatico in ('escondeu', 'ja_escondido', 'ja_mantido', 'limite', 'ma_fe', 'falhou', 'sem_origem', 'contestacao', 'vez_gasta'));

-- ── 2. Esconder, ou não ───────────────────────────────────────────────────────

create function privado.esconder_pelo_aviso(p_ocorrencia uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_o       public.ocorrencia%rowtype;
  v_d       privado.denuncia_detalhe%rowtype;
  v_l       privado.aviso_sem_conta_limite%rowtype;
  v_email   text;
  v_hoje    timestamptz := date_trunc('day', privado.agora() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo';
  v_id      uuid;
  v_mantido privado.conteudo_escondido%rowtype;
  v_marca   text;
  v_vitima  boolean;
  v_menor   boolean;
  v_vez     text;
  v_fez     text;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia;
  select lower(s.email) into v_email from privado.aviso_sem_conta s where s.ocorrencia_id = p_ocorrencia;

  if v_d.ip is null then
    v_fez := 'sem_origem';
  else
    -- Um aviso por vez daqui até o fim: dois no último lugar do limite não passam os dois.
    perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: limite', 0));
    select * into v_l from privado.aviso_sem_conta_limite l;
    begin
      v_id := privado.esconder_conteudo(p_ocorrencia);
      if v_id is null then
        v_fez := 'falhou';
      elsif exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = v_id)
         or not exists (select 1 from privado.conteudo_escondido e where e.id = v_id and not e.original ?| array['ja_oculta', 'ja_escondido']) then
        v_fez := 'ja_escondido';
      else
        v_marca := privado.impressao_do_escondido(v_id);
        select k.* into v_mantido
          from privado.conteudo_escondido n
          join privado.conteudo_escondido k on k.conteudo = n.conteudo and k.referencia = n.referencia and k.id <> n.id
         where n.id = v_id and k.decisao = 'manter' and k.voltou and k.impressao = v_marca
         order by k.decidido_em desc
         limit 1;
        if v_mantido.id is not null then
          v_vitima := v_o.motivo = 'conteudo_intimo' and v_d.papel in ('vitima', 'representante');
          -- O mesmo e-mail já tinha avisado como vítima ou representante antes de a equipe manter: é contestação.
          if v_d.papel in ('vitima', 'representante') and exists (
               select 1 from public.ocorrencia a
                 join privado.denuncia_detalhe x on x.ocorrencia_id = a.id
                 left join privado.aviso_sem_conta s on s.ocorrencia_id = a.id
                 left join public.usuario u on u.id = a.autor_id
                where a.id <> p_ocorrencia and a.tipo = 'denuncia' and a.criada_em <= v_mantido.decidido_em
                  and x.papel in ('vitima', 'representante') and lower(coalesce(s.email, u.email::text)) = v_email
                  and (x.escondido_id = v_mantido.id
                       or (x.conteudo = v_mantido.conteudo
                           and (a.usuario_id = v_o.usuario_id or a.estabelecimento_id = v_o.estabelecimento_id)))) then
            v_fez := 'contestacao';
          else
            -- A idade foi examinada quando o caso que a equipe manteve falou nela, ou passou pelo caminho separado.
            v_menor := v_d.parece_menor = 'sim' and not exists (
              select 1 from privado.denuncia_detalhe x
               where x.escondido_id = v_mantido.id
                 and (x.parece_menor = 'sim' or x.separada_em is not null or x.vista_em is not null));
            v_vez := case
              when v_vitima and not exists (select 1 from privado.aviso_vez z where z.conteudo = v_mantido.conteudo
                     and z.referencia = v_mantido.referencia and z.impressao = v_marca and z.tipo = 'vitima') then 'vitima'
              when v_menor and not exists (select 1 from privado.aviso_vez z where z.conteudo = v_mantido.conteudo
                     and z.referencia = v_mantido.referencia and z.impressao = v_marca and z.tipo = 'menor') then 'menor'
            end;
            if v_vez is null then
              v_fez := case when v_vitima or v_menor then 'vez_gasta' else 'ja_mantido' end;
            end if;
          end if;
        end if;

        -- Conta conteúdo, e não aviso. As exceções também cabem no limite.
        if v_fez is null then
          if v_l.unica is null
             or (select count(distinct x.escondido_id) from privado.denuncia_detalhe x join public.ocorrencia a on a.id = x.ocorrencia_id
                  where a.autor_id is null and x.automatico = 'escondeu' and x.ip = v_d.ip and a.criada_em >= v_hoje) >= v_l.por_origem
             or (select count(distinct x.escondido_id) from privado.denuncia_detalhe x join public.ocorrencia a on a.id = x.ocorrencia_id
                  where a.autor_id is null and x.automatico = 'escondeu' and a.motivo = v_o.motivo and a.criada_em >= v_hoje)
                >= (case v_o.motivo when 'conteudo_intimo' then v_l.total_intimo else v_l.total_violencia end) then
            v_fez := 'limite';
          else
            v_fez := 'escondeu';
            if v_vez is not null then
              insert into privado.aviso_vez (conteudo, referencia, impressao, tipo, ocorrencia_id)
              values (v_mantido.conteudo, v_mantido.referencia, v_marca, v_vez, p_ocorrencia);
            end if;
          end if;
        end if;
        if v_fez <> 'escondeu' then
          raise exception 'nao_esconde' using errcode = 'FR001';
        end if;
      end if;
    exception
      when sqlstate 'FR001' then
        v_id := null;
      when others then
        v_id := null;
        v_fez := 'falhou';
        raise warning 'aviso sem conta: o conteúdo não foi escondido (%)', sqlstate;
    end;
  end if;
  update privado.denuncia_detalhe d set escondido_id = v_id, automatico = v_fez where d.ocorrencia_id = p_ocorrencia;
  return v_fez;
end $$;
comment on function privado.esconder_pelo_aviso(uuid) is
  'Tira do ar o que o aviso sem conta indica, quando pode: com origem, dentro do limite do dia e sem passar por cima de uma decisão de manter. Grava em denuncia_detalhe.automatico o que fez.';
revoke execute on function privado.esconder_pelo_aviso(uuid) from public, anon, authenticated;

-- O que identifica o conteúdo de um aviso, para saber o que é repetição. Sem perfil achado, o que a pessoa escreveu.
create function privado.conteudo_do_aviso(p_ocorrencia uuid)
returns text language sql stable security definer set search_path to '' as $$
  select concat_ws('|', coalesce(o.usuario_id::text, o.estabelecimento_id::text, '?' || coalesce(privado.normalizar(s.perfil_nome), '') || coalesce(s.link, '')),
                   s.conteudo, d.vaga_id::text)
    from public.ocorrencia o
    join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.id = p_ocorrencia
$$;
revoke execute on function privado.conteudo_do_aviso(uuid) from public, anon, authenticated;

-- ── 3. O alerta junto ─────────────────────────────────────────────────────────

-- Chamada por verificar_saude. Com conteúdo no ar, repete (no máximo um por hora) até sair ou haver decisão. Sem nada no ar, sai só
-- quando há caso novo que não teve alerta próprio.
create function privado.vigiar_avisos_sem_conta()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_ultimo timestamptz := (select a.ultimo_em from privado.alerta_emitido a where a.codigo = 'avisos_sem_conta');
  v_total  integer;
  v_no_ar  integer;
  v_novos  integer;
  v_ate    timestamptz;
begin
  select count(*), count(*) filter (where c.no_ar), count(*) filter (where v_ultimo is null or c.criada_em > v_ultimo), min(c.ate)
    into v_total, v_no_ar, v_novos, v_ate
    from (select o.criada_em, privado.denuncia_decidir_ate(o.id) as ate,
                 d.conteudo is distinct from 'nenhum' and not privado.denuncia_esconde(o.id) as no_ar
            from public.ocorrencia o
            join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
            join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
           where o.resolvido_em is null and not privado.denuncia_separada(o.id)
             and (s.juntado or privado.denuncia_espera_decisao(o.id)
                  or (d.conteudo is distinct from 'nenhum' and not privado.denuncia_esconde(o.id)))) c;
  if v_total = 0 or (v_no_ar = 0 and v_novos = 0) then
    return 0;
  end if;
  return case when privado.emitir_alerta('avisos_sem_conta', jsonb_build_object(
                     'valor', v_total, 'no_ar', v_no_ar, 'prazo', to_char(v_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'))) then 1
              else 0 end;
end $$;
comment on function privado.vigiar_avisos_sem_conta() is
  'Um alerta só para os avisos sem conta que esperam uma pessoa: quantos, quantos seguem no ar e o prazo mais próximo.';
revoke execute on function privado.vigiar_avisos_sem_conta() from public, anon, authenticated;

-- ── 4. O que muda no que já estava ────────────────────────────────────────────

-- O aviso passa a esconder pelo caminho dele, e a alertar como diz o cabeçalho.
create or replace function privado.notificar_conteudo(p_corpo jsonb, p_ip text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_chave_txt text := p_corpo ->> 'chave';
  v_chave     uuid;
  v_nome      text;
  v_email     text;
  v_papel     text;
  v_represent text;
  v_menor     text;
  v_motivo    text;
  v_conteudo  text;
  v_tipo      text;
  v_perfil    text;
  v_regiao    text;
  v_link      text;
  v_relato    text;
  v_campo     text;
  v_ip        inet := privado.endereco_de_origem(p_ip);
  v_achados   integer := 0;
  v_usuario   uuid;
  v_estab     uuid;
  v_vaga      uuid;
  v_esconde   boolean;
  v_fez       text;
  v_hoje      bigint;
  v_id        uuid;
  v_saiu      boolean;
  v_repetido  boolean;
  v_fato_novo boolean;
  v_seguidos  integer;
begin
  -- Todos os campos são texto. Número, lista ou objeto no lugar é campo inválido.
  select c into v_campo
    from unnest(array['chave', 'nome', 'email', 'papel', 'representacao', 'parece_menor', 'motivo', 'conteudo', 'perfil_tipo',
                      'perfil_nome', 'regiao', 'link', 'relato']) with ordinality t(c, i)
   where coalesce(jsonb_typeof(p_corpo -> c), 'null') not in ('string', 'null')
   order by i limit 1;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', v_campo);
  end if;

  if nullif(btrim(v_chave_txt), '') is null then
    return jsonb_build_object('status', 422, 'code', 'campo_obrigatorio', 'details', 'chave');
  end if;
  if not pg_catalog.pg_input_is_valid(v_chave_txt, 'uuid') then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', 'chave');
  end if;
  v_chave := v_chave_txt::uuid;

  -- Uma por vez na mesma chave: o mesmo aviso em dois envios juntos não vira dois.
  perform pg_advisory_xact_lock(hashtextextended('aviso sem conta ' || v_chave, 0));
  select a.ocorrencia_id into v_id from privado.aviso_sem_conta a where a.chave = v_chave;
  if found then
    return privado.recibo_do_aviso(v_id);
  end if;

  v_nome      := nullif(btrim(p_corpo ->> 'nome'), '');
  v_email     := nullif(btrim(p_corpo ->> 'email'), '');
  v_papel     := nullif(btrim(p_corpo ->> 'papel'), '');
  v_represent := nullif(btrim(p_corpo ->> 'representacao'), '');
  v_menor     := nullif(btrim(p_corpo ->> 'parece_menor'), '');
  v_motivo    := nullif(btrim(p_corpo ->> 'motivo'), '');
  v_conteudo  := nullif(btrim(p_corpo ->> 'conteudo'), '');
  v_tipo      := nullif(btrim(p_corpo ->> 'perfil_tipo'), '');
  v_perfil    := nullif(btrim(p_corpo ->> 'perfil_nome'), '');
  v_regiao    := nullif(btrim(p_corpo ->> 'regiao'), '');
  v_link      := nullif(btrim(p_corpo ->> 'link'), '');
  v_relato    := nullif(btrim(p_corpo ->> 'relato'), '');

  select c into v_campo
    from (values (1, 'nome', v_nome), (2, 'email', v_email), (3, 'papel', v_papel), (4, 'motivo', v_motivo),
                 (5, 'conteudo', v_conteudo), (6, 'relato', v_relato),
                 (7, 'representacao', case when v_papel = 'representante' then v_represent else '-' end)) t(i, c, v)
   where v is null
   order by i limit 1;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_obrigatorio', 'details', v_campo);
  end if;

  v_campo := case
    when char_length(v_nome) not between 2 and 120 then 'nome'
    when char_length(v_email) > 254 or v_email !~ '^[^@[:space:]<>,;]+@[^@[:space:]<>,;]+\.[^@[:space:]<>,;]+$' then 'email'
    when v_papel not in ('vitima', 'representante', 'outra_pessoa') then 'papel'
    when v_represent is not null and (v_papel <> 'representante'
         or v_represent not in ('advogado', 'autoridade', 'responsavel_legal', 'pessoa_autorizada')) then 'representacao'
    when v_menor not in ('sim', 'nao', 'nao_sei') then 'parece_menor'
    when v_motivo not in ('conteudo_intimo', 'violencia_mulher') then 'motivo'
    when v_conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento', 'nome', 'nenhum', 'nao_sei') then 'conteudo'
    when v_tipo not in ('profissional', 'estabelecimento') then 'perfil_tipo'
    when char_length(v_perfil) > 120 then 'perfil_nome'
    when char_length(v_regiao) > 60 then 'regiao'
    when char_length(v_link) > 300 then 'link'
    when char_length(v_relato) not between 10 and 2000 then 'relato'
  end;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', v_campo);
  end if;

  -- "Não é algo publicado no Frila" não tem o que localizar.
  if v_conteudo <> 'nenhum' then
    select count(*), (array_agg(x.usuario_id))[1], (array_agg(x.estabelecimento_id))[1], (array_agg(x.vaga_id))[1]
      into v_achados, v_usuario, v_estab, v_vaga
      from privado.perfis_do_aviso(v_conteudo, v_tipo, v_perfil, v_regiao, v_link) x;
    if v_achados <> 1 then
      v_usuario := null;
      v_estab   := null;
      v_vaga    := null;
    end if;
  end if;

  insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, motivo, relato, chave_cliente, criada_em)
  values ('denuncia', v_usuario, v_estab, v_motivo, v_relato, v_chave, privado.agora())
  returning id into v_id;

  insert into privado.aviso_sem_conta (ocorrencia_id, chave, nome, email, conteudo, perfil_tipo, perfil_nome, regiao, link, achados)
  values (v_id, v_chave, v_nome, v_email, v_conteudo, v_tipo, v_perfil, v_regiao, v_link, v_achados);

  -- "Não sei" não é um conteúdo: sem ele no detalhe, o prazo é o de urgente, e nada sai do ar sozinho.
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, papel, representacao, parece_menor, separada_em, ip)
  values (v_id, nullif(v_conteudo, 'nao_sei'), v_vaga, v_papel, v_represent, v_menor,
          case when v_menor = 'sim' then privado.agora() end, v_ip);
  if v_menor = 'sim' then
    perform privado.avisar_caso_separado(v_id);
  end if;
  v_esconde := v_achados = 1
    and (v_conteudo in ('foto_perfil', 'nome')
         or (v_conteudo = 'texto_perfil' and v_usuario is not null)
         or (v_conteudo = 'texto_vaga' and v_vaga is not null));
  perform pgmq.send('email', jsonb_build_object('tipo', 'denuncia', 'ocorrencia_id', v_id));
  if v_esconde and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    v_fez := privado.esconder_pelo_aviso(v_id);
  end if;

  -- Só o primeiro alerta de cada conteúdo no ar, e o fato novo, saem sozinhos; o resto vai junto.
  v_saiu := coalesce(v_fez in ('escondeu', 'ja_escondido'), false);
  select exists (select 1 from public.ocorrencia o
                   join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
                  where o.id <> v_id and o.resolvido_em is null and privado.conteudo_do_aviso(o.id) = privado.conteudo_do_aviso(v_id))
    into v_repetido;
  -- Fato novo: a exceção que escondeu o que a equipe tinha mantido, a contestação, a criança, ou a primeira vítima a falar dele.
  v_fato_novo := v_menor is not distinct from 'sim'
    or exists (select 1 from privado.aviso_vez z where z.ocorrencia_id = v_id)
    or (v_repetido and v_papel in ('vitima', 'representante') and not exists (
          select 1 from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
           where o.id <> v_id and o.resolvido_em is null and d.papel in ('vitima', 'representante')
             and o.autor_id is null and privado.conteudo_do_aviso(o.id) = privado.conteudo_do_aviso(v_id)));
  -- A vez gasta e a contestação pedem uma pessoa agora, mesmo repetindo o conteúdo: a primeira de cada tem alerta próprio.
  v_fato_novo := v_fato_novo or (coalesce(v_fez, '') in ('vez_gasta', 'contestacao') and not exists (
        select 1 from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
         where o.id <> v_id and o.resolvido_em is null and o.autor_id is null and d.automatico = v_fez
           and privado.conteudo_do_aviso(o.id) = privado.conteudo_do_aviso(v_id)));
  if not v_fato_novo and (v_repetido or v_saiu) then
    update privado.aviso_sem_conta s set juntado = true where s.ocorrencia_id = v_id;
  elsif v_conteudo <> 'nenhum' and v_menor is distinct from 'sim' then
    perform privado.emitir_alerta(
      case when v_saiu then 'aviso_fato_novo_'
           when v_fez in ('limite', 'vez_gasta', 'ja_mantido', 'contestacao', 'sem_origem') then 'aviso_segue_no_ar_'
           when v_achados = 1 then 'aviso_um_perfil_'
           else 'denuncia_urgente_' end || left(replace(v_id::text, '-', ''), 8), 1);
  end if;

  -- Muitos avisos seguidos sem origem podem ser defeito da página: sem ela, nada sai sozinho.
  if v_ip is null then
    select count(*) filter (where u.ip is null) into v_seguidos
      from (select d.ip from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
             join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
             order by s.ordem desc
             limit (select l.sem_origem_seguidos from privado.aviso_sem_conta_limite l)) u;
    if v_seguidos >= (select l.sem_origem_seguidos from privado.aviso_sem_conta_limite l) then
      perform privado.emitir_alerta('aviso_possivel_defeito_na_pagina', v_seguidos);
    end if;
  end if;

  -- O volume de uma mesma origem só avisa.
  if v_ip is not null then
    select count(*) into v_hoje
      from public.ocorrencia o
      join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.tipo = 'denuncia' and o.autor_id is null and d.ip = v_ip
       and o.criada_em >= date_trunc('day', privado.agora() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo';
    if v_hoje > 3 then
      perform privado.emitir_alerta('denuncias_urgentes_em_volume', v_hoje);
    end if;
  end if;

  return privado.recibo_do_aviso(v_id);
end $$;

-- O e-mail digitado no aviso não é verificado: não tira ninguém da decisão sozinho. Volta a valer só o impedimento da conta.
CREATE OR REPLACE FUNCTION privado.tem_relacao_com_a_denuncia(p_ocorrencia uuid, p_usuario uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.ocorrencia o
     where o.id = p_ocorrencia
       and (p_usuario in (o.autor_id, o.usuario_id)
            or exists (
              select 1 from public.membro_estabelecimento m
               where m.usuario_id = p_usuario
                 and (m.estabelecimento_id = o.estabelecimento_id
                      or m.estabelecimento_id in (select v.estabelecimento_id from public.turno t
                                                    join public.posicao p on p.id = t.posicao_id
                                                    join public.vaga v on v.id = p.vaga_id
                                                   where t.id = o.turno_id)
                      or m.estabelecimento_id in (select c.estabelecimento_id from public.chamada c where c.id = o.chamada_id)
                      or m.estabelecimento_id in (select a.estabelecimento_id from public.membro_estabelecimento a where a.usuario_id = o.autor_id)))))
$function$;

-- Quem age num aviso que traz o próprio e-mail é avisado na tela do comando, e fica anotado.
create or replace function privado.exigir_equipe_sem_relacao(p_operador uuid, p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)
     or privado.tem_relacao_com_a_denuncia(p_ocorrencia, p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if exists (select 1 from privado.aviso_sem_conta s join public.usuario u on lower(u.email::text) = lower(s.email)
              where s.ocorrencia_id = p_ocorrencia and u.id = p_operador) then
    insert into privado.aviso_citacao (ocorrencia_id, operador_id) values (p_ocorrencia, p_operador) on conflict do nothing;
    raise warning 'ATENÇÃO: este aviso traz o e-mail da sua conta. O e-mail não é verificado. Se você é parte, passe o caso a outra pessoa. Anotado.';
  end if;
end $$;

-- Repetição e o que já saiu do ar não têm e-mail próprio à equipe: vão no alerta junto.
CREATE OR REPLACE FUNCTION privado.dados_do_email(p_ocorrencia_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_o      public.ocorrencia%rowtype;
  v_email  text;
  v_estado public.estado_conta;
  v_prazo  date;
  v_decidir timestamptz;
  v_automatico text;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia_id;
  if not found then
    return null;
  end if;

  select u.email::text, u.estado into v_email, v_estado
    from public.usuario u where u.id = v_o.autor_id;

  select d.automatico into v_automatico from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id;
  if v_o.tipo = 'denuncia' and (privado.motivo_urgente(v_o.motivo) or v_automatico is not null) then
    v_decidir := privado.denuncia_decidir_ate(v_o.id);
    v_prazo   := (v_decidir at time zone 'America/Sao_Paulo')::date;
  else
    v_prazo := coalesce(v_o.email_prazo_ate, privado.prazo_de_resposta(v_o.criada_em));
  end if;

  return jsonb_build_object(
    'ocorrencia_id',      v_o.id,
    'tipo',               v_o.tipo::text,
    'motivo',             v_o.motivo,
    'criada_em',          v_o.criada_em,
    'prazo_resposta_ate', v_prazo,
    -- A casa ou a pessoa, sem dizer qual: o e-mail da equipe cita o protocolo, e quem
    -- abre o protocolo vê o resto.
    'alvo_tipo',          case
                            when v_o.estabelecimento_id is not null then 'estabelecimento'
                            when v_o.usuario_id is not null         then 'profissional'
                          end,
    'equipe_pendente',    v_o.email_equipe_em is null
                            and not exists (select 1 from privado.aviso_sem_conta s where s.ocorrencia_id = v_o.id and s.juntado),
    -- Conta anonimizada perdeu o endereço (RF25): não há para onde mandar, e insistir
    -- seria retentativa infinita. `suspensa` continua recebendo — é justamente quem
    -- precisa do protocolo da contestação (RF24).
    'autor_pendente',     v_o.email_autor_em is null
                            and v_email is not null
                            and v_estado <> 'anonimizada'
                            and not exists (select 1 from privado.denuncia_detalhe d left join privado.conteudo_escondido e on e.id = d.escondido_id
                                             where d.ocorrencia_id = v_o.id and v_o.resolvido_em is not null and (e.decisao is not null or d.fora_do_frila_em is not null)),
    'autor_email',        case when v_estado <> 'anonimizada' then v_email end,
    'tentativas',         v_o.email_tentativas
  ) || case when v_decidir is null then '{}'::jsonb
            else jsonb_build_object('decidir_ate', v_decidir, 'conteudo_oculto', privado.denuncia_esconde(v_o.id)) end
    -- Em `outro`, o prazo do alerta e da fila depende da foto (`privado.denuncia_prazo_ate`).
    || case when v_o.tipo = 'denuncia' and v_o.motivo = 'outro' then jsonb_build_object('com_foto', v_o.midia_id is not null) else '{}'::jsonb end
    || case when v_automatico in ('limite', 'ma_fe') then jsonb_build_object('freio', v_automatico) else '{}'::jsonb end
    || case when privado.denuncia_separada(v_o.id) then '{"separada": true}'::jsonb
            when exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and privado.denuncia_espera_decisao(v_o.id) and privado.aviso_segurado(d.escondido_id))
            then '{"aviso_segurado": true}'::jsonb
            when privado.denuncia_de_conteudo_mantido(v_o.id) and v_o.resolvido_em is null
            then jsonb_build_object('mantido_antes', true, 'resposta_pronta', privado.motivo_da_resposta_pronta(v_o.id)) else '{}'::jsonb end
    -- A vaga, ou onde procurá-la: só quando o denunciado é a casa. Contra um profissional, a casa da vaga é quem denunciou.
    || coalesce(privado.vaga_da_denuncia(v_o.id), '{}'::jsonb);
end $function$;

-- A repetição do alerta urgente passa a ser, para o aviso sem conta, o alerta junto.
do $troca$
declare
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  c_de  constant text := E'and o.resolvido_em is null\n     and privado.motivo_urgente(o.motivo)\n     and d.conteudo <> ''nenhum''';
  c_vez constant text := 'v_alertas := v_alertas + privado.avisar_decisao_perto_do_prazo();';
begin
  if strpos(v_def, c_de) = 0 or strpos(v_def, c_vez) = 0 then
    raise exception 'verificar_saude não está como se esperava';
  end if;
  v_def := replace(v_def, c_de, E'and o.resolvido_em is null\n     and o.autor_id is not null\n     and privado.motivo_urgente(o.motivo)\n     and d.conteudo <> ''nenhum''');
  execute replace(v_def, c_vez, c_vez || E'\n  v_alertas := v_alertas + privado.vigiar_avisos_sem_conta();');
end $troca$;
