-- Denúncia urgente: uma pessoa da equipe decide o conteúdo escondido, e os dois lados recebem a decisão com o motivo.
--
-- Desenho: frila-docs, arquitetura/desenho-denuncia-urgente.md, seções 5 e 6. Textos: juridico/textos-da-denuncia-urgente.md. Contrato 0.2.141.
--   * privado.operacao_decidir_denuncia: `retirar` ou `manter`, com motivo concreto. Encerra a denúncia pelo caminho de
--     privado.operacao_encerrar_denuncia, que guarda quem decidiu e quando.
--   * Denúncia com conteúdo escondido e sem decisão não se encerra, venha de onde vier o encerramento.
--   * Quem decide vê antes os e-mails como vão sair, e confirma. Sem a confirmação, nada muda.
--   * O que a equipe já analisou e manteve só se esconde de novo com fato novo. Sem ele, a denúncia espera a leitura da equipe, e quem
--     denunciou pode receber na hora a decisão anterior, se quem decidiu disse que o motivo pode ser lido por qualquer pessoa.
--   * No lugar do texto escondido fica uma frase que vale antes e depois da decisão: "Texto não disponível".
--   * O texto do perfil que a pessoa apagou durante a análise não volta.
--   * `denunciar` ganha `parece_menor` (sim, nao, nao_sei), opcional. "sim" já nasce separado: a equipe é avisada na hora, quem publicou não
--     recebe nada e quem denunciou recebe um recibo neutro. "nao_sei" ou em branco: o aviso a quem publicou espera uma pessoa olhar.
--   * privado.operacao_separar_denuncia: a equipe separa o caso com roteiro próprio (criança ou adolescente) ou diz que não é, e o aviso sai.
--   * A condição `decisao` se cumpre quando a Edge Function enviar-email que sabe mandar estes e-mails roda pela primeira vez.
--   * A fila de e-mail continua só com o tipo e o id. Quem publicou lê a regra e o motivo da decisão, nunca que houve denúncia.
--   * Com a chave de privado.denuncia_urgente_chave desligada, nada se esconde e nenhum destes e-mails nasce.
--
-- Volta: privado.mudar_denuncia_urgente(false, '<motivo>'). O que já estava escondido continua à espera da decisão.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

alter table privado.conteudo_escondido
  add column regra              public.motivo_denuncia,
  add column regra_aplicada     text,
  add column apagado            text[] not null default '{}',
  add column decisao            text,
  add column decisao_motivo     text,
  add column decidido_em        timestamptz,
  add column motivo_publico     boolean not null default false,
  add column decidido_por       uuid references public.usuario (id) on delete set null,
  add column impressao          text,
  add column voltou             boolean,
  add column aviso_liberado_em  timestamptz,
  add column email_escondido_em timestamptz,
  add column email_decisao_em   timestamptz,
  add constraint conteudo_escondido_decisao
    check (decisao in ('retirar', 'manter') and num_nulls(decisao, decisao_motivo, decidido_em) in (0, 3)),
  add constraint conteudo_escondido_regra_aplicada
    check ((decisao is distinct from 'retirar' or regra_aplicada is not null)
           and regra_aplicada in ('ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro'));
comment on column privado.conteudo_escondido.regra_aplicada is 'O item da seção 1 das Regras da Comunidade que a equipe escolheu ao retirar. É o que quem publicou lê, e nunca o motivo marcado por quem denunciou.';
comment on column privado.conteudo_escondido.regra is 'O motivo do caso. Escolhe a frase do primeiro aviso a quem publicou, que é automático e sai antes de alguém ler. O motivo em si nunca sai para ele.';
comment on column privado.conteudo_escondido.apagado is 'Textos do perfil que a pessoa apagou enquanto o conteúdo estava escondido: não voltam.';
comment on column privado.conteudo_escondido.motivo_publico is 'Quem decidiu conferiu que o motivo não cita alguém nem algo que só aquela denúncia contou: pode ser lido por quem denunciar o mesmo depois.';
comment on column privado.conteudo_escondido.impressao is 'Resumo sha256 do conteúdo decidido, para saber se ele mudou. Não traz o texto.';
comment on column privado.conteudo_escondido.voltou is 'Se, decidido manter, o conteúdo ficou mesmo no ar. Falso quando quem publicou já o tinha apagado ou trocado.';

comment on column privado.conteudo_escondido.aviso_liberado_em is 'Quando uma pessoa da equipe olhou e liberou o aviso a quem publicou, segurado enquanto alguém que denunciou não disse que é pessoa adulta.';
comment on column privado.conteudo_escondido.email_escondido_em is 'A hora em que quem publicou foi avisado de que o conteúdo saiu do ar.';

alter table privado.denuncia_detalhe
  add column parece_menor     text constraint denuncia_detalhe_parece_menor check (parece_menor in ('sim', 'nao', 'nao_sei')),
  add column separada_em      timestamptz,
  add column fora_do_frila_em timestamptz,
  add column email_decisao_em timestamptz;
-- Com conteúdo escondido, o arquivo dos dados não pode mostrar a falta dele. Quem o prepara para isso cumpre a condição, na migração própria.
insert into privado.denuncia_urgente_condicao (codigo, o_que) values ('arquivo', 'O arquivo dos dados não deixa ver que um conteúdo está escondido');

comment on column privado.denuncia_detalhe.separada_em is 'Desde quando o caso segue o roteiro próprio, fora dos e-mails e da decisão comum. Vale para todas as denúncias do mesmo conteúdo.';
comment on column privado.denuncia_detalhe.parece_menor is 'A resposta de quem denuncia a "A pessoa que aparece no conteúdo parece ter menos de 18 anos?". Nulo: não respondeu.';
comment on column privado.denuncia_detalhe.fora_do_frila_em is 'Quando a equipe concluiu que o conteúdo apontado não está no Frila.';

-- ── 2. As perguntas ───────────────────────────────────────────────────────────

-- Quem denunciou pode excluir a conta com o caso aberto, e a limpeza troca o motivo da denúncia. O caso continua com o motivo dele, que vem
-- da guarda da apuração (20261224254000) ou do conteúdo escondido.
create function privado.motivo_do_caso(p_ocorrencia uuid)
returns text language sql stable security definer set search_path to '' as $$
  select case when o.motivo <> '[removido por exclusão de conta]' then o.motivo
              else coalesce((select g.dados ->> 'motivo' from privado.guarda_da_apuracao g where g.origem = 'ocorrencia' and g.origem_id = o.id),
                            (select e.regra::text from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = o.id)) end
    from public.ocorrencia o
   where o.id = p_ocorrencia
$$;
comment on function privado.motivo_do_caso(uuid) is 'O motivo da denúncia, também depois que quem denunciou excluiu a conta e a limpeza passou.';

create function privado.denuncia_espera_decisao(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d
                   join privado.conteudo_escondido e on e.id = d.escondido_id
                  where d.ocorrencia_id = p_ocorrencia and e.devolvido_em is null and e.decisao is null)
$$;
comment on function privado.denuncia_espera_decisao(uuid) is 'Verdadeiro enquanto o conteúdo que a denúncia tirou do ar espera a decisão da equipe.';

-- A denúncia que só repetiu a de um conteúdo já mantido: não escondeu nada, e espera a leitura da equipe.
create function privado.denuncia_de_conteudo_mantido(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d
                   join privado.conteudo_escondido e on e.id = d.escondido_id
                  where d.ocorrencia_id = p_ocorrencia and e.decisao = 'manter' and e.voltou)
$$;

-- O motivo que responde na hora a denúncia repetida, ou nulo: aí ela recebe só o recebimento. Exige que quem denunciou tenha dito quem é e
-- que a pessoa do conteúdo é adulta, e que o conteúdo continue no ar.
create function privado.motivo_da_resposta_pronta(p_ocorrencia uuid)
returns text language sql stable security definer set search_path to '' as $$
  select e.decisao_motivo
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join privado.conteudo_escondido e on e.id = d.escondido_id
   where o.id = p_ocorrencia and o.resolvido_em is null
     and e.decisao = 'manter' and e.voltou and e.motivo_publico
     and d.papel is not null and d.parece_menor = 'nao' and d.separada_em is null
     and not exists (select 1 from privado.conteudo_escondido x where x.conteudo = e.conteudo and x.referencia = e.referencia and x.devolvido_em is null)
     and (e.conteudo <> 'foto_perfil' or exists (select 1 from privado.midia m where m.id = e.referencia and m.estado = 'aprovada'))
$$;

create function privado.conteudo_separado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = p_escondido and d.separada_em is not null)
$$;

create function privado.denuncia_separada(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d
                  where d.ocorrencia_id = p_ocorrencia and (d.separada_em is not null or privado.conteudo_separado(d.escondido_id)))
$$;

-- O aviso a quem publicou sai na hora só quando todos os que denunciaram disseram que é pessoa adulta. Senão, espera a equipe olhar.
create function privado.aviso_segurado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.conteudo_escondido e join privado.denuncia_detalhe d on d.escondido_id = e.id
                  where e.id = p_escondido and e.aviso_liberado_em is null and e.email_escondido_em is null and e.decisao is null
                    and d.parece_menor is distinct from 'nao')
$$;

-- O alerta leva só o começo do protocolo. O texto do e-mail diz quem chamar.
create function privado.avisar_caso_separado(p_ocorrencia uuid)
returns void language sql security definer set search_path to '' as $$
  select privado.emitir_alerta('caso_separado_' || left(replace(p_ocorrencia::text, '-', ''), 8), 1)
$$;

-- O resumo do que foi escondido. Lê o registro, que ainda tem o original. Nulo quando a equipe já tinha ocultado o texto à mão.
create function privado.impressao_do_escondido(p_id uuid)
returns text language sql stable security definer set search_path to '' as $$
  select encode(sha256(convert_to(jsonb_build_array(e.conteudo, e.referencia, e.original - 'ja_oculta',
                         (select jsonb_build_array(t.responsavel_local, t.traje, t.observacoes) from privado.texto_da_vaga_ocultado t
                           where e.conteudo = 'texto_vaga' and t.vaga_id = e.referencia))::text, 'UTF8')), 'hex')
    from privado.conteudo_escondido e
   where e.id = p_id and not e.original ? 'ja_escondido'
$$;

-- A decisão de manter que ainda vale para o conteúdo desta denúncia, ou nulo quando há fato novo. Só pergunta sobre o que acabou de sair
-- do ar por causa dela: conteúdo que outra denúncia já tinha escondido, ou que já estava fora do ar, segue para a decisão.
create function privado.decisao_anterior(p_ocorrencia uuid, p_escondido uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  with decididas as (
    select k.id, k.decidido_em
      from privado.conteudo_escondido n
      join privado.conteudo_escondido k on k.conteudo = n.conteudo and k.referencia = n.referencia
     where n.id = p_escondido and not n.original ? 'ja_oculta'
       and not exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = n.id)
       and k.decisao = 'manter' and k.voltou and k.impressao = privado.impressao_do_escondido(n.id)
  ), anteriores as (
    select k.id, k.decidido_em, privado.motivo_do_caso(o.id) as motivo, o.autor_id, d.papel
      from decididas k
      join privado.denuncia_detalhe d on d.escondido_id = k.id
      join public.ocorrencia o on o.id = d.ocorrencia_id
  )
  select a.id
    from anteriores a
    join public.ocorrencia o on o.id = p_ocorrencia and o.motivo = a.motivo
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   -- Quem representa a pessoa exposta avisa por ela. O caso separado sempre esconde.
   where d.separada_em is null
     and (d.papel is null or d.papel = 'outra_pessoa'
          or exists (select 1 from anteriores x where x.autor_id = o.autor_id and x.papel in ('vitima', 'representante')))
   order by a.decidido_em desc
   limit 1
$$;
comment on function privado.decisao_anterior(uuid, uuid) is
  'O registro de privado.conteudo_escondido com a decisão de manter que ainda vale para o conteúdo desta denúncia. Nulo: há fato novo, e o conteúdo fica escondido até outra decisão.';

-- Quem recebe os e-mails de quem publicou: quem escreveu; no conteúdo da casa, se essa pessoa saiu, quem administra há mais tempo.
create function privado.quem_publicou(p_conteudo text, p_referencia uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  with publicado (autor, casa) as (
    select m.dono_usuario_id, m.estabelecimento_id from privado.midia m where p_conteudo = 'foto_perfil' and m.id = p_referencia
    union all
    select p.usuario_id, null from public.profissional p where p_conteudo = 'texto_perfil' and p.id = p_referencia
    union all
    select v.publicado_por, v.estabelecimento_id from public.vaga v where p_conteudo = 'texto_vaga' and v.id = p_referencia
    union all
    select c.criada_por, c.estabelecimento_id from public.chamada c where p_conteudo = 'recado_chamada' and c.id = p_referencia
    union all
    -- O motivo do profissional é só dele: a casa daquele turno pode ser quem denunciou.
    select o.autor_id, case when r.usuario_id is distinct from o.autor_id then v.estabelecimento_id end
      from public.ocorrencia o
      join public.posicao p on p.id = o.posicao_id
      join public.vaga v on v.id = p.vaga_id
      left join public.profissional r on r.id = p.profissional_id
     where p_conteudo = 'motivo_cancelamento' and o.id = p_referencia
  )
  select u.id
    from (select p.autor as id, 0 as ordem, null::timestamptz as desde from publicado p
           where p.casa is null or exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = p.casa and m.usuario_id = p.autor)
          union all
          select m.usuario_id, 1, m.criado_em from publicado p
            join public.membro_estabelecimento m on m.estabelecimento_id = p.casa and m.papel = 'administrador') c
    join public.usuario u on u.id = c.id and u.estado <> 'anonimizada' and u.email is not null
   order by c.ordem, c.desde, u.id
   limit 1
$$;

-- ── 3. O que o motivo da decisão não pode dizer ───────────────────────────────
-- O mesmo motivo vai aos dois lados. A recusa diz o tipo do problema, e nunca o trecho. Do relato, não pode copiar seis palavras seguidas:
-- menos que isso é coincidência ao descrever a mesma coisa.

create function privado.conferir_motivo_da_decisao(p_motivo text, p_ocorrencias uuid[])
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
  -- Uma lista de palavras não pega tudo: quem decide ainda lê o texto pronto antes de confirmar.
  if v_liso ~ ' (denunci|vitima|queix|notific|report(ad|ou|aram)|reclam(ou|aram|ac)|avis(ou|aram|ad[oa])|pedi(u|ram) )'
     or v_liso ~ 'receb(emos|eu) (um |uma |o |a |seu )?(aviso|pedido|relato)|(mulher|pessoa|moca|menina|homem) expost|violencia contra (a )?mulher' then
    perform public.erro(422, 'motivo_revela', 'denuncia');
  end if;
  if not privado.texto_sem_contato_ou_pix(v_motivo) then
    perform public.erro(422, 'motivo_revela', 'contato');
  end if;
  -- As pessoas, por qualquer parte do nome; as casas, pelo nome inteiro.
  if exists (
    select 1
      from public.ocorrencia o
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.conteudo_escondido e on e.id = d.escondido_id
      join public.usuario u on u.id in (o.autor_id, o.usuario_id, privado.quem_publicou(e.conteudo, e.referencia))
     cross join lateral regexp_split_to_table(privado.normalizar(u.nome), ' ') n (parte)
     where o.id = any (p_ocorrencias) and length(n.parte) >= 3 and n.parte not in ('das', 'dos') and v_liso like '% ' || n.parte || ' %'
  ) or exists (
    select 1
      from public.ocorrencia o
      join public.estabelecimento c on c.id = o.estabelecimento_id
        or c.id in (select m.estabelecimento_id from public.membro_estabelecimento m where m.usuario_id = o.autor_id)
     where o.id = any (p_ocorrencias) and length(privado.normalizar(c.nome)) >= 3 and v_liso like '% ' || privado.normalizar(c.nome) || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'nome');
  end if;
  if exists (
    select 1
      from public.ocorrencia o
     cross join lateral (select regexp_split_to_array(privado.normalizar(o.relato), ' ') as p) w
     cross join lateral generate_series(1, cardinality(w.p) - 5) n
     where o.id = any (p_ocorrencias) and v_liso like '% ' || array_to_string(w.p[n:n + 5], ' ') || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'relato');
  end if;
  return v_motivo;
end $$;
comment on function privado.conferir_motivo_da_decisao(text, uuid[]) is
  'Devolve o motivo da decisão pronto para o e-mail, ou recusa: vazio, curto, longo, ou com algo que revele a denúncia, um contato, o nome de alguém do caso ou o relato.';

-- ── 4. Decidir ────────────────────────────────────────────────────────────────

create function privado.exigir_equipe_sem_relacao(p_operador uuid, p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)
     or privado.tem_relacao_com_a_denuncia(p_ocorrencia, p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

-- Trava o conteúdo antes do registro, na mesma ordem e com a mesma força de esconder e devolver.
create function privado.travar_conteudo(p_conteudo text, p_referencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  case p_conteudo
    when 'foto_perfil'         then perform 1 from privado.midia m where m.id = p_referencia for no key update;
    when 'texto_perfil'        then perform 1 from public.profissional p where p.id = p_referencia for no key update;
    when 'texto_vaga'          then perform 1 from public.vaga v where v.id = p_referencia for no key update;
    when 'recado_chamada'      then perform 1 from public.chamada c where c.id = p_referencia for no key update;
    when 'motivo_cancelamento' then perform 1 from public.ocorrencia o where o.id = p_referencia for no key update;
  end case;
end $$;

-- Se o que se guardou está no ar agora. Recebe a linha de antes da devolução, que ainda tem o original.
create function privado.conteudo_no_ar(p_antes privado.conteudo_escondido)
returns boolean language sql stable security definer set search_path to '' as $$
  select case p_antes.conteudo
    when 'foto_perfil' then exists (select 1 from privado.midia m where m.id = p_antes.referencia and m.estado = 'aprovada')
    when 'texto_perfil' then exists (
      select 1 from public.profissional p
       where p.id = p_antes.referencia
         and (p.apresentacao = p_antes.original ->> 'apresentacao' or p.onde_trabalhei = p_antes.original ->> 'onde_trabalhei'
              or to_jsonb(p.cursos) = p_antes.original -> 'cursos'
              or exists (select 1 from public.profissional_servico s
                          where s.profissional_id = p.id
                            and (s.descricao_pacote = p_antes.original -> 'servicos' -> s.funcao_id::text ->> 'descricao_pacote'
                                 or s.inclui = p_antes.original -> 'servicos' -> s.funcao_id::text ->> 'inclui'))))
    when 'texto_vaga' then exists (
      select 1 from public.vaga v
        left join public.evento e on e.id = v.evento_id
       where v.id = p_antes.referencia
         and case when p_antes.original ? 'texto' then v.responsavel_local not in ('Texto não disponível', '[removido pela moderação]', '[removido por exclusão de conta]', 'Expurgado (LGPD)')
                  else e.nome = p_antes.original ->> 'evento_nome' end)
    when 'recado_chamada' then exists (select 1 from public.chamada c where c.id = p_antes.referencia and c.recado = p_antes.original ->> 'recado')
    when 'motivo_cancelamento' then exists (select 1 from public.ocorrencia o where o.id = p_antes.referencia and o.motivo = p_antes.original ->> 'motivo')
  end
$$;

create function privado.aplicar_decisao(ocorrencia_id uuid, decisao text, motivo text, operador_id uuid, outras_ids uuid[], motivo_publico boolean, regra text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id      uuid := aplicar_decisao.ocorrencia_id;
  v_decisao text := btrim(aplicar_decisao.decisao);
  v_op      uuid := aplicar_decisao.operador_id;
  v_regra   text := nullif(btrim(aplicar_decisao.regra), '');
  v_todas   uuid[];
  v_motivo  text;
  v_o       public.ocorrencia%rowtype;
  v_e       privado.conteudo_escondido%rowtype;
  v_d       privado.denuncia_detalhe%rowtype;
  v_faltam  text;
  v_alvo    uuid;
begin
  if v_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'ocorrencia_id');
  end if;
  if v_decisao is null or v_decisao not in ('retirar', 'manter', 'fora_do_frila') then
    perform public.erro(422, 'campo_invalido', 'decisao');
  end if;
  -- Quem retira diz qual regra o conteúdo descumpre. Nas outras decisões, não há regra a dizer.
  if v_decisao = 'retirar' and v_regra is null then
    perform public.erro(422, 'campo_obrigatorio', 'regra');
  end if;
  if v_regra is not null and (v_decisao <> 'retirar' or v_regra not in ('ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro')) then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  v_todas := array(select distinct x from unnest(array_append(coalesce(aplicar_decisao.outras_ids, '{}'), v_id)) x where x is not null order by x);
  foreach v_alvo in array v_todas loop
    select * into v_o from public.ocorrencia o where o.id = v_alvo and o.tipo = 'denuncia';
    if not found then
      perform public.erro(404, 'nao_encontrado', case when v_alvo = v_id then 'ocorrencia_id' else 'outras_ids' end);
    end if;
    perform privado.exigir_equipe_sem_relacao(v_op, v_alvo);
  end loop;
  select * into v_o from public.ocorrencia o where o.id = v_id;
  if not privado.motivo_urgente(privado.motivo_do_caso(v_o.id)) then
    perform public.erro(422, 'campo_invalido', 'ocorrencia_id');
  end if;

  -- O conteúdo primeiro, o registro depois, e só então a leitura do que decide.
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id;
  if found then
    perform privado.travar_conteudo(v_e.conteudo, v_e.referencia);
    perform 1 from privado.conteudo_escondido e where e.id = v_e.id for no key update;
  end if;
  select * into v_o from public.ocorrencia o where o.id = v_id;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  select * into v_e from privado.conteudo_escondido e where e.id = v_d.escondido_id;

  if v_o.resolvido_em is not null then
    if v_d.fora_do_frila_em is not null then
      v_e.decisao := 'fora_do_frila';
      v_e.decidido_em := v_d.fora_do_frila_em;
    end if;
    if v_e.decisao = v_decisao then
      return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_decidida', true, 'decisao', v_e.decisao, 'decidida_em', v_e.decidido_em);
    end if;
    perform public.erro(409, case when v_e.decisao is null then 'denuncia_encerrada' else 'denuncia_ja_decidida' end);
  end if;
  if privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_separado');
  end if;

  -- "Não está no Frila" só vale quando não há mesmo o que esconder. O nome do perfil sempre está.
  if v_decisao = 'fora_do_frila' then
    if cardinality(v_todas) > 1 then
      perform public.erro(422, 'campo_invalido', 'outras_ids');
    end if;
    if not (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
      perform public.erro(409, 'denuncia_urgente_desligada');
    end if;
    if v_d.conteudo = 'nome' or privado.esconder_conteudo(v_id) is not null then
      perform public.erro(409, 'conteudo_no_frila');
    end if;
    if (privado.operacao_encerrar_denuncia(v_id, aplicar_decisao.motivo, v_op) ->> 'ja_estava_encerrada')::boolean then
      perform public.erro(409, 'denuncia_ja_decidida');
    end if;
    update privado.denuncia_detalhe d set fora_do_frila_em = privado.agora(), email_decisao_em = null where d.ocorrencia_id = v_id;
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', v_id));
    return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_decidida', false, 'decisao', v_decisao, 'decidida_em', privado.agora(),
                              'denuncias_encerradas', to_jsonb(v_todas), 'conteudo_no_ar', false, 'emails', privado.emails_da_decisao(null, v_todas));
  end if;

  -- Com o conteúdo no ar, decidir é esconder primeiro: uma coisa só, com o mesmo registro.
  if v_e.id is null or v_e.devolvido_em is not null then
    if not (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
      perform public.erro(409, 'denuncia_urgente_desligada');
    end if;
    v_alvo := privado.esconder_conteudo(v_id);
    if v_alvo is null then
      perform public.erro(422, 'sem_conteudo_para_decidir');
    end if;
    -- Esconder esperou a vez: outra pessoa pode ter decidido esta denúncia enquanto isso.
    if exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is not null) then
      perform public.erro(409, 'denuncia_ja_decidida');
    end if;
    update privado.denuncia_detalhe d set escondido_id = v_alvo, email_decisao_em = null where d.ocorrencia_id = v_id;
    select * into v_e from privado.conteudo_escondido e where e.id = v_alvo for no key update;
    if privado.conteudo_separado(v_e.id) then
      perform public.erro(409, 'caso_separado');
    end if;
  end if;

  if v_e.decisao is not null and v_decisao = 'manter' then
    perform public.erro(409, 'conteudo_ja_decidido');
  end if;
  if v_e.original ? 'ja_escondido' and v_decisao = 'manter' then
    -- O texto que a equipe ocultou à mão só volta pela mão dela.
    perform public.erro(409, 'texto_ocultado_pela_equipe');
  end if;

  -- Ninguém fica sem leitura: a decisão responde só as denúncias que quem decide disse ter lido.
  if exists (select 1 from unnest(v_todas) x where not exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = x and d.escondido_id = v_e.id)) then
    perform public.erro(422, 'campo_invalido', 'outras_ids');
  end if;
  select string_agg(o.id::text, ', ' order by o.criada_em, o.id) into v_faltam
    from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
   where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> all (v_todas);
  if v_faltam is not null then
    perform public.erro(409, 'outras_denuncias_abertas', v_faltam);
  end if;
  v_motivo := privado.conferir_motivo_da_decisao(aplicar_decisao.motivo, v_todas);

  if v_e.decisao is null then
    update privado.conteudo_escondido e
       set decisao = v_decisao, decisao_motivo = v_motivo, regra_aplicada = v_regra, decidido_em = privado.agora(), decidido_por = v_op,
           regra = privado.motivo_do_caso(v_o.id)::public.motivo_denuncia, impressao = privado.impressao_do_escondido(e.id),
           motivo_publico = v_decisao = 'manter' and coalesce(aplicar_decisao.motivo_publico, false)
     where e.id = v_e.id
    returning * into v_e;
    if v_decisao = 'manter' then
      perform privado.devolver_conteudo(v_e.id);
      v_e.original := v_e.original - v_e.apagado;
      update privado.conteudo_escondido e set voltou = privado.conteudo_no_ar(v_e) where e.id = v_e.id returning e.voltou into v_e.voltou;
    end if;
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_conteudo', 'escondido_id', v_e.id));
  end if;

  foreach v_alvo in array v_todas loop
    if exists (select 1 from public.ocorrencia o where o.id = v_alvo and o.resolvido_em is null) then
      perform privado.operacao_encerrar_denuncia(v_alvo, case v_decisao when 'retirar' then 'conteúdo retirado. ' else 'conteúdo mantido. ' end || v_motivo, v_op);
      perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', v_alvo));
    end if;
  end loop;

  return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_decidida', false, 'decisao', v_e.decisao, 'decidida_em', v_e.decidido_em,
                            'denuncias_encerradas', to_jsonb(v_todas), 'conteudo_no_ar', coalesce(v_e.voltou, false),
                            'motivo_publico', v_e.motivo_publico, 'regra', v_e.regra_aplicada, 'emails', privado.emails_da_decisao(v_e.id, v_todas));
end $$;

-- Aplica, monta os e-mails e, sem a confirmação daquele resultado exato, desfaz tudo. Mudou o motivo, as denúncias ou o que cada lado vai
-- ler: o código muda, e a operação mostra de novo.
create function privado.operacao_decidir_denuncia(ocorrencia_id uuid, decisao text, motivo text, operador_id uuid, outras_ids uuid[] default '{}',
                                                  confirmacao text default null, motivo_publico boolean default false, regra text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r      jsonb;
  v_codigo text;
begin
  begin
    v_r := privado.aplicar_decisao(operacao_decidir_denuncia.ocorrencia_id, operacao_decidir_denuncia.decisao, operacao_decidir_denuncia.motivo,
                                   operacao_decidir_denuncia.operador_id, operacao_decidir_denuncia.outras_ids, operacao_decidir_denuncia.motivo_publico,
                                   operacao_decidir_denuncia.regra);
    if (v_r ->> 'ja_estava_decidida')::boolean then
      return v_r;
    end if;
    v_codigo := left(md5((v_r - 'decidida_em')::text), 8);
    if operacao_decidir_denuncia.confirmacao is distinct from v_codigo then
      raise exception 'falta_confirmar' using errcode = 'FR002';
    end if;
  exception when sqlstate 'FR002' then
    return (v_r - 'decidida_em') || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end;
  return v_r || jsonb_build_object('confirmada', true);
end $$;
comment on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text) is
  'A Equipe Frila decide o conteúdo de uma denúncia urgente: retirar ou manter, com o motivo concreto que vai aos dois lados, ou fora_do_frila, quando não há o que esconder (aí o motivo é só a justificativa interna). Exige operador da equipe sem relação com o caso. outras_ids são as outras denúncias abertas do mesmo conteúdo que a decisão também responde; se faltar alguma, recusa e diz quais. motivo_publico, ao manter: quem decide conferiu que o motivo pode ser lido por quem denunciar o mesmo depois. regra, obrigatória ao retirar: o item da seção 1 das Regras da Comunidade que o conteúdo descumpre, escolhido por quem decide; vai a quem publicou. Sem confirmacao, nada muda: a resposta traz os e-mails que sairiam e o código que confirma aquele resultado. Com ele, encerra as denúncias e enfileira os e-mails. Repetir não muda nada.';

-- ── 5. O caso com roteiro próprio ─────────────────────────────────────────────

create function privado.operacao_separar_denuncia(ocorrencia_id uuid, justificativa text, operador_id uuid, separar boolean default true)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := operacao_separar_denuncia.ocorrencia_id;
  v_just   text := btrim(operacao_separar_denuncia.justificativa);
  v_op     uuid := operacao_separar_denuncia.operador_id;
  v_separa boolean := coalesce(operacao_separar_denuncia.separar, true);
  v_agora  timestamptz := privado.agora();
  v_e      privado.conteudo_escondido%rowtype;
  v_muda   boolean;
  v_segura boolean;
begin
  if v_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'ocorrencia_id');
  end if;
  if v_just is null or v_just = '' then
    perform public.erro(422, 'campo_obrigatorio', 'justificativa');
  end if;
  if length(v_just) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if not exists (select 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia') then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);

  -- Separar é uma pessoa agindo: esconde sempre, com a chave ligada ou não, e também a foto denunciada por motivo comum.
  if v_separa and not privado.denuncia_esconde(v_id) then
    -- Só na denúncia sem conteúdo dito, que ninguém decide: nas outras, a primeira trava é a do conteúdo.
    insert into privado.denuncia_detalhe as d (ocorrencia_id, conteudo)
    select o.id, 'foto_perfil' from public.ocorrencia o
     where o.id = v_id and o.midia_id is not null
       and not exists (select 1 from privado.denuncia_detalhe x where x.ocorrencia_id = o.id and x.conteudo is not null)
    on conflict on constraint denuncia_detalhe_pkey do update set conteudo = excluded.conteudo;
    -- Falhar ao esconder não desfaz a separação: os e-mails ficam seguros, e a resposta avisa.
    begin
      v_e.id := privado.esconder_conteudo(v_id);
    exception when others then
      v_e.id := null;
      raise warning 'separar: o conteúdo não foi escondido (%)', sqlstate;
    end;
  else
    select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id;
    if found then
      perform privado.travar_conteudo(v_e.conteudo, v_e.referencia);
      select * into v_e from privado.conteudo_escondido e where e.id = v_e.id;
    end if;
  end if;

  -- Quem encerra ao mesmo tempo espera aqui, e depois lê a separação.
  perform 1 from public.ocorrencia o where o.id = v_id for no key update;
  v_segura := privado.aviso_segurado(v_e.id);
  v_muda := v_separa <> privado.denuncia_separada(v_id) or (not v_separa and v_segura);
  if v_separa then
    insert into privado.denuncia_detalhe as d (ocorrencia_id, escondido_id, separada_em) values (v_id, v_e.id, v_agora)
    on conflict on constraint denuncia_detalhe_pkey do update
      set separada_em = coalesce(d.separada_em, excluded.separada_em), escondido_id = coalesce(excluded.escondido_id, d.escondido_id);
  else
    update privado.denuncia_detalhe d set separada_em = null where d.ocorrencia_id = v_id or d.escondido_id = v_e.id;
    -- Escondido só pela separação, sem denúncia aberta que se possa decidir: volta.
    if v_e.decisao is null and not exists (select 1 from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                                            where d.escondido_id = v_e.id and o.resolvido_em is null and privado.motivo_urgente(privado.motivo_do_caso(o.id))) then
      perform privado.devolver_conteudo(v_e.id);
    end if;
    -- Alguém olhou: sai agora o que a separação segurou. Pedido sem nada devido se arquiva sozinho.
    if v_muda then
      update privado.conteudo_escondido e set aviso_liberado_em = coalesce(e.aviso_liberado_em, v_agora) where e.id = v_e.id;
      perform pgmq.send('email', jsonb_build_object('tipo', p.tipo, 'escondido_id', v_e.id))
         from (values ('conteudo_escondido', privado.denuncia_espera_decisao(v_id)), ('decisao_conteudo', v_e.decisao is not null)) p (tipo, deve)
        where p.deve;
      perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', d.ocorrencia_id))
         from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
        where (d.ocorrencia_id = v_id or d.escondido_id = v_e.id) and o.resolvido_em is not null and d.email_decisao_em is null;
    end if;
  end if;
  if v_muda then
    insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
    values ('suporte', v_op, case when v_separa then 'Caso separado, denúncia ' else 'Caso visto, segue o caminho comum, denúncia ' end || v_id || ': ' || v_just,
            v_agora, v_agora, 'Registro interno da Equipe Frila.');
    if v_separa then
      perform privado.avisar_caso_separado(v_id);
    end if;
  end if;

  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id;
  return jsonb_build_object(
      'ocorrencia_id', v_id, 'separada', v_separa, 'mudou', v_muda, 'conteudo_oculto', privado.denuncia_esconde(v_id),
      'quem_publicou_avisado_em', coalesce(v_e.email_escondido_em, v_e.email_decisao_em),
      'quem_denunciou', (select jsonb_agg(jsonb_build_object('ocorrencia_id', o.id, 'recebimento_em', o.email_autor_em, 'decisao_em', d.email_decisao_em) order by o.criada_em, o.id)
                           from public.ocorrencia o left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                          where o.id = v_id or d.escondido_id = v_e.id))
    || case when v_separa and not privado.denuncia_esconde(v_id)
            then jsonb_build_object('ATENCAO', 'NADA FOI ESCONDIDO. O servidor não conseguiu, ou a denúncia não diz qual é o conteúdo. Confira agora e, se estiver no ar, tire à mão.')
            else '{}'::jsonb end;
end $$;
comment on function privado.operacao_separar_denuncia(uuid, text, uuid, boolean) is
  'A equipe olhou o caso. separar verdadeiro: criança ou adolescente; o conteúdo fica escondido, quem publicou não recebe nada, quem denunciou recebe só o recibo neutro, a decisão comum é recusada e o alerta sai. Falso: não é; o caso segue o caminho comum, e o aviso segurado a quem publicou sai. Vale para todas as denúncias do mesmo conteúdo. A resposta diz o que já tinha saído para cada lado, com a hora, e avisa em ATENCAO se nada foi escondido.';

-- ── 6. Nenhum encerramento passa por cima da decisão ──────────────────────────

create function privado.denuncia_exige_decisao()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if privado.denuncia_espera_decisao(new.id) then
    perform public.erro(409, 'conteudo_sem_decisao', 'ocorrencia_id');
  end if;
  -- O caso separado só sai da fila depois que alguém o libera, com ou sem conteúdo escondido.
  if privado.denuncia_separada(new.id) then
    perform public.erro(409, 'caso_separado', 'ocorrencia_id');
  end if;
  return new;
end $$;
create trigger ocorrencia_denuncia_exige_decisao before update of resolvido_em on public.ocorrencia
  for each row when (old.tipo = 'denuncia' and old.resolvido_em is null and new.resolvido_em is not null)
  execute function privado.denuncia_exige_decisao();

-- Ocultar a vaga não decide o conteúdo escondido: a denúncia dele continua aberta, e a falta que ela suspende também.
create or replace function privado.faltas_suspensas_da_vaga(p_vaga uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('posicao_id', p.id, 'ocorrencia_id', d.ocorrencia_id) order by p.id), '[]'::jsonb)
    from public.posicao p
   cross join lateral privado.denuncia_que_suspende_falta(p.id) d
   where p.vaga_id = p_vaga and p.falta and d.resolvido_em is null and not privado.denuncia_espera_decisao(d.ocorrencia_id)
$$;

-- ── 7. Os e-mails ─────────────────────────────────────────────────────────────

create function privado.dados_do_email_da_decisao(p_tipo text, p_id uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  v_e     privado.conteudo_escondido%rowtype;
  v_d     privado.denuncia_detalhe%rowtype;
  v_email text;
  v_modelo text;
begin
  if p_tipo = 'decisao_denuncia' then
    select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_id;
    select * into v_e from privado.conteudo_escondido e where e.id = v_d.escondido_id;
    select u.email::text into v_email from public.ocorrencia o join public.usuario u on u.id = o.autor_id
     where o.id = p_id and u.estado <> 'anonimizada';
    if v_email is null or v_d.email_decisao_em is not null or privado.denuncia_separada(p_id) then
      return null;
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
         || case when v_modelo = 'retirado' then jsonb_build_object('motivo', v_e.decisao_motivo) else '{}'::jsonb end;
end $$;
comment on function privado.dados_do_email_da_decisao(text, uuid) is
  'O que a Edge Function enviar-email precisa para escrever o aviso de conteúdo escondido (conteudo_escondido) e a decisão (decisao_conteudo, a quem publicou; decisao_denuncia, a quem denunciou). Nulo: nada a enviar. A quem publicou, nunca o protocolo nem quem denunciou; o campo regra só escolhe a frase: no primeiro aviso, pelo motivo do caso; na retirada, a que a equipe escolheu.';

-- Os e-mails de uma decisão como vão sair, sem o endereço, para quem decide ler antes de confirmar.
create function privado.emails_da_decisao(p_escondido uuid, p_ocorrencias uuid[])
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg((x.dados - 'para') || jsonb_build_object('lado', x.lado) order by x.n), '[]'::jsonb)
    from (select 0 as n, 'quem_publicou' as lado, privado.dados_do_email_da_decisao('decisao_conteudo', p_escondido) as dados
          union all
          select o.n::int, 'quem_denunciou', privado.dados_do_email_da_decisao('decisao_denuncia', o.id) from unnest(p_ocorrencias) with ordinality o (id, n)) x
   where x.dados is not null
$$;

-- Quem chama é a Edge Function enviar-email, na versão que sabe mandar estes e-mails. Sem ela publicada, a condição não se cumpre.
create function privado.confirmar_correio_das_decisoes()
returns void language sql security definer set search_path to '' as $$
  update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora() where c.codigo = 'decisao' and c.cumprida_em is null
$$;
comment on function privado.confirmar_correio_das_decisoes() is
  'Cumpre a condição `decisao` da denúncia urgente. A Edge Function enviar-email a chama ao rodar. Voltou a publicar uma versão anterior dela? Desligue a chave antes.';

create function privado.registrar_email_da_decisao(p_tipo text, p_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  case p_tipo
    when 'conteudo_escondido' then update privado.conteudo_escondido e set email_escondido_em = coalesce(e.email_escondido_em, privado.agora()) where e.id = p_id;
    when 'decisao_conteudo'   then update privado.conteudo_escondido e set email_decisao_em = coalesce(e.email_decisao_em, privado.agora()) where e.id = p_id;
    when 'decisao_denuncia'   then update privado.denuncia_detalhe d set email_decisao_em = coalesce(d.email_decisao_em, privado.agora()) where d.ocorrencia_id = p_id;
  end case;
end $$;
comment on function privado.registrar_email_da_decisao(text, uuid) is 'Marca que um e-mail de privado.dados_do_email_da_decisao saiu. Guarda só o instante do primeiro envio.';

-- O conteúdo escondido e sem decisão avisa a equipe duas vezes: a 4 horas e a 1 hora do fim das 24. Vencido, é o alerta moderacao_vencida.
create function privado.avisar_decisao_perto_do_prazo()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_avisos int := 0;
  v_codigo text;
begin
  for v_codigo in
    select case when v_agora >= p.ate - interval '1 hour' then 'denuncia_23_horas_' else 'denuncia_20_horas_' end || left(replace(p.id::text, '-', ''), 8)
      from (select distinct on (d.escondido_id) o.id, privado.denuncia_decidir_ate(o.id) as ate
              from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
             where o.tipo = 'denuncia' and o.resolvido_em is null and privado.denuncia_espera_decisao(o.id) and not privado.denuncia_separada(o.id)
             order by d.escondido_id, o.criada_em, o.id) p
     where v_agora between p.ate - interval '4 hours' and p.ate
  loop
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_codigo) and privado.emitir_alerta(v_codigo, 1) then
      v_avisos := v_avisos + 1;
    end if;
  end loop;
  return v_avisos;
end $$;

-- ── 8. O texto que a pessoa apagou durante a análise ──────────────────────────

create function privado.marcar_texto_apagado(p_profissional uuid, p_campos text[])
returns void language sql security definer set search_path to '' as $$
  update privado.conteudo_escondido e
     set apagado = array(select distinct x from unnest(e.apagado || p_campos) x order by x)
   where e.conteudo = 'texto_perfil' and e.referencia = p_profissional and e.devolvido_em is null and not e.apagado @> p_campos
$$;
comment on function privado.marcar_texto_apagado(uuid, text[]) is
  'Anota os textos do perfil que a pessoa apagou enquanto estavam escondidos por denúncia. Eles não voltam na devolução.';

-- ── 9. As funções que mudam numa linha ────────────────────────────────────────

do $troca$
declare
  c_antiga constant regprocedure := 'public.denunciar(text,uuid,text,text,uuid,uuid,uuid,uuid,text,uuid,text,text)';
  c_fim    constant text := 'representacao text DEFAULT NULL::text)';
  c_denunciar regprocedure;
  v_alvo  record;
  v_antes text := pg_get_functiondef(c_antiga);
begin
  -- `denunciar` com o parâmetro novo no fim. A assinatura antiga sai: com as duas, a chamada por nome ficaria ambígua.
  if length(v_antes) - length(replace(v_antes, c_fim, '')) <> length(c_fim) then
    raise exception '%: a assinatura não está como esperado', c_antiga;
  end if;
  execute replace(v_antes, c_fim, 'representacao text DEFAULT NULL::text, parece_menor text DEFAULT NULL::text)');
  drop function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid, text, uuid, text, text);
  c_denunciar := 'public.denunciar(text,uuid,text,text,uuid,uuid,uuid,uuid,text,uuid,text,text,text)';

  for v_alvo in
    select *
      from (values
        -- Esconder guarda a regra e avisa quem publicou, salvo quando a equipe já tinha ocultado o texto.
        ('privado.esconder_conteudo(uuid)'::regprocedure, 1,
         E'and v_ref is not null then\n      v_original := ''{}'';', E'and v_ref is not null then\n      v_original := jsonb_build_object(''ja_oculta'', true);'),
        -- As frases no lugar do texto valem durante a análise e depois da decisão, e não dizem o que houve.
        ('privado.esconder_conteudo(uuid)'::regprocedure, 1, $a$constant text := '[removido pela moderação]';$a$, $b$constant text := 'Texto não disponível';$b$),
        ('privado.esconder_conteudo(uuid)'::regprocedure, 1, $a$constant text := 'Evento em análise';$a$, $b$constant text := 'Nome do evento não disponível';$b$),
        ('privado.esconder_conteudo(uuid)'::regprocedure, 1, $a$constant text := 'Texto em análise';$a$, $b$constant text := 'Texto não disponível';$b$),
        ('privado.devolver_conteudo(uuid)'::regprocedure, 1, $a$v.responsavel_local = '[removido pela moderação]'$a$, $b$v.responsavel_local = 'Texto não disponível'$b$),
        ('privado.devolver_conteudo(uuid)'::regprocedure, 1, $a$e.nome = 'Evento em análise'$a$, $b$e.nome = 'Nome do evento não disponível'$b$),
        ('privado.devolver_conteudo(uuid)'::regprocedure, 1, $a$o.motivo = 'Texto em análise'$a$, $b$o.motivo = 'Texto não disponível'$b$),
        -- E nenhuma delas vai parar numa vaga nova, ao republicar.
        ('privado.sem_marca_de_removido(text)'::regprocedure, 1, $a$'[removido pela moderação]')$a$, $b$'[removido pela moderação]', 'Texto não disponível', 'Nome do evento não disponível')$b$),
        ('privado.esconder_conteudo(uuid)'::regprocedure, 1,
$a$insert into privado.conteudo_escondido (conteudo, referencia, original)
    values (v_d.conteudo, v_ref, v_original)
    returning id into v_id;$a$,
$b$insert into privado.conteudo_escondido (conteudo, referencia, original, regra)
    values (v_d.conteudo, v_ref, v_original, privado.motivo_do_caso(v_o.id)::public.motivo_denuncia)
    returning id into v_id;
    if not (v_original ? 'ja_escondido') then
      perform pgmq.send('email', jsonb_build_object('tipo', 'conteudo_escondido', 'escondido_id', v_id));
    end if;$b$),
        ('privado.devolver_conteudo(uuid)'::regprocedure, 1,
$a$  select case v_e.conteudo
           when 'foto_perfil' $a$,
$b$  -- O que a equipe retirou não volta por aqui.
  if v_e.decisao = 'retirar' then
    perform public.erro(409, 'conteudo_retirado');
  end if;
  v_e.original := v_e.original - v_e.apagado;

  select case v_e.conteudo
           when 'foto_perfil' $b$),

        -- A pergunta sobre a idade. "sim" separa o caso ao nascer, em qualquer motivo, e avisa a equipe na hora.
        (c_denunciar, 1, E'  v_represent text := denunciar.representacao;\n', E'  v_represent text := denunciar.representacao;\n  v_menor     text := denunciar.parece_menor;\n'),
        (c_denunciar, 1, E'  if v_tipo = ''estabelecimento'' then\n    select e.id into v_estab',
$b$  if v_menor not in ('sim', 'nao', 'nao_sei') then
    perform public.erro(422, 'campo_invalido', 'parece_menor');
  end if;

  if v_tipo = 'estabelecimento' then
    select e.id into v_estab$b$),
        (c_denunciar, 1, $a$  if v_conteudo is not null or v_vaga is not null or v_papel is not null then
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, papel, representacao)
    values (v_id, v_conteudo, v_vaga, v_papel, v_represent);
  end if;$a$,
$b$  if v_conteudo is not null or v_vaga is not null or v_papel is not null or v_menor is not null then
    insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, papel, representacao, parece_menor, separada_em)
    values (v_id, v_conteudo, v_vaga, v_papel, v_represent, v_menor, case when v_menor = 'sim' then privado.agora() end);
  end if;
  if v_menor = 'sim' then
    perform privado.avisar_caso_separado(v_id);
  end if;$b$),
        -- A denúncia de conteúdo já mantido: desfaz o esconder e guarda qual foi a decisão. Uma pessoa a lê em 24 horas.
        (c_denunciar, 1, E'  v_escondido uuid;\n', E'  v_escondido uuid;\n  v_anterior  uuid;\n'),
        (c_denunciar, 1, E'v_escondido := privado.esconder_conteudo(v_id);\n',
$b$v_escondido := privado.esconder_conteudo(v_id);
        v_anterior := privado.decisao_anterior(v_id, v_escondido);
        if v_anterior is not null then
          raise exception 'conteudo_ja_analisado' using errcode = 'FR001';
        end if;
$b$),
        (c_denunciar, 1, E'exception when others then\n        v_escondido := null;',
$b$exception
      when sqlstate 'FR001' then
        v_escondido := null;
        update privado.denuncia_detalhe d set escondido_id = v_anterior where d.ocorrencia_id = v_id;
      when others then
        v_escondido := null;
        v_anterior := null;$b$),
        (c_denunciar, 1, 'if v_escondido is null then', 'if v_escondido is null and v_anterior is null then'),
        ('privado.denuncia_decidir_ate(uuid,interval)'::regprocedure, 1,
         'and not privado.denuncia_esconde(o.id)', 'and not privado.denuncia_esconde(o.id) and not privado.denuncia_de_conteudo_mantido(o.id)'),

        -- Na soma das denúncias comuns da foto, só entra o que veio depois da decisão de manter, e por outro motivo.
        ('privado.processar_denuncia_midia()'::regprocedure, 1, E'  v_distintas bigint;\n', E'  v_distintas bigint;\n  v_mantida   timestamptz;\n'),
        ('privado.processar_denuncia_midia()'::regprocedure, 1, E'  if new.usuario_id is not null then\n',
$b$  select max(e.decidido_em) into v_mantida
    from privado.conteudo_escondido e where e.conteudo = 'foto_perfil' and e.referencia = new.midia_id and e.decisao = 'manter';

  if new.usuario_id is not null then
$b$),
        ('privado.processar_denuncia_midia()'::regprocedure, 2, E'       and u.estado = ''ativa''\n',
         E'       and u.estado = ''ativa''\n       and (v_mantida is null or (o.criada_em > v_mantida and not privado.motivo_urgente(o.motivo)))\n'),

        -- O recebimento não sai depois da decisão, que já responde. No caso separado, é um recibo neutro.
        ('privado.dados_do_email(uuid)'::regprocedure, 1, 'and v_estado <> ''anonimizada'',',
$b$and v_estado <> 'anonimizada'
                            and not exists (select 1 from privado.denuncia_detalhe d left join privado.conteudo_escondido e on e.id = d.escondido_id
                                             where d.ocorrencia_id = v_o.id and v_o.resolvido_em is not null and (e.decisao is not null or d.fora_do_frila_em is not null)),$b$),
        ('privado.dados_do_email(uuid)'::regprocedure, 1, '''conteudo_oculto'', privado.denuncia_esconde(v_o.id)) end;',
$b$'conteudo_oculto', privado.denuncia_esconde(v_o.id)) end
    || case when privado.denuncia_separada(v_o.id) then '{"separada": true}'::jsonb
            when exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and privado.denuncia_espera_decisao(v_o.id) and privado.aviso_segurado(d.escondido_id))
            then '{"aviso_segurado": true}'::jsonb
            when privado.denuncia_de_conteudo_mantido(v_o.id) and v_o.resolvido_em is null
            then jsonb_build_object('mantido_antes', true, 'resposta_pronta', privado.motivo_da_resposta_pronta(v_o.id)) else '{}'::jsonb end;$b$),

        ('privado.verificar_saude()'::regprocedure, 1, E'     and not privado.denuncia_esconde(o.id);\n',
         E'     and not privado.denuncia_esconde(o.id)\n     and not privado.denuncia_de_conteudo_mantido(o.id);\n'),
        ('privado.verificar_saude()'::regprocedure, 1, '  -- 8. Contestações de suspensão abertas',
$b$  -- 7c. Conteúdo escondido e sem decisão perto do fim das 24 horas.
  v_alertas := v_alertas + privado.avisar_decisao_perto_do_prazo();

  -- 8. Contestações de suspensão abertas$b$),

        -- Ocultar a vaga ou o texto deixa aberta a denúncia que espera a decisão. Reexibir não passa na frente dela.
        ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)'::regprocedure, 1, 'and o.resolvido_em is null',
         E'and o.resolvido_em is null\n       and not privado.denuncia_espera_decisao(o.id)\n       and not privado.denuncia_separada(o.id)'),
        ('privado.operacao_moderar_texto(uuid,text,text,uuid)'::regprocedure, 1, 'and o.resolvido_em is null',
         E'and o.resolvido_em is null\n       and not privado.denuncia_espera_decisao(o.id)\n       and not privado.denuncia_separada(o.id)'),
        ('privado.operacao_moderar_texto(uuid,text,text,uuid)'::regprocedure, 1, '    delete from privado.texto_da_vaga_ocultado where vaga_id = v_vaga_id;',
$b$    if exists (select 1 from privado.conteudo_escondido e
                where e.conteudo = 'texto_vaga' and e.referencia = v_vaga_id and e.devolvido_em is null and e.original ? 'texto') then
      perform public.erro(409, 'conteudo_em_denuncia', 'vaga_id');
    end if;

    delete from privado.texto_da_vaga_ocultado where vaga_id = v_vaga_id;$b$),

        -- Tela que manda todos os campos leva vazio o que está escondido. Com algum texto no mesmo pedido, não dá para dizer que o vazio é de
        -- propósito, e nada se marca. Na lista de serviços não há como distinguir: a descrição que não veio volta com a devolução.
        ('public.atualizar_apresentacao_profissional(jsonb)'::regprocedure, 1, 'return privado.perfil_com_servicos(v_prof);',
$b$perform privado.marcar_texto_apagado(v_prof.id, campos.vazios)
    from (select array_agg(k) as vazios from jsonb_each(v_c) c (k, v)
           where k in ('apresentacao', 'onde_trabalhei', 'cursos') and v in ('null', '""', '[]')) campos
   where campos.vazios is not null and not exists (select 1 from jsonb_each(v_c) c (k, v) where k in ('apresentacao', 'onde_trabalhei', 'cursos') and v not in ('null', '""', '[]'));
 return privado.perfil_com_servicos(v_prof);$b$)
      ) t (funcao, vezes, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if (length(v_antes) - length(replace(v_antes, v_alvo.trecho, ''))) <> length(v_alvo.trecho) * v_alvo.vezes then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

-- ── 10. Quem executa ───────────────────────────────────────────────────────────

comment on function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid, text, uuid, text, text, text) is
  'Registra denúncia contra a outra parte (RF26, RN13, RN15, UC17), opcionalmente ligada a turno, foto, chamada ou vaga, e enfileira o e-mail à Equipe Frila só com o id (RN15). Nos motivos conteudo_intimo e violencia_mulher, com a chave ligada, esconde na hora o conteúdo indicado (0.2.139). parece_menor (0.2.141): sim separa o caso. Idempotente pela chave do app. Devolve o Protocolo.';
revoke execute on function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid, text, uuid, text, text, text) from public, anon;
grant  execute on function public.denunciar(text, uuid, text, text, uuid, uuid, uuid, uuid, text, uuid, text, text, text) to authenticated, service_role;

revoke execute on function privado.motivo_do_caso(uuid), privado.motivo_da_resposta_pronta(uuid), privado.aviso_segurado(uuid), privado.avisar_caso_separado(uuid), privado.denuncia_espera_decisao(uuid), privado.denuncia_de_conteudo_mantido(uuid), privado.conteudo_separado(uuid),
  privado.denuncia_separada(uuid), privado.impressao_do_escondido(uuid), privado.decisao_anterior(uuid, uuid), privado.quem_publicou(text, uuid),
  privado.conferir_motivo_da_decisao(text, uuid[]), privado.exigir_equipe_sem_relacao(uuid, uuid), privado.travar_conteudo(text, uuid),
  privado.conteudo_no_ar(privado.conteudo_escondido), privado.aplicar_decisao(uuid, text, text, uuid, uuid[], boolean, text),
  privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text), privado.emails_da_decisao(uuid, uuid[]), privado.confirmar_correio_das_decisoes(),
  privado.avisar_decisao_perto_do_prazo(),
  privado.operacao_separar_denuncia(uuid, text, uuid, boolean), privado.denuncia_exige_decisao(), privado.dados_do_email_da_decisao(text, uuid),
  privado.registrar_email_da_decisao(text, uuid), privado.marcar_texto_apagado(uuid, text[])
  from public, anon, authenticated;
grant execute on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text), privado.confirmar_correio_das_decisoes(), privado.operacao_separar_denuncia(uuid, text, uuid, boolean),
  privado.dados_do_email_da_decisao(text, uuid), privado.registrar_email_da_decisao(text, uuid)
  to service_role;

-- Devolver agora é consequência da decisão, e não um caminho ao lado dela.
revoke execute on function privado.devolver_conteudo(uuid) from service_role;
comment on function privado.devolver_conteudo(uuid) is
  'Põe de volta no ar um conteúdo de privado.conteudo_escondido e apaga o original da guarda. Falso: não existe ou já foi devolvido. Recusa o que a equipe retirou. Só as operações da equipe a chamam: decidir por manter, ou dizer que o caso separado não era.';
