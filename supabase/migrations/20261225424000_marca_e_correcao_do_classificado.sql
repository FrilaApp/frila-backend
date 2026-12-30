-- Marca e correção do conteúdo classificado (20261225424000). A regra está no roteiro interno da equipe.
-- Vem depois de 20261225417000 e de 20261225422000.

-- ── 1. A proposta que espera outra pessoa ────────────────────────────────────
create table privado.proposta_de_correcao (
  retirada     uuid        primary key,
  regra        text        not null,
  motivo       text        not null,
  proposto_por uuid        not null references public.usuario (id),
  proposto_em  timestamptz not null
);
comment on table privado.proposta_de_correcao is 'Correção de classificação à espera de outra pessoa. A regra está no roteiro interno.';
alter table privado.proposta_de_correcao enable row level security;
revoke all on privado.proposta_de_correcao from public, anon, authenticated, service_role;

create function privado.confirmar_por_outra_pessoa(p_retirada uuid, p_regra text, p_motivo text, p_operador uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_p     privado.proposta_de_correcao%rowtype;
  v_casos uuid[];
begin
  v_casos := array(select d.ocorrencia_id from privado.denuncia_detalhe d where d.escondido_id = p_retirada
                   union select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = p_retirada
                   union select c.ocorrencia_id from privado.retiradas() x
                     cross join lateral privado.casos_do_classificado(x.conteudo, privado.alvo_da_guarda(x.conteudo, x.retirada, x.referencia)) c
                    where x.retirada = p_retirada);
  if exists (select 1 from privado.guarda_menor g
              where g.ocorrencia_id = any (v_casos) and (g.marca = 'indicio' or g.comunicado_em is not null)) then
    perform public.erro(409, 'caso_com_indicio', 'retirada');
  end if;
  select * into v_p from privado.proposta_de_correcao p where p.retirada = p_retirada for update;
  if not found or v_p.proposto_por = p_operador or v_p.regra <> p_regra then
    insert into privado.proposta_de_correcao as p (retirada, regra, motivo, proposto_por, proposto_em)
    values (p_retirada, p_regra, p_motivo, p_operador, privado.agora())
    on conflict (retirada) do update
      set regra = excluded.regra, motivo = excluded.motivo, proposto_por = excluded.proposto_por, proposto_em = excluded.proposto_em;
    insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
    values ('suporte', p_operador, 'Correção de classificação proposta para ' || p_regra || ', retirada ' || p_retirada || ': ' || p_motivo,
            privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
    raise notice 'Proposta registrada. Nada muda até outra pessoa, sem relação com o caso, rodar o mesmo comando com o motivo dela.';
    return false;
  end if;
  -- Quem propôs também tem de continuar sem relação com o caso.
  perform privado.exigir_equipe_sem_relacao(v_p.proposto_por, x.id) from unnest(v_casos) x (id);
  delete from privado.proposta_de_correcao p where p.retirada = p_retirada;
  -- A marca que a correção desfaz passa a "não é menor", com o histórico.
  update privado.guarda_menor g
     set marca = 'nao_menor', historico = g.historico || (to_jsonb(g) - 'historico' - 'ocorrencia_id'),
         marcado_por = p_operador, marcado_em = privado.agora(), motivo = p_motivo, aviso_decisao = null,
         aviso_decidido_em = null, aviso_decidido_por = null
   where g.ocorrencia_id = any (v_casos) and g.marca = 'sem_indicio';
  return true;
end $$;

-- ── 2. A marca em conteúdo que já saiu ───────────────────────────────────────
create function privado.conteudo_ja_fora(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                  where d.ocorrencia_id = p_ocorrencia and e.decisao = 'retirar' and e.devolvido_em is null)
      or exists (select 1 from public.ocorrencia o join privado.decisao_da_foto f on f.midia_id = o.midia_id
                  where o.id = p_ocorrencia and f.situacao = 'retirado')
      or exists (select 1 from privado.retirada_ligada_a_denuncia l join privado.regra_da_decisao r on r.ocorrencia_id = l.retirada
                  join public.ocorrencia o on o.id = r.ocorrencia_id and o.tipo = 'suporte'
                  where l.ocorrencia_id = p_ocorrencia
                    and not exists (select 1 from privado.devolucao_da_retirada v where v.retirada_id = l.retirada))
$$;

-- Só a classificação: a decisão, a data e os e-mails dela ficam como estão.
create function privado.classificar_sem_refazer(p_ocorrencia uuid, p_operador uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  r   uuid;
  v_n integer := 0;
begin
  perform privado.ligar_denuncia(p_ocorrencia);
  perform set_config('frila.troca_de_classificacao', 'correcao', true);
  for r in
    select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia and d.escondido_id is not null
    union
    select x.retirada from privado.retiradas_ligadas(p_ocorrencia) x (retirada)
  loop
    perform privado.gravar_classificacao(r, 'crianca', p_operador);
    v_n := v_n + 1;
  end loop;
  perform set_config('frila.troca_de_classificacao', '', true);
  if v_n = 0 then
    perform public.erro(409, 'sem_texto_aprovado');
  end if;
end $$;

-- ── 3. Os comandos ───────────────────────────────────────────────────────────
do $marca$
declare
  r        record;
  v_funcao text;
  v_def    text;
begin
  for r in select * from (values
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $a$v_antes.comunicado_em is not null or (v_e.decisao is not null$a$,
     $b$v_antes.comunicado_em is not null or (v_marca = 'nao_menor' and v_e.decisao is not null$b$),
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $a$if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in$a$,
     $b$perform privado.ligar_denuncia(v_id);
    if privado.conteudo_ja_fora(v_id) or v_e.id is null then
      if (v_aviso = 'foto') <> (coalesce(v_e.conteudo, (select 'foto_perfil' from public.ocorrencia o
                                                         where o.id = v_id and o.midia_id is not null), 'texto') = 'foto_perfil') then
        perform public.erro(422, 'campo_invalido', 'aviso');
      end if;
      if privado.conteudo_ja_fora(v_id) then
        perform privado.classificar_sem_refazer(v_id, v_op);
      end if;
      -- O aviso novo sobre o que já tem decisão se encerra com ela, sem refazê-la.
      if v_e.decisao = 'retirar' and v_e.devolvido_em is null
         and exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null) then
        perform set_config('privado.guarda_menor', 'on', true);
        perform privado.aplicar_decisao(v_id, 'retirar',
          case v_aviso when 'foto' then 'aparece na foto uma criança ou um adolescente'
                       when 'dados' then 'o texto traz dados de uma criança ou de um adolescente'
                       else 'o texto fala de uma pessoa com menos de 18 anos trabalhando' end, v_op,
          array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
        perform set_config('privado.guarda_menor', '', true);
      end if;
    else
    if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in$b$),
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     E'false, ''crianca'');\n    perform set_config(''privado.guarda_menor'', '''', true);',
     E'false, ''crianca'');\n    perform set_config(''privado.guarda_menor'', '''', true);\n    end if;'),
    -- Sem conteúdo escondido não há e-mail sobre ele.
    ('privado.operacao_decidir_aviso_menor(uuid,text,text,uuid)',
     $a$'escondido_id', v_e) as corpo$a$,
     $b$'escondido_id', v_e) as corpo where v_e is not null$b$),
    ('privado.operacao_liberar_com_regra(uuid,text,uuid,text)',
     'perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);',
     E'perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);\n'
     || E'  if v_regra = ''crianca'' and exists (select 1 from privado.casos_do_conteudo(v_id) c (id)\n'
     || E'                                       join privado.guarda_menor g on g.ocorrencia_id = c.id where g.marca = ''nao_menor'') then\n'
     || E'    perform public.erro(409, ''marca_nao_menor'', ''regra'');\n  end if;'),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $a$operacao_corrigir_classificacao.regra <> 'termos'$a$,
     $b$operacao_corrigir_classificacao.regra not in ('termos', 'nenhuma')$b$),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $a$perform set_config('frila.troca_de_classificacao', 'correcao', true);$a$,
     $b$if operacao_corrigir_classificacao.regra = 'nenhuma' and v_antes is distinct from 'crianca' then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if v_antes = 'crianca' and not privado.confirmar_por_outra_pessoa(v_id, operacao_corrigir_classificacao.regra, v_motivo,
                                                                    operacao_corrigir_classificacao.operador_id) then
    return false;
  end if;
  if operacao_corrigir_classificacao.regra = 'nenhuma' then
    raise notice 'Sem regra violada: a volta ao ar é pelo devolver.';
  end if;
  perform set_config('frila.troca_de_classificacao', 'correcao', true);$b$),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     'privado.gravar_classificacao(v_id, operacao_corrigir_classificacao.regra,',
     'privado.gravar_classificacao(v_id, case when operacao_corrigir_classificacao.regra = ''nenhuma'' then ''pendente'' else operacao_corrigir_classificacao.regra end,')
  ) x (funcao, antes, depois) loop
    -- Os trechos de uma função vêm juntos, e ela é recriada uma vez, já inteira.
    if r.funcao is distinct from v_funcao then
      if v_funcao is not null then
        execute v_def;
      end if;
      v_funcao := r.funcao;
      v_def := pg_get_functiondef(r.funcao::regprocedure);
    end if;
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'marca_e_correcao: o trecho esperado não está uma vez só em %', r.funcao;
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;
end $marca$;

-- ── 4. O aviso depois da guarda, sem confirmação (20261225417000) ────────────
create function privado.guardar_pedido_da_guarda()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.aviso_pedido (pendencia, desde) values ('guarda:' || right(new.codigo, 32)::uuid, new.ultimo_em)
  on conflict (pendencia) do nothing;
  return null;
end $$;
create trigger alerta_pedido_da_guarda after insert or update of ultimo_em on privado.alerta_emitido
  for each row when (new.codigo ~ '^apagamento_em_7_dias_guarda_[0-9a-f]{32}$')
  execute function privado.guardar_pedido_da_guarda();

-- Quem confirma não pode ter relação com nenhum caso nem ser quem publicou.
create function privado.exigir_sem_relacao_com_a_guarda(p_operador uuid, p_soltura uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  g privado.guarda_do_classificado%rowtype;
begin
  select * into g from privado.guarda_do_classificado x where x.soltura = p_soltura;
  if not found then
    return;
  end if;
  perform privado.exigir_equipe_sem_relacao(p_operador, c.ocorrencia_id)
     from privado.casos_do_classificado(g.conteudo, g.alvo) c;
  perform privado.operacao_exigir_operador(p_operador, coalesce(
    (select m.dono_usuario_id from privado.midia m where g.conteudo = 'foto_perfil' and m.id = g.alvo),
    (select privado.quem_publicou(e.conteudo, e.referencia) from privado.conteudo_escondido e
      where e.id = g.alvo and g.conteudo <> 'foto_perfil'),
    (select o.usuario_id from public.ocorrencia o where o.id = g.alvo and o.tipo = 'suporte')));
end $$;

do $aviso$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.pendencia_de_aviso(text,uuid,boolean)',
     $a$  select i.chave, i.vence_em from item i where$a$,
     $b$  , guarda as (
    select 'guarda:' || g.soltura as chave, g.solta_em + interval '8 days' as vence_em
      from privado.guarda_do_classificado g
     where p_tipo = 'guarda' and g.soltura = p_alvo and g.aviso_confirmado_em is null and g.aviso_emitido_em is not null
       and privado.guarda_do_registro_vale(g.conteudo, g.alvo))
  select i.chave, i.vence_em from (select * from item union all select * from guarda) i where$b$),
    ('privado.pendencias_do_protocolo(uuid)',
     $a$           where privado.protocolo_da_retirada(c.id) = p_protocolo) x$a$,
     $b$           where privado.protocolo_da_retirada(c.id) = p_protocolo
          union all
          select 'guarda', g.soltura from privado.guarda_do_classificado g
           where g.soltura is not null and privado.protocolo_do_classificado(g.conteudo, g.alvo) = p_protocolo) x$b$),
    ('privado.pendencias_de_aviso()',
     $a$from privado.conteudo_escondido e where e.decisao = 'retirar' and e.aviso_de_apagamento_em is null) x$a$,
     $b$from privado.conteudo_escondido e where e.decisao = 'retirar' and e.aviso_de_apagamento_em is null
          union all
          select privado.protocolo_do_classificado(g.conteudo, g.alvo), 'guarda', g.soltura
            from privado.guarda_do_classificado g where g.soltura is not null and g.aviso_confirmado_em is null) x$b$),
    ('privado.o_que_segura_o_aviso(uuid)',
     $a$    if r.tipo = 'retirada' then$a$,
     $b$    if r.tipo = 'guarda' then
      select exists (select 1 from privado.conteudo_escondido e where e.id = g.alvo and privado.ordem_sobre_o_registro(e.id))
             or g.conteudo = 'foto_perfil' and cardinality(privado.ordens_que_prendem('foto', g.alvo)) > 0,
             privado.contestacao_pendente(g.alvo),
             g.conteudo = 'foto_perfil' and privado.foto_presa_a_denuncia(g.alvo)
        into v_o, v_c, v_presa
        from privado.guarda_do_classificado g where g.soltura = r.alvo;
    elsif r.tipo = 'retirada' then$b$),
    ('privado.exigir_sem_relacao_com_o_aviso(uuid,uuid)',
     $a$    if r.tipo = 'retirada' then$a$,
     $b$    if r.tipo = 'guarda' then
      perform privado.exigir_sem_relacao_com_a_guarda(p_operador, r.alvo);
    elsif r.tipo = 'retirada' then$b$),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     $a$  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, v_oc);$a$,
     $b$  perform 1 from privado.guarda_do_classificado g
   where g.soltura is not null and privado.protocolo_do_classificado(g.conteudo, g.alvo) = v_oc
   order by g.conteudo, g.alvo for no key update;

  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, v_oc);$b$),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     $a$                     and privado.protocolo_da_retirada(e.id) = v_oc) then$a$,
     $b$                     and privado.protocolo_da_retirada(e.id) = v_oc)
       or exists (select 1 from privado.guarda_do_classificado g
                   where g.aviso_confirmado_em is not null and privado.protocolo_do_classificado(g.conteudo, g.alvo) = v_oc) then$b$),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     $a$  perform privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(v_oc::text, '-', ''));$a$,
     $b$  perform privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_guarda_' || replace(x.alvo::text, '-', ''))
     from unnest(v_tipos, v_alvos) x (tipo, alvo) where x.tipo = 'guarda';
  perform privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(v_oc::text, '-', ''));$b$),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     $a$                          when 'texto' then privado.texto_avisado_em(x.alvo) is not null$a$,
     $b$                          when 'texto' then privado.texto_avisado_em(x.alvo) is not null
                          when 'guarda' then exists (select 1 from privado.guarda_do_classificado g
                                                      where g.soltura = x.alvo and g.aviso_confirmado_em is not null)$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'marca_e_correcao: o trecho esperado não está uma vez só em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $aviso$;

revoke all on function privado.guardar_pedido_da_guarda(), privado.exigir_sem_relacao_com_a_guarda(uuid, uuid)
  from public, anon, authenticated;
revoke all on function privado.confirmar_por_outra_pessoa(uuid, text, text, uuid), privado.conteudo_ja_fora(uuid),
  privado.classificar_sem_refazer(uuid, uuid) from public, anon, authenticated;
