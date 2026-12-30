-- Denúncia de foto de perfil: com a chave ligada, a foto sai do ar na 1ª denúncia, por qualquer motivo, e volta se a denúncia não se confirmar.
--
-- Decisão do Cauê, 24/12/2026. Desenho: frila-docs, arquitetura/desenho-denuncia-urgente.md, seções 3 e 5 (Back 3). Pareceres J5, J6 e J24.
-- Mesmo caminho dos motivos com prazo em lei (20261224300000): registro, avisos, decisão de uma pessoa em 24 horas e devolução.
--   * Limites do dia de Brasília: 5 conteúdos escondidos por conta, 3 por IP de quem não tem conta. Nos dois motivos com prazo em lei, passar
--     do limite só avisa a equipe. Na foto por outro motivo, também não esconde: a equipe lê em 24 horas.
--   * Má-fé: só uma pessoa da equipe a reconhece, com motivo. Com duas em 90 dias, a denúncia da conta deixa de esconder a foto sozinha nos
--     outros motivos, até 90 dias depois da mais antiga das duas. Nos dois com prazo em lei, nada muda. Quem denunciou recebe o motivo por
--     e-mail, pode contestar, e lê a decisão no arquivo dos seus dados (J33). Nenhuma conta é suspensa por aqui.
--   * No primeiro aviso da foto por motivo comum, um texto só, sem citar regra (J31): ninguém leu ainda, e a regra revelaria o motivo marcado.
--   * O item das Regras da Comunidade sobre crianças e adolescentes entra na lista de quem retira.
--   * Com a chave desligada, tudo segue como antes, inclusive a foto que sai do ar com duas denúncias.
--   * A resposta de `denunciar` não muda, e o contrato também não.
--
-- Volta: privado.mudar_denuncia_urgente(false, '<motivo>'). O que já estava escondido continua à espera da decisão.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

alter table privado.denuncia_detalhe
  add column automatico text constraint denuncia_detalhe_automatico
    check (automatico in ('escondeu', 'ja_escondido', 'ja_mantido', 'limite', 'ma_fe', 'falhou')),
  add column ip         inet,
  add column ma_fe_em   timestamptz,
  add column ma_fe_motivo text,
  add column ma_fe_avisada text constraint denuncia_detalhe_ma_fe_avisada check (ma_fe_avisada in ('reconhecida', 'desfeita')),
  add constraint denuncia_detalhe_ma_fe_com_motivo check (ma_fe_em is null or ma_fe_motivo is not null);
comment on column privado.denuncia_detalhe.automatico is
  'O que o servidor fez sozinho ao receber a denúncia, com a chave ligada: tirou do ar; já estava fora; a equipe já tinha mantido; não tirou, pelo limite do dia ou por má-fé reconhecida; ou não havia o que tirar, ou falhou. Nulo: a chave estava desligada, ou não havia conteúdo a esconder. Nenhum papel do app lê.';
comment on column privado.denuncia_detalhe.ip is
  'Só para quem denuncia sem conta: serve ao limite do dia. Quem passar a gravá-lo traz junto a limpeza de 6 meses.';
comment on column privado.denuncia_detalhe.ma_fe_em is
  'Quando uma pessoa da equipe reconheceu a má-fé desta denúncia. Quem foi está na linha de auditoria. Nulo: não reconhecida, ou desfeita. Denúncia não confirmada não é má-fé.';
comment on column privado.denuncia_detalhe.ma_fe_motivo is
  'O motivo escrito para quem denunciou, o último: por que se reconheceu a má-fé, ou por que se desfez. Vai no e-mail e no arquivo dos dados dessa pessoa. Sai quando a conta dela é limpa.';
comment on column privado.denuncia_detalhe.ma_fe_avisada is 'O último e-mail que saiu para quem denunciou sobre a má-fé.';

alter table privado.conteudo_escondido
  drop constraint conteudo_escondido_regra_aplicada,
  add constraint conteudo_escondido_regra_aplicada
    check ((decisao is distinct from 'retirar' or regra_aplicada is not null)
           and regra_aplicada in ('ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro', 'crianca'));

-- ── 2. As perguntas ───────────────────────────────────────────────────────────

-- Se a decisão da equipe cabe nesta denúncia: motivo com prazo em lei, ou foto de perfil por outro motivo. Desligada a chave, da foto só se
-- decide o que entrou com ela ligada.
create function privado.denuncia_se_decide(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.motivo_urgente(privado.motivo_do_caso(o.id))
         or d.automatico is not null
         or ((d.conteudo = 'foto_perfil' or (d.conteudo is null and o.midia_id is not null))
             and (select c.ligada from privado.denuncia_urgente_chave c where c.unica))
    from public.ocorrencia o
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.id = p_ocorrencia and o.tipo = 'denuncia'
$$;

create function privado.denuncias_de_ma_fe(p_conta uuid)
returns integer language sql stable security definer set search_path to '' as $$
  select count(*)::int
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.autor_id = p_conta and d.ma_fe_em > privado.agora() - interval '90 days'
$$;
comment on function privado.denuncias_de_ma_fe(uuid) is 'Quantas denúncias da conta uma pessoa da equipe reconheceu como má-fé nos últimos 90 dias.';

-- 90 dias depois da mais antiga das duas últimas. Nulo: com menos de duas, ou passado o prazo.
create function privado.sem_automatico_ate(p_conta uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select x.ate
    from (select d.ma_fe_em + interval '90 days' as ate
            from public.ocorrencia o
            join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
           where o.autor_id = p_conta and d.ma_fe_em is not null
           order by d.ma_fe_em desc offset 1 limit 1) x
   where x.ate > privado.agora()
$$;
comment on function privado.sem_automatico_ate(uuid) is
  'Até quando a foto denunciada pela conta por motivo comum não sai do ar sozinha, por duas denúncias de má-fé reconhecidas em 90 dias. Nulo: sai.';

-- ── 3. Esconder pela denúncia ─────────────────────────────────────────────────
-- O conteúdo é travado primeiro, por esconder_conteudo, e só então se lê o que decide. O que não deve valer se desfaz inteiro, com o
-- pedido de e-mail junto. Falhar também desfaz só o esconder: a denúncia fica.
-- Quem chama põe em fila as denúncias de foto da mesma origem antes de gravar a primeira linha: senão, duas juntas contariam uma a menos.

create function privado.esconder_pela_denuncia(p_ocorrencia uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_o          public.ocorrencia%rowtype;
  v_d          privado.denuncia_detalhe%rowtype;
  v_urgente    boolean;
  v_teto       int;
  v_esconderam int;
  v_pediram    int;
  v_freio      text;
  v_id         uuid;
  v_anterior   uuid;
  v_agora_saiu boolean;
  v_fez        text;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia;
  v_urgente := privado.motivo_urgente(v_o.motivo);

  v_teto := case when v_d.ip is null then 5 else 3 end;
  select count(*) filter (where d.automatico = 'escondeu'), count(*) filter (where d.automatico in ('escondeu', 'limite')) into v_esconderam, v_pediram
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia'
     and case when v_d.ip is null then o.autor_id = v_o.autor_id and d.ip is null else d.ip = v_d.ip end
     and o.criada_em >= date_trunc('day', privado.agora() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo';
  -- Os motivos com prazo em lei e o caso separado sempre escondem.
  if not v_urgente and v_d.separada_em is null then
    v_freio := case when v_d.ip is null and privado.sem_automatico_ate(v_o.autor_id) is not null then 'ma_fe'
                    when v_esconderam >= v_teto then 'limite' end;
  end if;

  begin
    v_id := privado.esconder_conteudo(p_ocorrencia);
    if v_id is null then
      v_fez := 'falhou';
    else
      v_agora_saiu := not exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = v_id)
                      and exists (select 1 from privado.conteudo_escondido e where e.id = v_id and not e.original ?| array['ja_oculta', 'ja_escondido']);
      v_anterior := privado.decisao_anterior(p_ocorrencia, v_id);
      v_fez := case when v_anterior is not null then 'ja_mantido' when not v_agora_saiu then 'ja_escondido' else coalesce(v_freio, 'escondeu') end;
      if v_fez in ('ja_mantido', 'limite', 'ma_fe') then
        raise exception 'nao_esconde' using errcode = 'FR001';
      end if;
    end if;
  exception
    when sqlstate 'FR001' then
      v_id := v_anterior;
    when others then
      v_id := null;
      v_fez := 'falhou';
      raise warning 'denuncia: o conteúdo não foi escondido (%)', sqlstate;
  end;
  update privado.denuncia_detalhe d set escondido_id = v_id, automatico = v_fez where d.ocorrencia_id = p_ocorrencia;

  if v_fez = 'limite' then
    perform privado.emitir_alerta('denuncias_de_foto_em_volume', v_pediram + 1);
  elsif v_urgente and v_fez = 'escondeu' and v_esconderam >= v_teto then
    perform privado.emitir_alerta('denuncias_urgentes_em_volume', v_esconderam + 1);
  end if;
  -- Várias contas juntas, cada uma dentro do seu limite: o dia inteiro também tem um número que chama a equipe.
  if v_fez = 'escondeu' then
    select count(*) into v_pediram from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.tipo = 'denuncia' and d.automatico = 'escondeu'
       and o.criada_em >= date_trunc('day', privado.agora() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo';
    if v_pediram >= 10 then
      perform privado.emitir_alerta('denuncias_em_massa', v_pediram);
    end if;
  end if;
  return v_fez;
end $$;
comment on function privado.esconder_pela_denuncia(uuid) is
  'Esconde o que a denúncia indica, com os limites do dia, a má-fé reconhecida e a regra do já analisado, e grava em denuncia_detalhe.automatico o que fez. Não confere a chave nem se há conteúdo a esconder: quem chama é denunciar.';

-- ── 4. Má-fé, por uma pessoa da equipe ────────────────────────────────────────

-- O motivo vai a quem denunciou: não pode trazer contato nem o nome de quem foi denunciado, de quem publicou ou da casa. Uma lista não pega
-- tudo: quem escreve ainda lê o texto pronto antes de confirmar.
create function privado.conferir_motivo_da_ma_fe(p_motivo text, p_ocorrencia uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_motivo text := rtrim(btrim(regexp_replace(p_motivo, '\s+', ' ', 'g')), ' .');
  v_liso   text := ' ' || privado.normalizar(p_motivo) || ' ';
begin
  if v_motivo is null or v_motivo = '' then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if length(v_motivo) > 500 then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  if not privado.texto_sem_contato_ou_pix(v_motivo) then
    perform public.erro(422, 'motivo_revela', 'contato');
  end if;
  if exists (
    select 1
      from public.ocorrencia o
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.conteudo_escondido e on e.id = d.escondido_id
      join public.usuario u on u.id <> o.autor_id
       and (u.id in (o.usuario_id, privado.quem_publicou(e.conteudo, e.referencia)) or u.id in (select m.usuario_id from public.membro_estabelecimento m where m.estabelecimento_id = o.estabelecimento_id))
     cross join lateral regexp_split_to_table(privado.normalizar(u.nome), ' ') n (parte)
     where o.id = p_ocorrencia and length(n.parte) >= 3 and n.parte not in ('das', 'dos') and v_liso like '% ' || n.parte || ' %'
  ) or exists (
    select 1 from public.ocorrencia o join public.estabelecimento c on c.id = o.estabelecimento_id
     where o.id = p_ocorrencia and length(privado.normalizar(c.nome)) >= 3 and v_liso like '% ' || privado.normalizar(c.nome) || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'nome');
  end if;
  return v_motivo;
end $$;

-- O que o e-mail diz a quem denunciou. Nulo: nada a dizer, ou já foi dito.
create function privado.dados_do_email_da_ma_fe(p_ocorrencia uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('modelo', case when d.ma_fe_em is null then 'ma_fe_desfeita' when s.ate is null then 'ma_fe' else 'ma_fe_sem_automatico' end,
                            'para', u.email, 'protocolo', o.id, 'motivo', d.ma_fe_motivo)
         || case when d.ma_fe_em is not null and s.ate is not null then jsonb_build_object('vezes', privado.denuncias_de_ma_fe(o.autor_id), 'ate', s.ate) else '{}'::jsonb end
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join public.usuario u on u.id = o.autor_id and u.estado <> 'anonimizada' and u.email is not null
   cross join lateral (select privado.sem_automatico_ate(o.autor_id) as ate) s
   where o.id = p_ocorrencia and d.ma_fe_motivo is not null
     and case when d.ma_fe_em is null then d.ma_fe_avisada = 'reconhecida' else d.ma_fe_avisada is distinct from 'reconhecida' end
$$;

create function privado.aplicar_ma_fe(ocorrencia_id uuid, motivo text, operador_id uuid, reconhecer boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := aplicar_ma_fe.ocorrencia_id;
  v_op     uuid := aplicar_ma_fe.operador_id;
  v_sim    boolean := coalesce(aplicar_ma_fe.reconhecer, true);
  v_agora  timestamptz := privado.agora();
  v_motivo text;
  v_o      public.ocorrencia%rowtype;
begin
  if v_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'ocorrencia_id');
  end if;
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_sim = exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_id and d.ma_fe_em is not null) then
    return jsonb_build_object('ocorrencia_id', v_id, 'ma_fe', v_sim, 'mudou', false);
  end if;

  if v_sim then
    -- O aviso fala do efeito automático, que só existe com a chave ligada. Desfazer vale sempre.
    if not (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
      perform public.erro(409, 'denuncia_urgente_desligada');
    end if;
    -- Só depois da análise, e nunca na denúncia que a equipe confirmou: retirou o conteúdo, ocultou a vaga ou o texto, ou anulou a falta.
    if v_o.resolvido_em is null then
      perform public.erro(409, 'denuncia_aberta');
    end if;
    if privado.denuncia_separada(v_id) then
      perform public.erro(409, 'caso_separado');
    end if;
    if v_o.resultado is distinct from 'Denúncia analisada e encerrada pela Equipe Frila.'
       or exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id and e.decisao = 'retirar') then
      perform public.erro(409, 'denuncia_confirmada');
    end if;
  end if;
  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);

  insert into privado.denuncia_detalhe as d (ocorrencia_id, ma_fe_em, ma_fe_motivo) values (v_id, case when v_sim then v_agora end, v_motivo)
  on conflict on constraint denuncia_detalhe_pkey do update set ma_fe_em = excluded.ma_fe_em, ma_fe_motivo = excluded.ma_fe_motivo;
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_op, case when v_sim then 'Má-fé reconhecida, denúncia ' else 'Má-fé desfeita, denúncia ' end || v_id || ': ' || v_motivo,
          v_agora, v_agora, 'Registro interno da Equipe Frila.');
  perform pgmq.send('email', jsonb_build_object('tipo', 'ma_fe', 'ocorrencia_id', v_id));
  return jsonb_build_object('ocorrencia_id', v_id, 'ma_fe', v_sim, 'mudou', true, 'em_90_dias', privado.denuncias_de_ma_fe(v_o.autor_id),
                            'sem_automatico_ate', privado.sem_automatico_ate(v_o.autor_id),
                            'emails', coalesce((select jsonb_build_array((x.dados - 'para') || '{"lado": "quem_denunciou"}') from (select privado.dados_do_email_da_ma_fe(v_id) as dados) x where x.dados is not null), '[]'::jsonb));
end $$;

-- Como operacao_decidir_denuncia: aplica, mostra o e-mail e, sem a confirmação daquele resultado, desfaz tudo.
create function privado.operacao_reconhecer_ma_fe(ocorrencia_id uuid, motivo text, operador_id uuid, reconhecer boolean default true, confirmacao text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r      jsonb;
  v_codigo text;
begin
  begin
    v_r := privado.aplicar_ma_fe(operacao_reconhecer_ma_fe.ocorrencia_id, operacao_reconhecer_ma_fe.motivo, operacao_reconhecer_ma_fe.operador_id, operacao_reconhecer_ma_fe.reconhecer);
    if not (v_r ->> 'mudou')::boolean then
      return v_r;
    end if;
    -- A hora muda entre mostrar e confirmar; o dia que a pessoa lê, não.
    v_codigo := left(md5((v_r - 'sem_automatico_ate' - 'emails')::text || coalesce(v_r #>> '{emails,0,motivo}', '') || coalesce(v_r #>> '{emails,0,modelo}', '')
                         || coalesce(((v_r #>> '{emails,0,ate}')::timestamptz at time zone 'America/Sao_Paulo')::date::text, '')), 8);
    if operacao_reconhecer_ma_fe.confirmacao is distinct from v_codigo then
      raise exception 'falta_confirmar' using errcode = 'FR002';
    end if;
  exception when sqlstate 'FR002' then
    return v_r || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end;
  return v_r || jsonb_build_object('confirmada', true);
end $$;
comment on function privado.operacao_reconhecer_ma_fe(uuid, text, uuid, boolean, text) is
  'Uma pessoa da equipe, sem relação com o caso, reconhece a má-fé de uma denúncia já analisada, ou a desfaz (reconhecer falso). O motivo é escrito para quem denunciou, que o recebe por e-mail: sem contato nem o nome de quem foi denunciado. Recusa com a chave desligada, e denúncia aberta, separada ou confirmada de qualquer forma. Sem confirmacao, nada muda: a resposta traz o e-mail que sairia e o código que confirma. Não suspende ninguém: suspender é outra decisão, por privado.operacao_suspender_conta, que avisa a pessoa e abre a contestação. Repetir não muda nada.';

-- As frases do arquivo dos dados de quem denunciou. É decisão sobre um ato da própria pessoa: não diz de quem era a denúncia, nem quem decidiu.
create function privado.ma_fe_no_arquivo(p_usuario uuid)
returns table (em timestamptz, texto text) language sql stable security definer set search_path to '' as $$
  select d.ma_fe_em, format('Em %s, a equipe concluiu que a sua denúncia de protocolo %s foi feita de má-fé. Motivo: %s.',
                            to_char(d.ma_fe_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), upper(left(replace(o.id::text, '-', ''), 8)), d.ma_fe_motivo)
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.autor_id = p_usuario and d.ma_fe_em is not null
  union all
  select privado.agora(), format('Até %s, as fotos que você denunciar por motivo comum esperam a análise da equipe antes de sair do ar.', to_char(x.ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'))
    from (select privado.sem_automatico_ate(p_usuario) as ate) x where x.ate is not null
$$;

-- A limpeza da conta de quem denunciou leva o motivo escrito para ela. A hora fica, sem o texto dizer de quê.
create function privado.limpar_motivo_da_ma_fe()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  update privado.denuncia_detalhe d set ma_fe_motivo = new.motivo where d.ocorrencia_id = new.id and d.ma_fe_motivo is not null;
  return null;
end $$;
create trigger ocorrencia_limpa_motivo_da_ma_fe after update of motivo on public.ocorrencia
  for each row when (new.tipo = 'denuncia' and new.motivo = '[removido por exclusão de conta]' and old.motivo is distinct from new.motivo)
  execute function privado.limpar_motivo_da_ma_fe();

-- ── 5. As funções que mudam numa linha ────────────────────────────────────────

do $troca$
declare
  c_denunciar constant regprocedure := 'public.denunciar(text,uuid,text,text,uuid,uuid,uuid,uuid,text,uuid,text,text,text)';
  c_aplicar   constant regprocedure := 'privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)';
  c_regras    constant text := $a$'golpe', 'dado_de_terceiro')$a$;
  v_alvo  record;
  v_antes text;
  v_ini   int;
  v_fim   int;
begin
  for v_alvo in
    select *
      from (values
        -- Duas denúncias só ocultam a foto, e só pedem a reanálise, com a chave desligada. A contagem continua.
        ('privado.processar_denuncia_midia()'::regprocedure, 1, E'  v_mantida   timestamptz;\n',
         E'  v_mantida   timestamptz;\n  v_ligada    boolean := (select c.ligada from privado.denuncia_urgente_chave c where c.unica);\n'),
        ('privado.processar_denuncia_midia()'::regprocedure, 2, 'coalesce(v_distintas, 0) >= 2', 'not v_ligada and coalesce(v_distintas, 0) >= 2'),

        (c_denunciar, 1, E'  v_escondido uuid;\n', E'  v_escondido uuid;\n  v_ligada    boolean;\n  v_foto      boolean := false;\n  v_fez       text;\n'),
        (c_denunciar, 1, E'  insert into public.ocorrencia (\n',
$b$  -- Com a chave ligada, a foto apontada é o conteúdo da denúncia, em qualquer motivo. O app antigo só diz qual é a foto.
  v_ligada := (select c.ligada from privado.denuncia_urgente_chave c where c.unica);
  if v_ligada and not v_urgente and coalesce(v_conteudo, case when v_midia is not null then 'foto_perfil' end) = 'foto_perfil' then
    v_foto := true;
    v_conteudo := 'foto_perfil';
    -- Uma por vez na mesma conta, antes de qualquer trava de conteúdo: o limite do dia conta certo.
    perform pg_advisory_xact_lock(hashtextextended('denuncia de foto ' || v_uid, 0));
  end if;

  insert into public.ocorrencia (
$b$),

        -- A foto que entrou por este caminho tem o prazo e os e-mails dele, também quando não saiu do ar sozinha.
        ('privado.denuncia_decidir_ate(uuid,interval)'::regprocedure, 1, '           else privado.denuncia_prazo_ate(',
         E'           when d.automatico is not null then o.criada_em + p_prazo\n           else privado.denuncia_prazo_ate('),
        ('privado.dados_do_email(uuid)'::regprocedure, 1, E'  v_decidir timestamptz;\n', E'  v_decidir timestamptz;\n  v_automatico text;\n'),
        ('privado.dados_do_email(uuid)'::regprocedure, 1, 'if v_o.tipo = ''denuncia'' and privado.motivo_urgente(v_o.motivo) then',
         E'select d.automatico into v_automatico from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id;\n  if v_o.tipo = ''denuncia'' and (privado.motivo_urgente(v_o.motivo) or v_automatico is not null) then'),
        -- Só o e-mail da equipe usa: por que a foto não saiu do ar.
        ('privado.dados_do_email(uuid)'::regprocedure, 1, '''conteudo_oculto'', privado.denuncia_esconde(v_o.id)) end',
         E'''conteudo_oculto'', privado.denuncia_esconde(v_o.id)) end\n    || case when v_automatico in (''limite'', ''ma_fe'') then jsonb_build_object(''freio'', v_automatico) else ''{}''::jsonb end'),

        -- A decisão alcança a foto por qualquer motivo. "Não está no Frila" continua só nos motivos com prazo em lei: o texto dele é deles.
        (c_aplicar, 1, E'if not privado.motivo_urgente(privado.motivo_do_caso(v_o.id)) then\n    perform public.erro(422, ''campo_invalido'', ''ocorrencia_id'');\n  end if;\n',
$b$if not coalesce(privado.denuncia_se_decide(v_id), false)
     or (v_decisao = 'fora_do_frila' and not privado.motivo_urgente(privado.motivo_do_caso(v_id))) then
    perform public.erro(422, 'campo_invalido', 'ocorrencia_id');
  end if;
  -- A foto denunciada antes de a chave ligar não tem o conteúdo dito. Trava a foto primeiro, como todo o resto.
  if v_o.midia_id is not null and v_o.resolvido_em is null
     and not exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_id and d.conteudo is not null) then
    perform privado.travar_conteudo('foto_perfil', v_o.midia_id);
    insert into privado.denuncia_detalhe as d (ocorrencia_id, conteudo) values (v_id, 'foto_perfil')
    on conflict on constraint denuncia_detalhe_pkey do update set conteudo = excluded.conteudo where d.conteudo is null;
  end if;
$b$),
        (c_aplicar, 1, c_regras, $b$'golpe', 'dado_de_terceiro', 'crianca')$b$),
        (c_aplicar, 1, E'  if v_e.decisao is null then\n    update privado.conteudo_escondido e\n',
$b$  -- Na dúvida, o caso é separado. Esta regra só vale depois que uma pessoa olhou e disse que não é aquele caso.
  if v_regra = 'crianca' and v_e.decisao is null and v_e.aviso_liberado_em is null then
    perform public.erro(409, 'falta_liberar_o_caso', 'regra');
  end if;

  if v_e.decisao is null then
    update privado.conteudo_escondido e
$b$),

        -- A decisão sobre a má-fé usa a mesma fila e a mesma Edge Function.
        ('privado.dados_do_email_da_decisao(text,uuid)'::regprocedure, 1, E'begin\n  if p_tipo = ''decisao_denuncia'' then\n',
         E'begin\n  if p_tipo = ''ma_fe'' then\n    return privado.dados_do_email_da_ma_fe(p_id);\n  end if;\n  if p_tipo = ''decisao_denuncia'' then\n'),
        ('privado.registrar_email_da_decisao(text,uuid)'::regprocedure, 1, E'  case p_tipo\n',
         E'  case p_tipo\n    when ''ma_fe'' then update privado.denuncia_detalhe d set ma_fe_avisada = case when d.ma_fe_em is null then ''desfeita'' else ''reconhecida'' end where d.ocorrencia_id = p_id;\n'),

        -- Liberada, a foto por qualquer motivo segue para a decisão.
        ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure, 1, 'privado.motivo_urgente(privado.motivo_do_caso(o.id))', 'privado.denuncia_se_decide(o.id)')
      ) t (funcao, vezes, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if (length(v_antes) - length(replace(v_antes, v_alvo.trecho, ''))) <> length(v_alvo.trecho) * v_alvo.vezes then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;

  -- Em `denunciar`, o bloco que escondia passa a ser uma chamada, e as duas variáveis dele saem.
  v_antes := replace(replace(pg_get_functiondef(c_denunciar), E'  v_escondido uuid;\n', ''), E'  v_anterior  uuid;\n', '');
  v_ini := position(E'  if v_urgente and v_conteudo <> ''nenhum'' then\n' in v_antes);
  v_fim := position('  -- O volume por conta vira aviso à equipe.' in v_antes);
  if v_ini = 0 or v_fim < v_ini or md5(substr(v_antes, v_ini, v_fim - v_ini)) <> '002cd88969ce2505e88bcdbc343b122d' then
    raise exception 'denunciar: o bloco que esconde não está como esperado';
  end if;
  execute left(v_antes, v_ini - 1)
    || $b$  if v_ligada and (v_foto or (v_urgente and v_conteudo <> 'nenhum')) then
    v_fez := privado.esconder_pela_denuncia(v_id);
  end if;
  -- Motivo com prazo em lei e conteúdo no ar: a equipe age agora. Um código por denúncia: o teto de um aviso por hora por código não
  -- pode calar a segunda.
  if v_urgente and v_conteudo <> 'nenhum' and coalesce(v_fez, 'falhou') = 'falhou' then
    perform privado.emitir_alerta('denuncia_urgente_' || left(replace(v_id::text, '-', ''), 8), 1);
  end if;

$b$
    || substr(v_antes, v_fim);

  -- As frases da má-fé no arquivo dos dados (20261224300500).
  v_antes := pg_get_functiondef('privado.decisoes_sobre_conteudo(uuid)'::regprocedure);
  if regexp_count(v_antes, 'from linha l\M') <> 1 then
    raise exception 'decisoes_sobre_conteudo: o fim não está como esperado';
  end if;
  execute regexp_replace(v_antes, 'from linha l\M', 'from (select x.em, x.texto from linha x union all select m.em, m.texto from privado.ma_fe_no_arquivo(p_usuario) m) l');

  -- A regra de crianças e adolescentes só entra pela decisão, que confere se alguém olhou o caso. Gravada à parte, ela pularia essa conferência.
  v_antes := pg_get_functiondef('privado.operacao_gravar_regra(uuid,text,uuid)'::regprocedure);
  if regexp_count(v_antes, 'if privado\.regra_da_comunidade\(operacao_gravar_regra\.regra\) is null then') <> 1 then
    raise exception 'operacao_gravar_regra: a conferência da regra não está como esperado';
  end if;
  execute replace(v_antes, 'if privado.regra_da_comunidade(operacao_gravar_regra.regra) is null then', 'if operacao_gravar_regra.regra = ''crianca'' or privado.regra_da_comunidade(operacao_gravar_regra.regra) is null then');
end $troca$;

-- A lista das regras no arquivo dos dados (20261224290000), com a de crianças e adolescentes.
create or replace function privado.regra_da_comunidade(p_chave text)
returns text language sql immutable set search_path to '' as $$
  select case p_chave
           when 'conteudo_intimo'  then 'proíbem nudez, conteúdo sexual e imagem de outra pessoa sem autorização'
           when 'ofensa'           then 'proíbem ofender, ameaçar, assediar ou perseguir qualquer pessoa'
           when 'discriminacao'    then 'proíbem discriminar por sexo, origem, raça, cor, idade, deficiência, estado civil, situação familiar, religião, orientação sexual ou aparência física'
           when 'violencia'        then 'proíbem publicar atos de violência'
           when 'contato'          then 'proíbem inserir dados de contato direto em textos livres'
           when 'golpe'            then 'proíbem pedir adiantamentos financeiros, códigos de verificação, senhas de acesso, dados bancários ou divulgar vagas falsas'
           when 'dado_de_terceiro' then 'proíbem divulgar fotos, documentos ou dados de terceiros sem a expressa e comprovada autorização do titular'
           when 'crianca'          then 'proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes'
         end
$$;

-- ── 6. Quem executa ────────────────────────────────────────────────────────────

comment on function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid, text, uuid, text, text, text) is
  'Registra denúncia contra a outra parte (RF26, RN13, RN15, UC17), opcionalmente ligada a turno, foto, chamada ou vaga, e enfileira o e-mail à Equipe Frila só com o id (RN15). Com a chave ligada, esconde na hora o conteúdo indicado nos motivos conteudo_intimo e violencia_mulher (0.2.139), e a foto de perfil em qualquer motivo, dentro do limite do dia. parece_menor (0.2.141): sim separa o caso. Idempotente pela chave do app. Devolve o Protocolo.';
comment on function privado.operacao_gravar_regra(uuid, text, uuid) is
  'Grava, ou corrige, a regra que a equipe aplicou ao retirar um conteúdo. As chaves são as de privado.regra_da_comunidade, menos crianca, que só entra por privado.operacao_decidir_denuncia. Só o service_role executa.';
comment on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text) is
  'A Equipe Frila decide o conteúdo de uma denúncia urgente, ou a foto de perfil denunciada por qualquer motivo: retirar ou manter, com o motivo concreto que vai aos dois lados, ou fora_do_frila, só nos motivos com prazo em lei, quando não há o que esconder (aí o motivo é só a justificativa interna). Exige operador da equipe sem relação com o caso. outras_ids são as outras denúncias abertas do mesmo conteúdo que a decisão também responde; se faltar alguma, recusa e diz quais. motivo_publico, ao manter: quem decide conferiu que o motivo pode ser lido por quem denunciar o mesmo depois. regra, obrigatória ao retirar: o item da seção 1 das Regras da Comunidade que o conteúdo descumpre, escolhido por quem decide; vai a quem publicou. A regra crianca só depois de o caso ser liberado por privado.operacao_separar_denuncia. Sem confirmacao, nada muda: a resposta traz os e-mails que sairiam e o código que confirma aquele resultado. Com ele, encerra as denúncias e enfileira os e-mails. Repetir não muda nada.';

revoke execute on function privado.denuncia_se_decide(uuid), privado.denuncias_de_ma_fe(uuid), privado.sem_automatico_ate(uuid), privado.esconder_pela_denuncia(uuid),
  privado.conferir_motivo_da_ma_fe(text, uuid), privado.dados_do_email_da_ma_fe(uuid), privado.aplicar_ma_fe(uuid, text, uuid, boolean), privado.ma_fe_no_arquivo(uuid),
  privado.limpar_motivo_da_ma_fe(), privado.operacao_reconhecer_ma_fe(uuid, text, uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function privado.operacao_reconhecer_ma_fe(uuid, text, uuid, boolean, text) to service_role;
