-- Marca e correção do conteúdo classificado (20261225424000). A regra está no roteiro interno da equipe.
-- Vem depois de 20261225422000.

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
                   union select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = p_retirada);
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
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $a$v_antes.comunicado_em is not null or (v_e.decisao is not null$a$,
     $b$v_antes.comunicado_em is not null or (v_marca = 'nao_menor' and v_e.decisao is not null$b$),
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $a$if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in$a$,
     $b$if privado.conteudo_ja_fora(v_id) then
      if (v_aviso = 'foto') <> (coalesce(v_e.conteudo, 'foto_perfil') = 'foto_perfil') then
        perform public.erro(422, 'campo_invalido', 'aviso');
      end if;
      perform privado.classificar_sem_refazer(v_id, v_op);
    else
    if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in$b$),
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     E'false, ''crianca'');\n    perform set_config(''privado.guarda_menor'', '''', true);',
     E'false, ''crianca'');\n    perform set_config(''privado.guarda_menor'', '''', true);\n    end if;'),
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
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'marca_e_correcao: o trecho esperado não está uma vez só em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $marca$;

revoke all on function privado.confirmar_por_outra_pessoa(uuid, text, text, uuid), privado.conteudo_ja_fora(uuid),
  privado.classificar_sem_refazer(uuid, uuid) from public, anon, authenticated;
