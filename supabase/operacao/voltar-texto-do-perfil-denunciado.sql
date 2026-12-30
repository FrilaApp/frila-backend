-- Volta de 20261225416000_texto_do_perfil_denunciado.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Roda antes de voltar-ordem-na-denuncia.sql. As cópias já feitas ficam na guarda, presas pela ordem delas, e o registro das
-- cópias à mão fica; o código de conferência das denúncias sai. Depois, apague a linha da migração em
-- supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.ordens_na_denuncia(text,uuid)',
     $a$
           -- A cópia do texto do perfil tem a chave da ordem.
           when 'perfil' then m.id = p_id and d.conteudo = 'texto_perfil'$a$,
     ''),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     E'perform privado.copiar_perfil_e_avisar(v_id);\n  return v_id;',
     'return v_id;'),
    ('privado.operacao_resumo_da_ordem(uuid,uuid)',
     $a$'copia_do_perfil', (select i.situacao from privado.copia_do_perfil_incompleta i where i.ordem_id = v_o.id),
      'texto_de_perfil', v_o.alvo$a$,
     $b$'texto_de_perfil', v_o.alvo$b$),
    ('privado.denuncia_da_versao(uuid,uuid)',
     $a$
                     when 'texto_perfil' then privado.texto_da_peca(e.original) is null and privado.texto_da_peca(e.nao_voltou) is null$a$, ''),
    ('privado.executar_retencao_diaria()',
     $a$['impressoes_do_perfil_vencidas', 'privado.limpar_impressoes_do_perfil()'],
    $a$, ''),
    ('privado.travar_ordens_para_apagar()',
     $a$     or exists (select 1 from privado.impressao_do_perfil i join public.ocorrencia o on o.id = i.ocorrencia_id
                 join public.usuario u on u.id = o.usuario_id
                 where ((o.resolvido_em at time zone 'America/Sao_Paulo') + interval '6 months') at time zone 'America/Sao_Paulo' <= privado.agora() or u.estado = 'anonimizada')
$a$, '')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

drop trigger denuncia_detalhe_anota_a_impressao on privado.denuncia_detalhe;
drop function privado.operacao_copiar_perfil_na_ordem(uuid, text, uuid, text), privado.limpar_impressoes_do_perfil(),
  privado.impressoes_do_perfil_vencidas(), privado.copiar_perfil_e_avisar(uuid), privado.guardar_perfil_na_ordem(uuid),
  privado.anotar_impressao_do_perfil(), privado.marca_do_trecho(bytea, text), privado.trechos_do_texto(jsonb), privado.texto_do_perfil(uuid);
drop table privado.impressao_do_perfil, privado.copia_do_perfil_incompleta;
-- A guarda segue aceitando a origem 'perfil', e privado.copia_manual_do_perfil fica: há cópias e registro.
