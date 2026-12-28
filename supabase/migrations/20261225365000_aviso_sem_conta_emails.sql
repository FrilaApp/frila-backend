-- Aviso de quem não tem conta: os e-mails a quem avisou e os prazos de guarda. Com esta parte, a porta está inteira, e a condição
-- `sem_conta` passa a cumprida.
--
--   * O primeiro e-mail a quem avisou é um recibo igual para todos: depende do motivo escolhido, nunca do que o servidor achou. O
--     pedido do dado que falta só sai quando a equipe manda (privado.operacao_pedir_dado_do_aviso), sem fechar o caso.
--   * O recibo tem teto por endereço de e-mail (normalizado), por origem e no total por hora, gravado na operação
--     (privado.mudar_limite_do_recibo). Sem a origem assinada ele não sai. O aviso entra sempre, e a equipe é avisada.
--   * A DECISÃO de uma pessoa sempre sai, no máximo uma por endereço, conteúdo e dia.
--   * A quem publicou nunca vai o protocolo, e quando quem escondeu foi uma pessoa o e-mail não diz "automática".
--   * O endereço de origem sai em 6 meses; nome, e-mail e relato, 12 meses depois da decisão, ou da chegada quando ninguém decidiu.
--     Só esperam a ordem de autoridade e a guarda do caso de criança ou adolescente. Entra na rotina diária de retenção.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

alter table privado.aviso_sem_conta
  alter column nome drop not null,
  alter column email drop not null,
  add column recibo boolean not null default false,
  add column apagado_em timestamptz,
  add constraint aviso_sem_conta_pessoais check (apagado_em is not null or (nome is not null and email is not null));
comment on column privado.aviso_sem_conta.recibo is 'Se o recibo vai por e-mail: há origem assinada e cabe nos tetos.';
comment on column privado.aviso_sem_conta.apagado_em is 'Quando o prazo apagou nome, e-mail, o que foi escrito sobre o perfil e o relato.';

-- ── 1b. O recibo: a chave do endereço, os tetos e quando cabe ──────────────────
alter table privado.aviso_sem_conta
  add column dado_pedido_em  timestamptz,
  add column dado_pedido_por uuid references public.usuario (id);
alter table privado.aviso_sem_conta_limite
  add column recibos_por_endereco integer,
  add column recibos_por_origem   integer,
  add column recibos_por_hora     integer,
  add constraint aviso_limite_recibos check (recibos_por_endereco >= 0 and recibos_por_origem >= 0 and recibos_por_hora >= 0);

create function privado.mudar_limite_do_recibo(p_por_endereco integer, p_por_origem integer, p_por_hora integer, p_operador uuid, p_motivo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_linha privado.aviso_sem_conta_limite%rowtype;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if nullif(btrim(p_motivo), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  update privado.aviso_sem_conta_limite
     set recibos_por_endereco = p_por_endereco, recibos_por_origem = p_por_origem, recibos_por_hora = p_por_hora,
         operador_id = p_operador, motivo = btrim(p_motivo), mudado_em = privado.agora()
   returning * into v_linha;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'limite');
  end if;
  insert into privado.aviso_sem_conta_limite_historico (valores) values (to_jsonb(v_linha) - 'unica');
end $$;
revoke execute on function privado.mudar_limite_do_recibo(integer, integer, integer, uuid, text) from public, anon, authenticated;
grant  execute on function privado.mudar_limite_do_recibo(integer, integer, integer, uuid, text) to service_role;

-- A mesma caixa de correio escrita de outro jeito: maiúsculas, espaços, "+etiqueta" e, no Gmail, os pontos. Só para contar; o
-- e-mail vai ao endereço como foi escrito.
create function privado.chave_do_email(p_email text)
returns text language sql immutable set search_path to '' as $$
  select case when c.dominio in ('gmail.com', 'googlemail.com')
              then replace(split_part(c.antes, '+', 1), '.', '') || '@gmail.com'
              else split_part(c.antes, '+', 1) || '@' || c.dominio end
    from (select split_part(v.e, '@', 1) as antes, rtrim(split_part(v.e, '@', 2), '.') as dominio
            from (select lower(regexp_replace(p_email, '\s', '', 'g')) as e) v) c
$$;
revoke execute on function privado.chave_do_email(text) from public, anon, authenticated;

-- O recibo deste aviso cabe? Só olha a origem e quantos recibos já saíram: nunca o que o servidor achou. Quem chama segura a fila.
create function privado.cabe_o_recibo(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select d.ip is not null
     and (select count(*) from privado.aviso_sem_conta x
           where x.recibo and x.criado_em > privado.agora() - interval '24 hours'
             and privado.chave_do_email(x.email) = privado.chave_do_email(s.email)) < coalesce(l.recibos_por_endereco, 3)
     and (select count(*) from privado.aviso_sem_conta x join privado.denuncia_detalhe y on y.ocorrencia_id = x.ocorrencia_id
           where x.recibo and x.criado_em > privado.agora() - interval '24 hours'
             and privado.rede_de_origem(y.ip) = privado.rede_de_origem(d.ip)) < coalesce(l.recibos_por_origem, 5)
     and (select count(*) from privado.aviso_sem_conta x
           where x.recibo and x.criado_em > privado.agora() - interval '1 hour') < coalesce(l.recibos_por_hora, 30)
    from privado.aviso_sem_conta s
    join privado.denuncia_detalhe d on d.ocorrencia_id = s.ocorrencia_id
    left join privado.aviso_sem_conta_limite l on true
   where s.ocorrencia_id = p_ocorrencia
$$;
revoke execute on function privado.cabe_o_recibo(uuid) from public, anon, authenticated;

-- A equipe pede o dado que falta: o e-mail sai pela fila, e o caso continua aberto, com o mesmo prazo.
create function privado.operacao_pedir_dado_do_aviso(ocorrencia_id uuid, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid := ocorrencia_id;
  v_op uuid := operador_id;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  update privado.aviso_sem_conta s set dado_pedido_em = privado.agora(), dado_pedido_por = v_op
   where s.ocorrencia_id = v_id and s.email is not null
     and exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null);
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  update privado.denuncia_detalhe d set informacao_pedida_em = coalesce(d.informacao_pedida_em, privado.agora())
   where d.ocorrencia_id = v_id;
  perform pgmq.send('email', jsonb_build_object('tipo', 'pedido_de_dado', 'ocorrencia_id', v_id));
  return jsonb_build_object('ocorrencia_id', v_id, 'pedido', true);
end $$;
revoke execute on function privado.operacao_pedir_dado_do_aviso(uuid, uuid) from public, anon, authenticated;
grant  execute on function privado.operacao_pedir_dado_do_aviso(uuid, uuid) to service_role;

-- O envio do pedido do dado não marca nada além do que o comando já marcou.
do $troca$
declare
  v_def text := pg_get_functiondef('privado.registrar_email_da_decisao(text,uuid)'::regprocedure);
  c_antes constant text := E'    when ''ma_fe'' then';
begin
  if strpos(v_def, c_antes) = 0 then
    raise exception 'registrar_email_da_decisao não está como se esperava';
  end if;
  execute replace(v_def, c_antes, E'    when ''pedido_de_dado'' then null;\n' || c_antes);
end $troca$;

-- ── 2. Os prazos de guarda ────────────────────────────────────────────────────

-- O que faz os prazos de quem avisou esperarem: só a ordem de autoridade e a guarda do caso de criança ou adolescente. Uma apuração,
-- ou a falta de decisão, segura o resto do caso, e não isto. `o_que_prende_a_ocorrencia` responde `ordem` antes de `apuracao`, e
-- `sem_guarda` quando não há como saber: aí espera.
create function privado.aviso_sem_conta_guardado(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(privado.o_que_prende_a_ocorrencia(p_ocorrencia) in ('ordem', 'sem_guarda'), false) or privado.denuncia_separada(p_ocorrencia)
$$;
revoke execute on function privado.aviso_sem_conta_guardado(uuid) from public, anon, authenticated;

create function privado.expurgar_avisos_sem_conta(p_limite integer default 500)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_limite integer := least(greatest(coalesce(p_limite, 500), 1), 5000);
  v_ips    integer;
  v_dados  integer := 0;
  v_antes  text := coalesce(current_setting('privado.retencao', true), '');
  r        record;
begin
  update privado.denuncia_detalhe d set ip = null
   where d.ocorrencia_id in (
     select o.id from public.ocorrencia o
       join privado.denuncia_detalhe x on x.ocorrencia_id = o.id
      where o.tipo = 'denuncia' and o.autor_id is null and x.ip is not null
        and o.criada_em <= privado.agora() - interval '6 months'
        and not privado.aviso_sem_conta_guardado(o.id)
      limit v_limite);
  get diagnostics v_ips = row_count;

  for r in
    select o.id from public.ocorrencia o
      join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
     where s.apagado_em is null and coalesce(o.resolvido_em, o.criada_em) <= privado.agora() - interval '12 months'
       and not privado.aviso_sem_conta_guardado(o.id)
     order by coalesce(o.resolvido_em, o.criada_em)
     limit v_limite
  loop
    update privado.aviso_sem_conta s
       set nome = null, email = null, perfil_nome = null, regiao = null, link = null, identidade = null, recibo = false,
           apagado_em = privado.agora()
     where s.ocorrencia_id = r.id;
    -- A ocorrência é imutável (RNF13); a passagem é a mesma da retenção, só para esta linha.
    perform set_config('privado.retencao', 'on', true);
    update public.ocorrencia o set relato = null where o.id = r.id;
    perform set_config('privado.retencao', v_antes, true);
    v_dados := v_dados + 1;
  end loop;

  return jsonb_build_object('enderecos', v_ips, 'avisos', v_dados);
end $$;
comment on function privado.expurgar_avisos_sem_conta(integer) is
  'Apaga o endereço de origem em 6 meses e o que identifica quem avisou sem conta 12 meses depois da decisão, ou da chegada sem decisão. Só a ordem de autoridade e a guarda de criança ou adolescente seguram.';
revoke execute on function privado.expurgar_avisos_sem_conta(integer) from public, anon, authenticated;
grant  execute on function privado.expurgar_avisos_sem_conta(integer) to service_role;

do $troca$
declare
  v_def text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
  -- Antes das marcas de sessão, que ficam coladas às ocorrências vencidas (20261224302000).
  c_antes constant text := E'    [''marcas_de_sessao_encerrada'',';
begin
  if strpos(v_def, c_antes) = 0 then
    raise exception 'executar_retencao_diaria não está como se esperava';
  end if;
  execute replace(v_def, c_antes, E'    [''avisos_sem_conta_vencidos'',       ''privado.expurgar_avisos_sem_conta()''],\n' || c_antes);
end $troca$;

-- ── 3b. O alerta junto diz quantos são de criança ─────────────────────────────
-- O aviso de criança ou adolescente que perde a fila ou passa do teto não tem alerta próprio: o junto conta esses casos, e quem o lê
-- recebe o mesmo roteiro do caso separado.

create or replace function privado.alertar_aviso(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_o        public.ocorrencia%rowtype;
  v_d        privado.denuncia_detalhe%rowtype;
  v_s        privado.aviso_sem_conta%rowtype;
  v_l        privado.aviso_sem_conta_limite%rowtype;
  v_hora     timestamptz := privado.agora() - interval '1 hour';
  v_no_ar    boolean;
  v_saiu     boolean;
  v_repetido boolean;
  v_vitima   boolean;
  v_achado   boolean;
  v_fato     boolean;
  v_proprio  boolean := false;
  v_dela     boolean := false;
  v_passou   boolean := false;
  v_n        integer;
  v_ate      timestamptz;
  v_espera   text := current_setting('lock_timeout');
  v_sem_fila boolean := false;
  v_criancas integer;
begin
  -- Um por vez: dois no último lugar de um teto não passam os dois. Se a fila demorar, o aviso vai no alerta junto, sem disputar
  -- teto nenhum. Vem sempre depois da fila do limite, nunca antes.
  begin
    perform set_config('lock_timeout', '2s', true);
    perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: alerta', 0));
  exception when lock_not_available then
    v_sem_fila := true;
    raise warning 'aviso sem conta: alerta sem a fila';
  end;
  perform set_config('lock_timeout', v_espera, true);
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia;
  select * into v_s from privado.aviso_sem_conta s where s.ocorrencia_id = p_ocorrencia;
  select * into v_l from privado.aviso_sem_conta_limite l;

  v_no_ar  := privado.aviso_no_ar(p_ocorrencia);
  v_saiu   := coalesce(v_d.automatico in ('escondeu', 'ja_escondido'), false);
  v_achado := v_o.usuario_id is not null or v_o.estabelecimento_id is not null;
  v_vitima := coalesce(v_d.papel in ('vitima', 'representante'), false) and v_no_ar;
  v_repetido := exists (select 1 from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id
                         where s.identidade = v_s.identidade and s.ocorrencia_id <> p_ocorrencia and o.resolvido_em is null);

  if v_sem_fila then
    v_passou := v_vitima;
  elsif v_vitima and v_achado then
    if (select count(*) from privado.aviso_sem_conta s where s.identidade = v_s.identidade and s.vitima_propria)
       < coalesce(v_l.vitimas_por_conteudo, 2) then
      if (select count(*) from privado.aviso_sem_conta s where s.vitima_propria and s.criado_em > v_hora)
         < coalesce(v_l.vitimas_por_hora, 20) then
        v_proprio := true;
        v_dela := true;
      else
        v_passou := true;
      end if;
    end if;
  end if;

  if not v_sem_fila and not v_proprio and not v_passou then
    -- Fato novo: a exceção que escondeu o que a equipe tinha mantido, a criança, a primeira contestação ou vez gasta do conteúdo, ou a
    -- primeira vítima a falar de algo que não se achou.
    v_fato := v_d.parece_menor is not distinct from 'sim'
      or exists (select 1 from privado.aviso_vez z where z.ocorrencia_id = p_ocorrencia)
      or (v_d.automatico in ('vez_gasta', 'contestacao') and not exists (
            select 1 from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id
              join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
             where s.identidade = v_s.identidade and s.ocorrencia_id <> p_ocorrencia and o.resolvido_em is null
               and d.automatico = v_d.automatico))
      or (v_vitima and not v_achado and not exists (
            select 1 from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id
              join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
             where s.identidade = v_s.identidade and s.ocorrencia_id <> p_ocorrencia and o.resolvido_em is null
               and d.papel in ('vitima', 'representante')));
    if (v_fato or (not v_repetido and not v_saiu))
       and (select count(*) from privado.aviso_sem_conta s where s.proprio and not s.vitima_propria and s.criado_em > v_hora)
           < coalesce(v_l.proprios_por_hora, 5) then
      v_proprio := true;
    end if;
  end if;

  update privado.aviso_sem_conta s set proprio = v_proprio, vitima_propria = v_dela, juntado = not v_proprio
   where s.ocorrencia_id = p_ocorrencia;

  if v_proprio and v_s.conteudo <> 'nenhum' then
    if v_d.parece_menor is not distinct from 'sim' then
      perform privado.avisar_caso_separado(p_ocorrencia);
    else
      perform privado.emitir_alerta(
        case when v_saiu then 'aviso_fato_novo_'
             when v_d.automatico in ('limite', 'vez_gasta', 'ja_mantido', 'contestacao', 'sem_origem', 'falhou') or v_repetido then 'aviso_segue_no_ar_'
             when v_s.achados = 1 then 'aviso_um_perfil_'
             else 'denuncia_urgente_' end || left(replace(p_ocorrencia::text, '-', ''), 8), 1);
    end if;
  end if;

  -- Vítima que passou do teto: o junto dela sai na hora, sem esperar a rotina. A conta é feita pelas colunas, de uma vez, e o prazo,
  -- só nos casos mais antigos de cada motivo: nada aqui cresce com o número de casos abertos.
  if v_passou then
    with abertas as (
      select o.id, o.criada_em, d.separada_em is not null as crianca, row_number() over (partition by o.motivo order by o.criada_em) as ordem
        from public.ocorrencia o
        join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
        join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
       where o.resolvido_em is null and s.conteudo <> 'nenhum' and d.papel in ('vitima', 'representante')
         and coalesce(d.automatico, '') not in ('escondeu', 'ja_escondido')
    )
    select (select count(*) from abertas), (select count(*) from abertas a where a.crianca),
           (select min(privado.denuncia_decidir_ate(a.id)) from abertas a where a.ordem <= 20)
      into v_n, v_criancas, v_ate;
    begin
      perform set_config('lock_timeout', '1s', true);
      perform privado.emitir_alerta('avisos_de_vitimas', jsonb_build_object(
        'valor', v_n, 'criancas', v_criancas, 'prazo', to_char(v_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI')));
    exception when lock_not_available then
      raise warning 'aviso sem conta: o alerta das vítimas ficou para a rotina';
    end;
    perform set_config('lock_timeout', v_espera, true);
  end if;
end $$;

create or replace function privado.vigiar_avisos_sem_conta()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_ultimo timestamptz := (select a.ultimo_em from privado.alerta_emitido a where a.codigo = 'avisos_sem_conta');
  v_total  integer;
  v_no_ar  integer;
  v_delas  integer;
  v_criancas integer;
  v_sem_recibo integer;
  v_novos  integer;
  v_ate    timestamptz;
begin
  select count(*), count(*) filter (where c.no_ar), count(*) filter (where c.no_ar and c.vitima),
         count(*) filter (where v_ultimo is null or c.criada_em > v_ultimo), min(c.ate), count(*) filter (where c.crianca), count(*) filter (where not c.recibo)
    into v_total, v_no_ar, v_delas, v_novos, v_ate, v_criancas, v_sem_recibo
    from (select o.criada_em, privado.denuncia_decidir_ate(o.id) as ate, privado.aviso_no_ar(o.id) as no_ar,
                 s.juntado, coalesce(d.papel in ('vitima', 'representante'), false) as vitima, privado.denuncia_espera_decisao(o.id) as escondido,
                 d.separada_em is not null as crianca, s.recibo
            from public.ocorrencia o
            join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
            join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
           where o.resolvido_em is null) c
   where c.juntado or c.escondido or c.no_ar;
  if v_total = 0 or (v_no_ar = 0 and v_novos = 0) then
    return 0;
  end if;
  return case when privado.emitir_alerta('avisos_sem_conta', jsonb_build_object(
                     'valor', v_total, 'no_ar', v_no_ar, 'vitimas', v_delas, 'criancas', v_criancas, 'sem_recibo', v_sem_recibo,
                     'prazo', to_char(v_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'))) then 1 else 0 end;
end $$;

-- ── 3. A porta está inteira ───────────────────────────────────────────────────

update privado.denuncia_urgente_condicao set cumprida_em = privado.agora() where codigo = 'sem_conta' and cumprida_em is null;

-- ── 4. O que muda no que já estava ────────────────────────────────────────────

-- O aviso diz se o recibo vai por e-mail.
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
  v_hoje      bigint;
  v_id        uuid;
  v_ident     text;
  v_seguidos  integer;
  v_presa     boolean := false;
  v_espera    text := current_setting('lock_timeout');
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

  -- O conteúdo de que o aviso fala, na versão em que chegou, antes de qualquer coisa sair do ar.
  v_ident := coalesce(
    case when v_usuario is not null or v_estab is not null then privado.identidade_da_peca(v_conteudo, v_usuario, v_estab, v_vaga, null) end,
    '?|' || coalesce(v_usuario, v_estab)::text || '|' || v_conteudo,
    '?|' || v_conteudo || '|' || coalesce(privado.normalizar(v_perfil), '') || '|' || coalesce(v_link, ''));
  v_esconde := v_achados = 1
    and (v_conteudo in ('foto_perfil', 'nome')
         or (v_conteudo = 'texto_perfil' and v_usuario is not null)
         or (v_conteudo = 'texto_vaga' and v_vaga is not null));
  -- O app trava por inteiro a conta, a casa e a vaga em várias operações, e gravar um aviso que as aponta esperaria essa trava
  -- fora do alcance do erro. Presas pela chave antes, com prazo curto: se demorar, o aviso entra sem o vínculo, com o que a pessoa
  -- escreveu, como `falhou`.
  begin
    perform set_config('lock_timeout', '2s', true);
    perform 1 from public.usuario u where u.id = v_usuario for key share;
    perform 1 from public.estabelecimento e where e.id = v_estab for key share;
    perform 1 from public.vaga v where v.id = v_vaga for key share;
  exception when lock_not_available then
    v_presa   := true;
    v_usuario := null;
    v_estab   := null;
    v_vaga    := null;
  end;
  perform set_config('lock_timeout', v_espera, true);

  insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, motivo, relato, chave_cliente, criada_em)
  values ('denuncia', v_usuario, v_estab, v_motivo, v_relato, v_chave, privado.agora())
  returning id into v_id;

  insert into privado.aviso_sem_conta (ocorrencia_id, chave, nome, email, conteudo, perfil_tipo, perfil_nome, regiao, link, achados)
  values (v_id, v_chave, v_nome, v_email, v_conteudo, v_tipo, v_perfil, v_regiao, v_link, v_achados);

  -- "Não sei" não é um conteúdo: sem ele no detalhe, o prazo é o de urgente, e nada sai do ar sozinho.
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, papel, representacao, parece_menor, separada_em, ip)
  values (v_id, nullif(v_conteudo, 'nao_sei'), v_vaga, v_papel, v_represent, v_menor,
          case when v_menor = 'sim' then privado.agora() end, v_ip);
  update privado.aviso_sem_conta s set identidade = v_ident where s.ocorrencia_id = v_id;
  perform pgmq.send('email', jsonb_build_object('tipo', 'denuncia', 'ocorrencia_id', v_id));
  if v_esconde and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    if v_presa then
      update privado.denuncia_detalhe d set automatico = 'falhou' where d.ocorrencia_id = v_id;
    else
      perform privado.esconder_pelo_aviso(v_id);
    end if;
  end if;

  perform privado.alertar_aviso(v_id);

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
     where o.tipo = 'denuncia' and o.autor_id is null and privado.rede_de_origem(d.ip) = privado.rede_de_origem(v_ip)
       and o.criada_em > privado.agora() - interval '24 hours';
    if v_hoje > 3 then
      perform privado.emitir_alerta('denuncias_urgentes_em_volume', v_hoje);
    end if;
  end if;

  -- O recibo só sai por e-mail com origem assinada e dentro dos tetos. Um por vez, e no fim, para a fila não segurar ninguém.
  -- Se a fila demorar, este aviso não disputa o último recibo: o recibo na tela é o mesmo.
  begin
    perform set_config('lock_timeout', '2s', true);
    perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: recibo', 0));
    update privado.aviso_sem_conta s set recibo = privado.cabe_o_recibo(v_id) where s.ocorrencia_id = v_id;
  exception when lock_not_available then
    raise warning 'aviso sem conta: recibo sem a fila';
  end;
  perform set_config('lock_timeout', v_espera, true);

  return privado.recibo_do_aviso(v_id);
end $$;

-- Quem avisou sem conta entra como autor do e-mail, pelo endereço do aviso.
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
    || coalesce(privado.vaga_da_denuncia(v_o.id), '{}'::jsonb)
    -- Quem avisou sem conta: o endereço é o do aviso, e o recibo não leva nada do que o servidor achou.
    || coalesce((
         select jsonb_build_object(
                  'autor_pendente', s.recibo and s.email is not null and v_o.email_autor_em is null,
                  'autor_email', s.email,
                  -- A decisão anterior não é dita na hora a quem não tem conta: a equipe lê o caso como ainda sem resposta.
                  'resposta_pronta', null,
                  'sem_conta', jsonb_build_object(
                     'menor', x.parece_menor is not distinct from 'sim',
                     'recibo', s.recibo,
                     'falta_dado', s.conteudo <> 'nenhum' and x.parece_menor is distinct from 'sim'
                                   and (s.achados <> 1 or s.conteudo in ('recado_chamada', 'motivo_cancelamento', 'nao_sei')
                                        or (s.conteudo = 'texto_vaga' and x.vaga_id is null))))
           from privado.aviso_sem_conta s
           join privado.denuncia_detalhe x on x.ocorrencia_id = s.ocorrencia_id
          where s.ocorrencia_id = v_o.id), '{}'::jsonb)
    -- A equipe lê que já houve decisão de manter, mesmo quando o aviso repetido não chegou a esconder nada: pela identidade.
    || case when exists (select 1 from privado.aviso_sem_conta s join privado.conteudo_escondido k on k.identidade = s.identidade
                          where s.ocorrencia_id = v_o.id and v_o.resolvido_em is null and k.decisao = 'manter' and k.voltou)
            then '{"mantido_antes": true}'::jsonb else '{}'::jsonb end;
end $function$;

-- A decisão vai também a quem não tem conta.
CREATE OR REPLACE FUNCTION privado.dados_do_email_da_decisao(p_tipo text, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_e     privado.conteudo_escondido%rowtype;
  v_d     privado.denuncia_detalhe%rowtype;
  v_email text;
  v_modelo text;
begin
  if p_tipo = 'ma_fe' then
    return privado.dados_do_email_da_ma_fe(p_id);
  end if;
  if p_tipo = 'pedido_de_dado' then
    return (select jsonb_build_object('modelo', 'pedido_de_dado', 'para', s.email, 'protocolo', p_id)
              from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id
             where s.ocorrencia_id = p_id and s.email is not null and o.resolvido_em is null);
  end if;
  if p_tipo = 'decisao_denuncia' then
    select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_id;
    select * into v_e from privado.conteudo_escondido e where e.id = v_d.escondido_id;
    select u.email::text into v_email from public.ocorrencia o join public.usuario u on u.id = o.autor_id
     where o.id = p_id and u.estado <> 'anonimizada';
    -- Quem avisou sem conta recebe a decisão no endereço do aviso, sempre: não há teto para ela.
    if v_email is null then
      select s.email into v_email from privado.aviso_sem_conta s where s.ocorrencia_id = p_id;
    end if;
    if v_email is null or v_d.email_decisao_em is not null or privado.denuncia_separada(p_id) then
      return null;
    end if;
    -- Vários avisos do mesmo conteúdo, do mesmo endereço, decididos juntos: um e-mail só por dia.
    if exists (select 1 from privado.aviso_sem_conta eu
                 join privado.aviso_sem_conta s on s.identidade = eu.identidade and s.ocorrencia_id <> eu.ocorrencia_id
                  and privado.chave_do_email(s.email) = privado.chave_do_email(eu.email)
                 join privado.denuncia_detalhe x on x.ocorrencia_id = s.ocorrencia_id
                 left join privado.conteudo_escondido k on k.id = x.escondido_id
                where eu.ocorrencia_id = p_id
                  and (x.email_decisao_em at time zone 'America/Sao_Paulo')::date = (privado.agora() at time zone 'America/Sao_Paulo')::date
                  and (k.decisao, k.voltou, x.fora_do_frila_em is null) is not distinct from (v_e.decisao, v_e.voltou, v_d.fora_do_frila_em is null)) then
      return jsonb_build_object('ja_enviada', true);
    end if;
    if v_d.fora_do_frila_em is not null then
      return jsonb_build_object('modelo', 'denuncia_fora', 'para', v_email, 'protocolo', p_id);
    end if;
    if v_e.decisao is null then
      return null;
    end if;
    return jsonb_build_object('modelo', case when v_e.decisao = 'retirar' then 'denuncia_retirado' when v_e.voltou then 'denuncia_mantido' else 'denuncia_apagado' end,
                              'para', v_email, 'protocolo', p_id, 'motivo', v_e.decisao_motivo);
  end if;

  select * into v_e from privado.conteudo_escondido e where e.id = p_id;
  if not found or privado.conteudo_separado(p_id) then
    return null;
  end if;
  if p_tipo = 'conteudo_escondido' then
    -- Decidido ou devolvido antes de o aviso sair, ele perde o sentido.
    if v_e.email_escondido_em is not null or v_e.decisao is not null or v_e.devolvido_em is not null or privado.aviso_segurado(p_id) then
      return null;
    end if;
    v_modelo := 'escondido';
  elsif p_tipo = 'decisao_conteudo' then
    if v_e.decisao is null or v_e.email_decisao_em is not null then
      return null;
    end if;
    if v_e.decisao = 'retirar' then
      v_modelo := 'retirado';
    -- O texto depende de o primeiro aviso ter saído. Se ele ainda está a caminho, espera.
    elsif v_e.email_escondido_em is null and exists (select 1 from pgmq.q_email q
                                                      where q.message ->> 'tipo' = 'conteudo_escondido' and q.message ->> 'escondido_id' = p_id::text) then
      return jsonb_build_object('aguardar', true);
    elsif v_e.email_escondido_em is not null then
      v_modelo := case when v_e.voltou then 'voltou' else 'apagado' end;
    -- Nunca avisado: conta que ficou escondido, se ficou mesmo. Apagado por quem publicou, não há o que contar.
    elsif v_e.voltou and v_e.escondido_em < v_e.decidido_em then
      v_modelo := 'voltou_sem_aviso';
    else
      return null;
    end if;
  else
    return null;
  end if;

  select u.email::text into v_email from public.usuario u where u.id = privado.quem_publicou(v_e.conteudo, v_e.referencia);
  if v_email is null then
    return null;
  end if;
  return jsonb_build_object('modelo', v_modelo, 'para', v_email, 'conteudo', v_e.conteudo, 'regra', case v_modelo when 'retirado' then v_e.regra_aplicada else v_e.regra::text end,
                            'inicio_em', (select v.inicio_em from public.vaga v where v_e.conteudo = 'texto_vaga' and v.id = v_e.referencia))
         || case when v_modelo = 'retirado' then jsonb_build_object('motivo', v_e.decisao_motivo) else '{}'::jsonb end
         -- Escondido por uma pessoa, e não pelo automático: o primeiro aviso não diz "automática".
         || case when v_modelo = 'escondido' and not exists (select 1 from privado.denuncia_detalhe x
                                                              where x.escondido_id = v_e.id and x.automatico = 'escondeu')
                 then '{"por_pessoa": true}'::jsonb else '{}'::jsonb end;
end $function$;
