-- A ordem de autoridade sobre a denúncia e os comandos da equipe.
--
-- 1. A ordem sobre a denúncia segura, sozinha, a denúncia, a decisão, a contestação, as decisões desfeitas e o conteúdo denunciado
--    com as cópias, sejam quais forem as peças. Não segura os dados das partes que não são o conteúdo denunciado, os registros de
--    acesso nem outras vagas.
-- 2. O texto do perfil denunciado que o autor troca fica copiado enquanto a ordem vale.
-- 3. A equipe vê, em número, o que só uma ordem segura, e lista as ordens em vigor.
-- 4. O nome escolhido depois da retirada segue a regra de nome do cadastro e pode ser corrigido.
-- 5. Liberar um caso separado sem conteúdo escondido pede a marca antes.
-- 6. Quem não decide um caso, nem marca ou encerra ordem sobre ele: as pessoas de privado.equipe_e_parte e quem disse que conhece
--    uma das partes.
--
-- Volta: supabase/operacao/voltar-ordem-na-denuncia.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que a denúncia denunciou ────────────────────────────────────────────

-- A foto denunciada: a do registro, a apontada na denúncia ou a que estava no perfil quando ela foi feita.
create function privado.foto_denunciada(p_ocorrencia uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select coalesce(
           case when e.conteudo = 'foto_perfil' then e.referencia end,
           o.midia_id,
           case when d.conteudo = 'foto_perfil' then (
             select m.id from privado.midia m
              where m.tipo = 'foto_perfil' and m.criado_em <= o.criada_em and m.estado not in ('enviando', 'em_analise', 'recusada', 'nao_publicada')
                and case when o.usuario_id is null then m.estabelecimento_id = o.estabelecimento_id
                         else m.estabelecimento_id is null and m.dono_usuario_id = o.usuario_id end
              order by m.criado_em desc limit 1) end)
    from public.ocorrencia o
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join privado.conteudo_escondido e on e.id = d.escondido_id
   where o.id = p_ocorrencia and o.tipo = 'denuncia'
$$;

-- Nome e texto do perfil mudam: a ordem vale para a versão denunciada.

-- Do nome, a versão muda quando a equipe grava um nome novo.
create function privado.mesma_versao_do_nome(p_ref uuid, p_de timestamptz, p_ate timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select not exists (
    select 1 from privado.troca_de_nome t join privado.conteudo_escondido e on e.id = t.escondido_id
     where e.conteudo = 'nome' and e.referencia = p_ref and t.acao = 'novo'
       and t.em > least(p_de, p_ate) and t.em <= greatest(p_de, p_ate))
$$;

-- A chave da cópia do perfil: uma por denúncia, com o texto que ela denunciou.
create function privado.versao_do_perfil(p_profissional uuid, p_ocorrencia uuid)
returns uuid language sql immutable security definer set search_path to '' as $$
  select md5(p_profissional::text || ':' || p_ocorrencia::text)::uuid
$$;

-- O texto do registro, sem o que é anotação do sistema. Nulo quando já não há texto.
create function privado.texto_da_peca(p_original jsonb)
returns jsonb language sql immutable security definer set search_path to '' as $$
  select nullif(p_original - array['ocorrencia_id', 'casa', 'passou_em'], '{}')
$$;

-- Se a denúncia é sobre a versão que o registro guarda: a ligada a ele, a ligada a outro registro com o mesmo texto e, sem
-- registro próprio, a feita enquanto aquela versão estava em vigor.
create function privado.denuncia_da_versao(p_ocorrencia uuid, p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  with e as (select * from privado.conteudo_escondido c where c.id = p_escondido),
       proprios as (
         select l.id, l.original from e
           join privado.conteudo_escondido l on l.conteudo = e.conteudo and l.referencia = e.referencia
           left join privado.denuncia_detalhe d on d.ocorrencia_id = p_ocorrencia
          where l.id = d.escondido_id or e.conteudo = 'nome' and l.original ->> 'ocorrencia_id' = p_ocorrencia::text)
  select exists (
    select 1 from e join public.ocorrencia o on o.id = p_ocorrencia
     where o.id in (select privado.denuncias_do_mesmo_conteudo(e.id))
       and (exists (select 1 from proprios p where p.id = e.id or privado.texto_da_peca(p.original) = privado.texto_da_peca(e.original))
            or not exists (select 1 from proprios)
               and case e.conteudo
                     when 'nome' then privado.mesma_versao_do_nome(e.referencia, o.criada_em, e.escondido_em)
                     else o.criada_em <= e.escondido_em and not exists (
                            select 1 from privado.conteudo_escondido l
                             where l.conteudo = e.conteudo and l.referencia = e.referencia
                               and l.escondido_em >= o.criada_em and l.escondido_em < e.escondido_em)
                   end))
$$;

-- As ordens sobre uma denúncia que alcançam uma peça porque ela é a denúncia ou o conteúdo que a denúncia denunciou.
create function privado.ordens_na_denuncia(p_origem text, p_id uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(m.id), '{}')
    from privado.ordem_de_autoridade m
    join public.ocorrencia o on o.id = m.alvo_id and o.tipo = 'denuncia'
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where m.alvo = 'ocorrencia' and m.encerrada_em is null
     and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
     and case p_origem
           when 'ocorrencia' then o.id = p_id
             or d.conteudo = 'motivo_cancelamento' and exists (
                  select 1 from public.ocorrencia c join public.turno t on t.posicao_id = c.posicao_id
                   where c.id = p_id and c.tipo = 'cancelamento' and t.id = o.turno_id)
           -- Sem o conteúdo dito, vale a vaga que a denúncia aponta.
           when 'vaga' then d.conteudo = 'texto_vaga' and p_id in (select privado.vagas_da_denuncia(o.id))
             or d.conteudo is null and p_id in (select d.vaga_id union all select x.id from privado.vagas_do_mesmo_texto(d.vaga_id) x (id))
           when 'evento' then d.conteudo = 'texto_vaga'
             and exists (select 1 from public.evento v where v.id = p_id and v.vagas && array(select privado.vagas_da_denuncia(o.id)))
           when 'chamada' then o.chamada_id = p_id and coalesce(d.conteudo, 'recado_chamada') = 'recado_chamada'
           when 'nome' then d.conteudo = 'nome' and coalesce(o.usuario_id, o.estabelecimento_id) = p_id
             and privado.mesma_versao_do_nome(p_id, o.criada_em, privado.agora())
           -- A cópia do perfil tem a chave da denúncia que a pediu (privado.versao_do_perfil).
           when 'perfil' then d.conteudo = 'texto_perfil'
             and exists (select 1 from public.profissional p
                          where p.usuario_id = o.usuario_id and privado.versao_do_perfil(p.id, o.id) = p_id)
           when 'foto' then privado.foto_denunciada(o.id) = p_id
           else false
         end
$$;

-- O registro do conteúdo escondido, olhando as ordens sobre todas as denúncias do mesmo conteúdo, ligadas a ele ou não.
create function privado.ordem_na_denuncia_do_registro(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1
      from privado.ordem_de_autoridade m
      join public.ocorrencia o on o.id = m.alvo_id and o.tipo = 'denuncia'
      join privado.conteudo_escondido e on e.id = p_escondido
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where m.alvo = 'ocorrencia' and m.encerrada_em is null
       and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
       and (e.conteudo not in ('nome', 'texto_perfil') and o.id in (select privado.denuncias_do_mesmo_conteudo(e.id))
            or e.conteudo in ('nome', 'texto_perfil') and privado.denuncia_da_versao(o.id, e.id)
            or e.conteudo = 'texto_vaga' and d.conteudo = 'texto_vaga'
               and privado.vagas_derivadas(array(select privado.vagas_do_registro(e.id))) && array(select privado.vagas_da_denuncia(o.id))
            or e.conteudo = 'foto_perfil' and privado.foto_denunciada(o.id) = e.referencia))
$$;

-- Ordem única de travas, por transação: primeiro privado.ordem_de_autoridade, depois as vagas, por id, depois o resto. Quem apaga
-- pede SHARE antes da primeira linha presa, e só com o que tratar; quem marca pede ROW EXCLUSIVE antes de tudo.
create function privado.travar_ordens_para_apagar()
returns void language plpgsql security definer set search_path to '' as $$
begin
  if exists (select 1 from privado.conteudo_escondido c
              where c.decisao = 'retirar' and c.devolvido_em is null
                and (c.decidido_em <= privado.agora() - interval '6 months' or privado.conteudo_validado(c.id)))
     or exists (select 1 from privado.conteudo_escondido c where c.conteudo = 'nome' and c.devolvido_em is not null and c.original ? 'nome')
     or exists (select 1 from privado.conteudo_escondido c where c.nao_voltou is not null)
     or exists (select 1 from privado.guarda_da_apuracao g where g.nunca_antes_de <= privado.agora())
     -- A decisão de 5 anos vencida também, mesmo sem original.
     or exists (select 1 from privado.conteudo_escondido c where c.decidido_em <= privado.agora() - interval '5 years') then
    lock table privado.ordem_de_autoridade in share mode;
  end if;
end $$;

-- ── 2. As guardas perguntam pela ordem na denúncia ───────────────────────────

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.ordens_que_prendem(text,uuid)',
     E'where p_origem = \'convite\' and c.id = p_id\n  )',
     E'where p_origem = \'convite\' and c.id = p_id\n    -- A ordem sobre a denúncia alcança o que ela denunciou, sejam quais forem as peças.\n    union all select \'na_denuncia\', x from unnest(privado.ordens_na_denuncia(p_origem, p_id)) x\n  )'),
    ('privado.ordens_que_prendem(text,uuid)',
     'join alvo a on a.tipo = m.alvo and a.id = m.alvo_id',
     $b$join alvo a on (a.tipo = m.alvo and a.id = m.alvo_id) or (a.tipo = 'na_denuncia' and a.id = m.id)$b$),
    ('privado.ordens_que_prendem(text,uuid)',
     $a$where case p_origem when 'evento' then 'vaga' when 'convite' then 'estabelecimento' else p_origem end = any (m.pecas)$a$,
     $b$where (a.tipo = 'na_denuncia' or case p_origem when 'evento' then 'vaga' when 'convite' then 'estabelecimento' else p_origem end = any (m.pecas))$b$),
    ('privado.retirada_ainda_presa(uuid)',
     E'\n    from privado.conteudo_escondido e where e.id = p_escondido',
     E'\n      or privado.ordem_na_denuncia_do_registro(e.id)\n    from privado.conteudo_escondido e where e.id = p_escondido'),
    ('privado.ordem_sobre_o_registro(uuid)',
     E'\n    from privado.conteudo_escondido e where e.id = p_escondido',
     E'\n      or privado.ordem_na_denuncia_do_registro(e.id)\n    from privado.conteudo_escondido e where e.id = p_escondido'),
    ('privado.nome_devolvido_segurado(uuid)',
     E'\n    from privado.conteudo_escondido e where e.id = p_escondido',
     E'\n      or privado.ordem_na_denuncia_do_registro(e.id)\n    from privado.conteudo_escondido e where e.id = p_escondido'),
    -- Quem apaga trava as ordens antes da primeira linha presa (ordem de travas abaixo).
    ('privado.apagar_conteudo_retirado_vencido()',
     E'begin\n  for e in select * from privado.conteudo_escondido c',
     E'begin\n  perform privado.travar_ordens_para_apagar();\n  for e in select * from privado.conteudo_escondido c'),
    ('privado.apagar_decisoes_vencidas(integer)',
     E'begin\n  for v_c in',
     E'begin\n  perform privado.travar_ordens_para_apagar();\n  for v_c in'),
    ('privado.operacao_marcar_ordem_judicial(uuid,uuid)',
     'perform privado.operacao_exigir_operador(p_operador, null);',
     E'lock table privado.ordem_de_autoridade in row exclusive mode;\n  perform privado.operacao_exigir_operador(p_operador, null);'),
    ('privado.limpar_guarda_da_apuracao()',
     'delete from privado.guarda_da_apuracao g',
     E'perform privado.travar_ordens_para_apagar();\n  delete from privado.guarda_da_apuracao g'),
    -- A rotina diária é uma transação só: trava no começo, antes de qualquer passo prender linha.
    ('privado.executar_retencao_diaria()',
     E'v_valor     jsonb;\nbegin\n',
     E'v_valor     jsonb;\nbegin\n  perform privado.travar_ordens_para_apagar();\n'),
    -- Quem marca trava as ordens antes de prender qualquer linha.
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     'perform privado.operacao_exigir_operador(p_operador, null);',
     E'lock table privado.ordem_de_autoridade in row exclusive mode;\n  perform privado.operacao_exigir_operador(p_operador, null);')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- ── 3. O texto do perfil denunciado, quando o autor troca ────────────────────

alter table privado.guarda_da_apuracao drop constraint guarda_da_apuracao_origem_check;
alter table privado.guarda_da_apuracao add constraint guarda_da_apuracao_origem_check
  check (origem in ('vaga', 'evento', 'chamada', 'ocorrencia', 'estabelecimento', 'convite', 'nome', 'email', 'foto', 'perfil'));

-- Copia o texto do perfil como estava antes da troca, uma cópia por denúncia com ordem. A primeira vale: é a versão denunciada.
create function privado.guardar_perfil_denunciado()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_velho   jsonb := to_jsonb(old);
  v_prof    uuid := coalesce(v_velho ->> 'profissional_id', v_velho ->> 'id')::uuid;
  v_usuario uuid;
  v_dados   jsonb;
  v_oc      uuid;
begin
  -- Sem ordem sobre denúncia, não há o que perguntar.
  if exists (select 1 from privado.ordem_de_autoridade m where m.alvo = 'ocorrencia' and m.encerrada_em is null) then
    select p.usuario_id into v_usuario from public.profissional p where p.id = v_prof;
    for v_oc in
      select o.id from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
       where o.tipo = 'denuncia' and o.usuario_id = v_usuario and d.conteudo = 'texto_perfil'
         and cardinality(privado.ordens_na_denuncia('perfil', privado.versao_do_perfil(v_prof, o.id))) > 0
         -- Depois de o texto dela sair do ar, o que o autor escreve é outro.
         and not exists (select 1 from privado.conteudo_escondido r
                          where r.conteudo = 'texto_perfil' and r.referencia = v_prof and r.devolvido_em is null and r.escondido_em >= o.criada_em)
         and not exists (select 1 from privado.guarda_da_apuracao g
                          where g.origem = 'perfil' and g.origem_id = privado.versao_do_perfil(v_prof, o.id))
    loop
      if v_dados is null then
        select jsonb_strip_nulls(jsonb_build_object(
                 'apresentacao', p.apresentacao, 'onde_trabalhei', p.onde_trabalhei, 'cursos', to_jsonb(p.cursos),
                 'servicos', (select jsonb_object_agg(s.funcao_id, jsonb_build_object('descricao_pacote', s.descricao_pacote, 'inclui', s.inclui))
                                from public.profissional_servico s
                               where s.profissional_id = p.id and (s.descricao_pacote is not null or s.inclui is not null))))
          into v_dados from public.profissional p where p.id = v_prof;
      end if;
      if v_dados <> '{}' then
        perform privado.guardar_peca('perfil', privado.versao_do_perfil(v_prof, v_oc), null,
                                     v_dados || jsonb_build_object('profissional_id', v_prof), privado.agora());
      end if;
    end loop;
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

-- Só quando há texto para sair: devolver o que estava escondido não é uma versão nova.
create trigger profissional_guarda_do_perfil_denunciado
  before update of apresentacao, onde_trabalhei, cursos on public.profissional for each row
  when (old.apresentacao is not null and old.apresentacao is distinct from new.apresentacao
        or old.onde_trabalhei is not null and old.onde_trabalhei is distinct from new.onde_trabalhei
        or old.cursos is not null and old.cursos is distinct from new.cursos)
  execute function privado.guardar_perfil_denunciado();
create trigger servico_guarda_do_perfil_denunciado
  before update of descricao_pacote, inclui on public.profissional_servico for each row
  when (old.descricao_pacote is not null and old.descricao_pacote is distinct from new.descricao_pacote
        or old.inclui is not null and old.inclui is distinct from new.inclui)
  execute function privado.guardar_perfil_denunciado();
create trigger servico_apagado_guarda_do_perfil_denunciado
  before delete on public.profissional_servico for each row
  when (old.descricao_pacote is not null or old.inclui is not null)
  execute function privado.guardar_perfil_denunciado();

-- O nome da casa que sai na exclusão da conta. Só o nome: documento e endereço não são o conteúdo denunciado.
create trigger estabelecimento_nome_guarda_da_apuracao
  after update of nome on public.estabelecimento for each row
  when (new.nome = 'Conta encerrada' and new.nome is distinct from old.nome)
  execute function privado.guardar_se_em_apuracao('nome', 'nome');

-- ── 4. Quem não decide o caso ────────────────────────────────────────────────

create function privado.equipe_impedida(p_ocorrencia uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.equipe_e_parte(p_ocorrencia, p_usuario)
      or exists (select 1 from privado.equipe_passagem x
                  where x.ocorrencia_id = p_ocorrencia and x.usuario_id = p_usuario and x.por_que = 'conheco')
$$;

create function privado.relacao_com_a_ordem(p_ordem uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.tem_relacao_com_o_caso(p_ordem, p_usuario)
      or exists (select 1 from privado.ordem_de_autoridade m
                  where m.id = p_ordem and m.alvo = 'ocorrencia' and privado.equipe_impedida(m.alvo_id, p_usuario))
$$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.exigir_equipe_sem_relacao(uuid,uuid)',
     'privado.tem_relacao_com_a_denuncia(p_ocorrencia, p_operador) then',
     'privado.equipe_impedida(p_ocorrencia, p_operador) then'),
    ('privado.operacao_encerrar_denuncia(uuid,text,uuid)',
     'if privado.tem_relacao_com_a_denuncia(v_d.id, v_op) then',
     'if privado.equipe_impedida(v_d.id, v_op) then'),
    ('privado.operacao_identificar_vaga(uuid,uuid,uuid)',
     'if privado.tem_relacao_com_a_denuncia(p_denuncia, p_operador) then',
     'if privado.equipe_impedida(p_denuncia, p_operador) then'),
    -- A classificação da retirada vai pelo número dela: valem as denúncias ligadas.
    ('privado.travar_retirada(uuid,uuid)',
     'if privado.retirada_separada(p_retirada) then',
     E'perform privado.exigir_equipe_sem_relacao(p_operador, x.id)\n     from (select d.ocorrencia_id as id from privado.denuncia_detalhe d where d.escondido_id = p_retirada\n           union select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = p_retirada) x;\n  if privado.retirada_separada(p_retirada) then'),
    ('privado.operacao_tirar_do_arquivo(uuid,uuid)',
     'perform privado.operacao_exigir_operador(operacao_tirar_do_arquivo.operador_id, v_o.usuario_id);',
     E'perform privado.operacao_exigir_operador(operacao_tirar_do_arquivo.operador_id, v_o.usuario_id);\n  -- A relação é com a denúncia: a própria, ou as ligadas à ocultação.\n  perform privado.exigir_equipe_sem_relacao(operacao_tirar_do_arquivo.operador_id, x.id)\n     from (select v_o.id where v_o.tipo = \'denuncia\'\n           union select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = v_o.id) x (id);'),
    -- Quem tem relação não marca nem encerra a ordem (equipe-frila.md, 6.1).
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     'return v_id;',
     E'if privado.relacao_com_a_ordem(v_id, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n  return v_id;'),
    ('privado.operacao_encerrar_ordem(uuid,uuid)',
     'update privado.ordem_de_autoridade set encerrada_em',
     E'if privado.relacao_com_a_ordem(p_ordem, p_operador) then\n    perform public.erro(404, \'nao_encontrado\', \'ordem_id\');\n  end if;\n  update privado.ordem_de_autoridade set encerrada_em'),
    -- O nome escolhido depois da retirada: a regra do cadastro, e a correção enquanto a última troca for esta.
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $a$if v_e.decisao is distinct from 'retirar' or v_encerrada or v_nome <> c_retirado then$a$,
     $b$if v_e.decisao is distinct from 'retirar' or v_encerrada
         or v_nome <> c_retirado
            and (select t.acao from privado.troca_de_nome t where t.escondido_id = v_e.id order by t.ordem desc limit 1) is distinct from 'novo' then$b$),
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $a$if v_novo = '' or v_novo in (c_analise, c_retirado) or v_novo = coalesce(v_e.original ->> 'nome', '') then$a$,
     $b$if length(v_novo) < 2 or v_novo in (c_analise, c_retirado) or v_novo = coalesce(v_e.original ->> 'nome', '')
         or not (privado.texto_aceitavel(v_novo) and privado.texto_sem_contato_ou_pix(v_novo)) then$b$),
    -- Sem conteúdo escondido, o caso separado também só se libera depois de marcado.
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)',
     'update privado.denuncia_detalhe d set separada_em = null, vista_em',
     E'if privado.denuncia_separada(v_id) and v_e.id is null and not privado.caso_olhado(v_id) then\n      perform public.erro(409, \'marque_antes\');\n    end if;\n    update privado.denuncia_detalhe d set separada_em = null, vista_em')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- ── 5. O que a ordem segura, para a equipe ───────────────────────────────────

create function privado.guardado_por_ordem()
returns table (tipo text, peca text, id uuid) language sql stable security definer set search_path to '' as $$
  select 'registro', e.conteudo, e.id from privado.conteudo_escondido e where privado.ordem_sobre_o_registro(e.id)
  union all
  select 'copia', g.origem, g.id from privado.guarda_da_apuracao g
   where cardinality(privado.ordens_que_prendem(g.origem, g.origem_id)) > 0
      or exists (select 1 from privado.ordem_de_autoridade m
                  where m.id = any (g.ordens) and m.encerrada_em is null
                    and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date))
$$;

-- Em número, o que deixa de estar guardado se a ordem for encerrada: o que só ela segura. O ensaio se desfaz aqui mesmo.
create function privado.operacao_resumo_da_ordem(p_ordem uuid, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_o      privado.ordem_de_autoridade%rowtype;
  v_antes  jsonb;
  v_depois jsonb;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  select * into v_o from privado.ordem_de_autoridade m where m.id = p_ordem;
  -- Quem tem relação recebe a resposta de ordem inexistente, antes de ver qualquer coisa.
  if not found or privado.relacao_com_a_ordem(p_ordem, p_operador) then
    perform public.erro(404, 'nao_encontrado', 'ordem_id');
  end if;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]') into v_antes from privado.guardado_por_ordem() x;
  begin
    update privado.ordem_de_autoridade set encerrada_em = privado.agora(), encerrada_por = p_operador where id = p_ordem and encerrada_em is null;
    select coalesce(jsonb_agg(to_jsonb(x)), '[]') into v_depois from privado.guardado_por_ordem() x;
    raise exception 'ensaio' using errcode = 'FR003';
  exception when sqlstate 'FR003' then
    null;
  end;
  return (
    with so as (select x.tipo, x.peca, x.id from jsonb_to_recordset(v_antes) x (tipo text, peca text, id uuid)
                 where not v_depois @> jsonb_build_array(jsonb_build_object('tipo', x.tipo, 'peca', x.peca, 'id', x.id)))
    select jsonb_build_object(
      'ordem', v_o.id, 'alvo', v_o.alvo, 'referencia', v_o.referencia, 'pecas', to_jsonb(v_o.pecas), 'vale_ate', v_o.vale_ate,
      'encerrada', v_o.encerrada_em is not null,
      'registros', (select coalesce(jsonb_object_agg(q.peca, q.n), '{}') from (select s.peca, count(*) n from so s where s.tipo = 'registro' group by s.peca) q),
      'copias', (select coalesce(jsonb_object_agg(q.peca, q.n), '{}') from (select s.peca, count(*) n from so s where s.tipo = 'copia' group by s.peca) q),
      'originais_ja_apagados', (select count(*) from so s join privado.conteudo_escondido e on e.id = s.id
                                 where s.tipo = 'registro' and e.apagado_em is not null)));
end $$;

-- As ordens em vigor, sem as de caso com que o operador tem relação.
create function privado.operacao_listar_ordens(p_operador uuid)
returns table (ordem_id uuid, alvo text, alvo_id uuid, referencia text, pecas text[], vale_ate date, criada_em timestamptz)
language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  return query
    select m.id, m.alvo, m.alvo_id, m.referencia, m.pecas, m.vale_ate, m.criada_em
      from privado.ordem_de_autoridade m
     where m.encerrada_em is null and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
       and not privado.relacao_com_a_ordem(m.id, p_operador)
     order by m.criada_em, m.id;
end $$;

revoke all on function privado.foto_denunciada(uuid), privado.mesma_versao_do_nome(uuid, timestamptz, timestamptz),
  privado.versao_do_perfil(uuid, uuid), privado.texto_da_peca(jsonb), privado.denuncia_da_versao(uuid, uuid), privado.ordens_na_denuncia(text, uuid), privado.ordem_na_denuncia_do_registro(uuid),
  privado.guardar_perfil_denunciado(), privado.equipe_impedida(uuid, uuid), privado.relacao_com_a_ordem(uuid, uuid),
  privado.guardado_por_ordem(), privado.operacao_resumo_da_ordem(uuid, uuid), privado.operacao_listar_ordens(uuid),
  privado.travar_ordens_para_apagar()
  from public, anon, authenticated;
