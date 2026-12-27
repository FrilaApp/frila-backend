-- Caso separado: o que se apaga, e quando. Não tem volta.
--   * Validada a comunicação pela autoridade (caso com indício), saem o arquivo da foto, as cópias barradas idênticas a ela e
--     o texto original guardado. Fica o registro do caso.
--   * Na dúvida, nada sai: sem validação, sem retirada, com outro caso do conteúdo sem fim, com denúncia aberta ou com ordem
--     de autoridade. Cópia só parecida segue o caminho dela; idêntica com revisão aberta ou com menos de 72 horas espera.
--   * O caso só diz que o original saiu depois de o arquivo ter saído. Se ele ficar, a equipe é avisada.
--   * Pedido de autoridade sem ordem judicial tem lembrete aos 60 dias; sem data, a cada 6 meses.
--
-- Vem depois da 20261225376000 e da 20261225377000: as trocas são sobre o corpo que sai delas.

select set_config('lock_timeout', '2s', true);

do $exige$
begin
  if to_regprocedure('privado.foto_guardada_por_decisao(uuid)') is null or to_regprocedure('privado.apagar_conteudo_retirado_vencido()') is null
     or position('foto_guardada_por_decisao' in pg_get_functiondef('privado.foto_presa_a_caso(uuid)'::regprocedure)) = 0 then
    raise exception 'a 20261225376000 precisa estar aplicada antes desta';
  end if;
end $exige$;

alter table privado.guarda_menor add column original_apagado_em timestamptz;
comment on column privado.guarda_menor.original_apagado_em is 'Quando se conferiu que o arquivo e o texto originais saíram. Nulo: ainda existem, ou não foi conferido.';

-- ── 1. A cópia barrada: idêntica ou só parecida ───────────────────────────────
-- A barrada pode ser só muito parecida, e de outra pessoa. O que se leu dela sai quando ela deixa a análise, então a resposta
-- se anota ao barrar. Sem a anotação, conta como parecida.
alter table privado.foto_barrada add column identica boolean not null default false;
comment on column privado.foto_barrada.identica is 'O arquivo barrado é o mesmo, byte a byte, do código que o barrou. Falso: parecido, ou não se sabe.';

create function privado.anotar_barrada_identica()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  new.identica := exists (select 1 from privado.foto_conferida f join privado.codigo_de_reenvio c on c.exato = any (f.exatos)
                           where f.midia_id = new.midia_id and c.id = new.codigo_id);
  return new;
end $$;
revoke execute on function privado.anotar_barrada_identica() from public, anon, authenticated;
create trigger foto_barrada_identica before insert or update of codigo_id on privado.foto_barrada
  for each row execute function privado.anotar_barrada_identica();

-- Quem teve a foto barrada ainda tem o que fazer: o prazo de pedir a revisão, ou o pedido sem resposta.
create function privado.copia_barrada_espera(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.foto_barrada b where b.midia_id = p_midia and b.barrada_em > privado.agora() - interval '72 hours')
      or exists (select 1 from privado.revisao_de_foto r where r.midia_id = p_midia and r.encerrada_em is null
                    and (r.decisao is null or (r.decisao = 'aprovada' and r.publicada_em is null)))
$$;

-- ── 2. Quando o original pode sair ────────────────────────────────────────────
-- Só conteúdo retirado, de caso com indício, comunicado e validado, com todos os casos separados dele com fim e nenhuma
-- denúncia aberta sobre ele.
create function privado.conteudo_validado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
           select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
            where d.escondido_id = p_escondido and g.marca = 'indicio' and g.comunicado_em is not null and g.validado_em is not null
              and not privado.falta_fim_no_conteudo(d.ocorrencia_id))
     and exists (select 1 from privado.conteudo_escondido e where e.id = p_escondido and e.decisao = 'retirar' and e.devolvido_em is null)
     and not exists (
           select 1 from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
            where d.escondido_id = p_escondido and o.resolvido_em is null)
$$;

-- Caso separado que ainda segura o original.
create function privado.conteudo_segurado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.conteudo_separado(p_escondido) and not privado.conteudo_validado(p_escondido)
$$;

-- A cópia que sai pela validação.
create function privado.copia_sai_na_validacao(p_midia uuid, p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.conteudo_validado(p_escondido)
     and exists (select 1 from privado.foto_barrada b where b.midia_id = p_midia and b.identica)
     and not privado.copia_barrada_espera(p_midia)
$$;
revoke execute on function privado.conteudo_validado(uuid), privado.conteudo_segurado(uuid), privado.copia_barrada_espera(uuid),
  privado.copia_sai_na_validacao(uuid, uuid) from public, anon, authenticated;

-- ── 3. A conferência do que saiu ──────────────────────────────────────────────
-- O estado da mídia não basta: uma rotina antiga a marca como expurgada ao pedir. Vale o arquivo no armazenamento.
create function privado.arquivo_da_foto_existe(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.midia m join storage.objects o
                   on o.bucket_id = 'midia-perfil' and o.name in (m.storage_path, replace(m.storage_path, '.jpg', '_thumb.jpg'))
                  where m.id = p_midia)
$$;

-- As cópias idênticas do caso que ainda têm arquivo, e por quê.
create function privado.copias_identicas(p_escondido uuid)
returns table (midia_id uuid, esperando boolean, presa boolean) language sql stable security definer set search_path to '' as $$
  select b.midia_id, privado.copia_barrada_espera(b.midia_id),
         privado.foto_presa_a_caso(b.midia_id) or cardinality(privado.ordens_que_prendem('foto', b.midia_id)) > 0
    from privado.foto_barrada b join privado.codigo_do_caso k on k.codigo_id = b.codigo_id
   where k.escondido_id = p_escondido and b.identica and privado.arquivo_da_foto_existe(b.midia_id)
$$;

-- O que já devia ter saído e ainda está lá.
create function privado.original_existe(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select case e.conteudo
           when 'foto_perfil' then privado.arquivo_da_foto_existe(e.referencia)
             or exists (select 1 from privado.copias_identicas(e.id) c where not c.esperando and not c.presa)
           else e.original ?| array['apresentacao', 'onde_trabalhei', 'cursos', 'servicos', 'recado', 'motivo', 'evento_nome']
             or exists (select 1 from privado.texto_da_vaga_ocultado t
                         where e.conteudo = 'texto_vaga' and t.vaga_id in (select privado.vagas_do_registro(e.id))
                           and (t.responsavel_local <> 'Texto não disponível' or t.traje is not null or t.observacoes is not null))
         end
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

create function privado.conferir_original_apagado()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_c      record;
  v_total  integer := 0;
  v_alerta text;
begin
  for v_c in select g.ocorrencia_id, g.validado_em, d.escondido_id
               from privado.guarda_menor g join privado.denuncia_detalhe d on d.ocorrencia_id = g.ocorrencia_id
              where g.validado_em is not null and g.original_apagado_em is null and d.escondido_id is not null
                and privado.conteudo_validado(d.escondido_id) loop
    v_alerta := 'caso_separado_arquivo_ficou_' || left(replace(v_c.ocorrencia_id::text, '-', ''), 8);
    if privado.original_existe(v_c.escondido_id) then
      if v_c.validado_em < (privado.agora() at time zone 'America/Sao_Paulo')::date then
        v_total := v_total + privado.emitir_alerta(v_alerta, 1)::int;
      end if;
    elsif not exists (select 1 from privado.copias_identicas(v_c.escondido_id) c where c.esperando) then
      -- O original saiu. Cópia que outro caso ou uma ordem segura: a equipe é avisada uma vez só.
      if exists (select 1 from privado.copias_identicas(v_c.escondido_id)) then
        v_total := v_total + privado.emitir_alerta(v_alerta, 1)::int;
      end if;
      update privado.guarda_menor g set original_apagado_em = privado.agora() where g.ocorrencia_id = v_c.ocorrencia_id;
    end if;
  end loop;
  return v_total;
end $$;

-- ── 4. Apagar ─────────────────────────────────────────────────────────────────
-- A rotina de sempre apaga o que está vencido; validado o conteúdo, ele entra nela na hora. As cópias barradas saem junto.
create function privado.apagar_original_validado(p_escondido uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_e  privado.conteudo_escondido%rowtype;
  v_id uuid;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido;
  if not found then
    return jsonb_build_object('apaga', false);
  end if;
  if v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null then
    return jsonb_build_object('apaga', false, 'porque', 'nao_retirado');
  end if;
  if not privado.conteudo_validado(p_escondido) then
    return jsonb_build_object('apaga', false);
  end if;
  -- Outro caso, comum ou separado, ou uma ordem de autoridade que ainda precisa: não sai.
  if (v_e.conteudo = 'foto_perfil' and (privado.foto_presa_a_caso(v_e.referencia)
                                        or cardinality(privado.ordens_que_prendem('foto', v_e.referencia)) > 0))
     or (v_e.conteudo <> 'foto_perfil' and privado.retirada_ainda_presa(v_e.id)) then
    return jsonb_build_object('apaga', false, 'porque', 'outro_caso_ou_ordem');
  end if;
  perform privado.apagar_conteudo_retirado_vencido();
  perform privado.soltar_fotos_guardadas_pelo_caso();
  for v_id in select b.midia_id from privado.foto_barrada b join privado.codigo_do_caso k on k.codigo_id = b.codigo_id
               where k.escondido_id = p_escondido and b.identica and not privado.foto_presa_a_caso(b.midia_id) loop
    perform privado.pedir_expurgo_da_foto(v_id);
  end loop;
  return jsonb_build_object('apaga', true, 'o_que', case when v_e.conteudo = 'foto_perfil' then 'foto' else 'texto' end,
    'copias_depois', exists (select 1 from privado.copias_identicas(p_escondido) c where c.esperando));
end $$;
revoke execute on function privado.arquivo_da_foto_existe(uuid), privado.copias_identicas(uuid), privado.original_existe(uuid),
  privado.conferir_original_apagado(), privado.apagar_original_validado(uuid) from public, anon, authenticated;

-- Solto o último caso, o conteúdo retirado por denúncia urgente volta à regra dos 6 meses: quem solta fica sabendo quando.
create function privado.aviso_do_original(p_ocorrencia uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_em date;
begin
  select greatest(((e.decidido_em + interval '6 months') at time zone 'America/Sao_Paulo')::date,
                  (privado.agora() at time zone 'America/Sao_Paulo')::date)
    into v_em
    from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = p_ocorrencia and e.decisao = 'retirar' and e.devolvido_em is null and not privado.conteudo_separado(e.id)
     and privado.retirada_urgente(e.id) and privado.original_existe(e.id);
  if v_em is null then
    return '{}'::jsonb;
  end if;
  raise notice 'Era o último caso separado: a rotina diária vai apagar o original a partir de %, se nada mais o segurar. Não tem volta.', to_char(v_em, 'DD/MM/YYYY');
  return jsonb_build_object('original_sai_em', v_em);
end $$;
revoke execute on function privado.aviso_do_original(uuid) from public, anon, authenticated;

-- ── 5. O pedido de autoridade ─────────────────────────────────────────────────
alter table privado.ordem_de_autoridade
  add column judicial          boolean not null default false,
  add column judicial_por      uuid references public.usuario (id),
  add column judicial_em       timestamptz,
  add column lembrado_juiz_em  timestamptz,
  add column lembrado_data_em  timestamptz;
comment on column privado.ordem_de_autoridade.judicial is 'Há ordem judicial. Sem ela, a equipe é lembrada aos 60 dias.';

create function privado.operacao_marcar_ordem_judicial(p_ordem uuid, p_operador uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  -- Fica quem marcou primeiro: repetir não troca.
  update privado.ordem_de_autoridade
     set judicial = true, judicial_por = coalesce(judicial_por, p_operador), judicial_em = coalesce(judicial_em, privado.agora())
   where id = p_ordem;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ordem_id');
  end if;
  return true;
end $$;

create function privado.vigiar_ordens()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_o     privado.ordem_de_autoridade%rowtype;
  v_agora timestamptz := privado.agora();
  v_total integer := 0;
  v_curto text;
begin
  for v_o in select * from privado.ordem_de_autoridade o where o.encerrada_em is null for no key update skip locked loop
    v_curto := left(replace(v_o.id::text, '-', ''), 8);
    -- Sem ordem judicial: um lembrete aos 60 dias. Sem data: revisão a cada 6 meses. Um pedido pode ter os dois, cada um no seu relógio.
    if not v_o.judicial and v_o.lembrado_juiz_em is null and v_o.criada_em <= v_agora - interval '60 days'
       and privado.emitir_alerta('ordem_sem_juiz_' || v_curto, 1) then
      update privado.ordem_de_autoridade set lembrado_juiz_em = v_agora where id = v_o.id;
      v_total := v_total + 1;
    end if;
    if v_o.vale_ate is null and coalesce(v_o.lembrado_data_em, v_o.criada_em) <= v_agora - interval '6 months'
       and privado.emitir_alerta('ordem_sem_data_' || v_curto, 1) then
      update privado.ordem_de_autoridade set lembrado_data_em = v_agora where id = v_o.id;
      v_total := v_total + 1;
    end if;
  end loop;
  return v_total;
end $$;
revoke execute on function privado.operacao_marcar_ordem_judicial(uuid, uuid), privado.vigiar_ordens() from public, anon, authenticated;
grant  execute on function privado.operacao_marcar_ordem_judicial(uuid, uuid) to service_role;

-- ── 6. Trocas pontuais, cada uma conferida ────────────────────────────────────
do $troca$
declare
  t record;
  v_def text;
begin
  for t in select * from (values
    -- Validado o conteúdo, o caso separado deixa de prender a foto; a denúncia aberta continua prendendo.
    ('privado.foto_presa_a_denuncia(uuid)',
     'and (o.resolvido_em is null or privado.denuncia_separada(o.id)))',
     'and (o.resolvido_em is null or (privado.denuncia_separada(o.id) and not exists (select 1 from privado.denuncia_detalhe v where v.ocorrencia_id = o.id and privado.conteudo_validado(v.escondido_id)))))'),
    ('privado.copia_de_caso_separado(uuid)',
     'privado.conteudo_separado(k.escondido_id)',
     'privado.conteudo_separado(k.escondido_id) and not privado.copia_sai_na_validacao(b.midia_id, k.escondido_id)'),
    ('privado.foto_guardada_por_decisao(uuid)',
     'and privado.retirada_urgente(e.id))', 'and privado.retirada_urgente(e.id) and not privado.conteudo_validado(e.id))'),
    ('privado.retirada_ainda_presa(uuid)',
     'select privado.conteudo_separado(e.id)', 'select privado.conteudo_segurado(e.id)'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'c.decidido_em <= privado.agora() - interval ''6 months''',
     '(c.decidido_em <= privado.agora() - interval ''6 months'' or privado.conteudo_validado(c.id))'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'continue when not privado.retirada_urgente(e.id) or privado.retirada_ainda_presa(e.id);',
     'continue when not (privado.retirada_urgente(e.id) or privado.conteudo_validado(e.id)) or privado.retirada_ainda_presa(e.id);'),
    -- A validação apaga na hora, e diz o que apagou.
    ('privado.operacao_registrar_validacao(uuid,date,uuid)',
     E'return jsonb_build_object(''ocorrencia_id'', v_id, ''validado_em'', v_em, ''guarda_ate'', privado.fim_da_guarda_menor(v_id));',
     E'return jsonb_build_object(''ocorrencia_id'', v_id, ''validado_em'', v_em, ''guarda_ate'', privado.fim_da_guarda_menor(v_id))\n    || privado.apagar_original_validado((select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = v_id));'),
    ('privado.verificar_saude()',
     'return v_alertas;',
     E'begin\n    v_alertas := v_alertas + privado.conferir_original_apagado() + privado.vigiar_ordens();\n  exception when others then\n    raise warning ''conferência do original e das ordens falhou (%)'', sqlstate;\n    v_alertas := v_alertas + privado.emitir_alerta(''caso_separado_guarda_falhou'', 1)::int;\n  end;\n  return v_alertas;')
    ,
    -- Apagado o original, o aviso repetido não acha o que esconder: liga-se pelo mesmo lugar, se nada daquele tipo está no ar.
    ('privado.operacao_encerrar_repetido(uuid,uuid,text,uuid)',
     '-- O mesmo conteúdo, e não outro da mesma conta.',
     $depois$update privado.denuncia_detalhe r set escondido_id = k.escondido_id
    from privado.denuncia_detalhe k, public.ocorrencia o, public.ocorrencia c
   where r.ocorrencia_id = v_id and k.ocorrencia_id = v_caso and o.id = v_id and c.id = v_caso
     and r.escondido_id is null and r.conteudo = k.conteudo and r.vaga_id is not distinct from k.vaga_id
     and o.usuario_id is not distinct from c.usuario_id and o.estabelecimento_id is not distinct from c.estabelecimento_id
     and (r.conteudo <> 'recado_chamada' or o.chamada_id = c.chamada_id) and (r.conteudo <> 'motivo_cancelamento' or o.turno_id = c.turno_id)
     -- Texto do perfil ou recado escrito de novo é outro conteúdo.
     and (r.conteudo <> 'texto_perfil' or not exists (
           select 1 from public.profissional p left join public.profissional_servico s on s.profissional_id = p.id
            where p.usuario_id = o.usuario_id
              and (p.apresentacao is not null or p.onde_trabalhei is not null or coalesce(cardinality(p.cursos), 0) > 0
                   or s.descricao_pacote is not null or s.inclui is not null)))
     and (r.conteudo <> 'recado_chamada' or not exists (select 1 from public.chamada h where h.id = o.chamada_id and h.recado is not null))
     and exists (select 1 from privado.conteudo_escondido e where e.id = k.escondido_id and e.decisao = 'retirar')
     and (r.conteudo <> 'foto_perfil' or not exists (
           select 1 from privado.midia p where p.tipo = 'foto_perfil' and p.estado in ('aprovada', 'ocultada', 'em_analise')
              and (p.estabelecimento_id = o.estabelecimento_id or (p.estabelecimento_id is null and p.dono_usuario_id = o.usuario_id))));
  -- O mesmo conteúdo, e não outro da mesma conta.$depois$)
    ,
    -- Aviso novo por violência ou risco não entra como repetido de caso "sem indício": é fato novo, como a imagem íntima.
    ('privado.operacao_encerrar_repetido(uuid,uuid,text,uuid)',
     $antes$if privado.motivo_do_caso(v_id) = 'conteudo_intimo'$antes$,
     $depois$if (privado.motivo_do_caso(v_id) = 'conteudo_intimo'
       or privado.motivo_do_caso(v_id) in ('violencia_mulher', 'risco_seguranca')
          and exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null))$depois$),
    -- Com outra retirada ligada ao caso, além da decisão sobre ele, "não é menor" não solta sozinho: falta escolher a regra.
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     'if v_e.decisao is not null then',
     'if v_e.decisao is not null and not exists (select 1 from privado.retiradas_ligadas(v_id) r (id) where r.id is distinct from v_e.id) then')
    ,
    -- Quem solta o último caso fica sabendo que o original vai ser apagado.
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $antes$'marca', v_marca, 'decisao_anterior', v_e.decisao);$antes$,
     $depois$'marca', v_marca, 'decisao_anterior', v_e.decisao) || privado.aviso_do_original(v_id);$depois$),
    ('privado.operacao_decidir_aviso_menor(uuid,text,text,uuid)',
     $antes$'marca', 'sem_indicio', 'aviso', 'solto');$antes$,
     $depois$'marca', 'sem_indicio', 'aviso', 'solto') || privado.aviso_do_original(v_id);$depois$)
  ) v (funcao, antes, depois)
  loop
    v_def := pg_get_functiondef(t.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception '% não está como se esperava', t.funcao;
    end if;
    execute replace(v_def, t.antes, t.depois);
  end loop;
end $troca$;
