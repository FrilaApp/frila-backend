-- Volta de 20261225419000_copia_do_texto_escondido_por_outra_denuncia.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Roda antes de voltar-texto-do-perfil-denunciado.sql. As cópias já feitas ficam na guarda, e os registros de quem leu e de quem
-- copiou ficam, com as colunas novas, sem apagamento na rotina. A leitura da guarda volta à regra anterior. Depois, apague a linha da migração em
-- supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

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
     'privado.relacao_com_a_leitura(p_caso, p_operador)',
     'privado.tem_relacao_com_o_caso(p_caso, p_operador)'),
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
  privado.operacao_copiar_escondido_na_ordem(uuid, uuid, integer[], text, uuid, text), privado.operacao_ver_escondido(uuid, uuid, text, uuid),
  privado.versao_do_escondido(uuid), privado.trechos_do_escondido(uuid, uuid), privado.escondido_para_a_ordem(uuid, uuid, uuid),
  privado.impedido_no_registro(uuid, uuid), privado.relacao_com_a_leitura(uuid, uuid), privado.limpar_registros_das_copias(),
  privado.fim_da_ordem(uuid);

drop trigger copia_manual_do_perfil_completa on privado.copia_manual_do_perfil;
drop function privado.completar_registro_da_copia(), privado.operacao_copiar_perfil_na_ordem(uuid, text, uuid, text, text);
alter function privado.copiar_perfil_na_ordem(uuid, text, uuid, text) rename to operacao_copiar_perfil_na_ordem;
