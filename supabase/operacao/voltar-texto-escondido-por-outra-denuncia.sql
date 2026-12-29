-- Volta de 20261225419000_copia_do_texto_escondido_por_outra_denuncia.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Roda antes de voltar-texto-do-perfil-denunciado.sql. As cópias já feitas ficam na guarda, e os registros de quem leu e de quem
-- copiou ficam, com as colunas novas, sem apagamento na rotina. A leitura da guarda volta à regra anterior. Depois, apague a linha da migração em
-- supabase_migrations.schema_migrations.
--
-- A volta recusa enquanto houver na guarda cópia que veio de outra denúncia: a leitura delas depende desta migração. Encerre as
-- ordens e deixe a limpeza da guarda rodar antes.

set local lock_timeout = '2s';

do $confere$
begin
  -- Trava antes de conferir: cópia nova espera a volta terminar.
  lock table privado.ordem_de_autoridade in share mode;
  if exists (select 1 from privado.copia_manual_do_perfil c
              where c.denuncia_de_origem is not null
                and exists (select 1 from privado.guarda_da_apuracao g where g.origem = 'perfil' and c.ordem_id = any (g.ordens))) then
    raise exception 'há cópia na guarda que veio de outra denúncia: encerre as ordens e deixe a limpeza da guarda rodar antes da volta';
  end if;
end $confere$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_resumo_da_ordem(uuid,uuid)',
     $a$'outra_denuncia', privado.texto_em_outra_denuncia(v_o.id, p_operador),
      'texto_de_perfil', v_o.alvo$a$,
     $b$'texto_de_perfil', v_o.alvo$b$),
    ('privado.operacao_ler_guarda(uuid,text,uuid)',
     $a$-- O impedimento e as peças, na mesma consulta: o que se conta, se anota e se entrega é o que foi conferido.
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
                 from jsonb_to_recordset(v_pecas) x (origem text, origem_id uuid, dados jsonb, guardado_em timestamptz);$a$,
     $b$select count(*) into v_linhas from privado.guarda_da_apuracao g where p_caso = any (g.casos || g.ordens);
  insert into privado.guarda_da_apuracao_leitura (operador_id, caso_id, motivo, linhas) values (p_operador, p_caso, btrim(p_motivo), v_linhas);
  return query select g.origem, g.origem_id, g.dados, g.guardado_em from privado.guarda_da_apuracao g
                where p_caso = any (g.casos || g.ordens) order by g.guardado_em, g.id;$b$),
    ('privado.operacao_ler_guarda(uuid,text,uuid)',
     $a$v_linhas integer;
  v_pecas jsonb;
  v_impedido boolean;
begin$a$,
     $b$v_linhas integer;
begin$b$),
    ('privado.operacao_ler_guarda(uuid,text,uuid)',
     $a$perform 1 from privado.ordem_de_autoridade m where m.id = p_caso for share;
  if privado.tem_relacao_com_o_caso(p_caso, p_operador) or privado.relacao_com_a_ordem(p_caso, p_operador) or privado.equipe_impedida(p_caso, p_operador)
     or privado.relacao_com_a_copia(p_caso, p_operador) then$a$,
     $b$if privado.tem_relacao_com_o_caso(p_caso, p_operador) or privado.relacao_com_a_ordem(p_caso, p_operador) or privado.equipe_impedida(p_caso, p_operador) then$b$),
    ('privado.denuncia_da_versao(uuid,uuid)',
     'and privado.texto_da_peca(e.nao_voltou) is null and privado.texto_da_peca(e.copia_sob_ordem -> ''original'') is null',
     'and privado.texto_da_peca(e.nao_voltou) is null'),
    ('privado.executar_retencao_diaria()',
     $a$['registros_da_copia_vencidos',     'privado.limpar_registros_das_copias()'],
    $a$, '')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

drop function privado.texto_em_outra_denuncia(uuid, uuid), privado.escondido_vence_em(uuid),
  privado.operacao_copiar_escondido_na_ordem(uuid, uuid, integer[], text, uuid, text, uuid),
  privado.operacao_ver_escondido(uuid, uuid, text, uuid, uuid),
  privado.lista_do_escondido(uuid, uuid), privado.versao_da_lista(uuid, jsonb, uuid), privado.versao_do_escondido(uuid), privado.texto_visivel(text), privado.trechos_do_escondido(uuid, uuid), privado.escondido_para_a_ordem(uuid, uuid, uuid),
  privado.impedido_no_registro(uuid, uuid), privado.relacao_com_a_copia(uuid, uuid), privado.limpar_registros_das_copias(),
  privado.fim_da_ordem(uuid);

drop trigger copia_manual_do_perfil_completa on privado.copia_manual_do_perfil;
drop function privado.completar_registro_da_copia(), privado.operacao_copiar_perfil_na_ordem(uuid, text, uuid, text, text);
alter function privado.copiar_perfil_na_ordem(uuid, text, uuid, text) rename to operacao_copiar_perfil_na_ordem;
