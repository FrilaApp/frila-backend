-- Volta de 20261225345000_reexibir_confere_os_casos_da_vaga.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-reexibir-confere-os-casos-da-vaga.sql
-- Tira os trechos acrescentados e apaga as três funções novas. Não há dado a desfazer.

begin;
set local lock_timeout = '2s';

do $desfaz$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)', E'  perform privado.travar_vagas_da_denuncia(v_id);\n'),
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)',
     E'    if privado.vaga_com_caso_separado(v_vaga_id) then\n      perform public.erro(409, \'conteudo_em_denuncia\', \'vaga_id\');\n    end if;\n'),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     E'    if privado.vaga_com_caso_separado(v_vaga_id) then\n      perform public.erro(409, \'conteudo_em_denuncia\', \'vaga_id\');\n    end if;\n')
  ) x (funcao, trecho) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.trecho, ''))) <> length(r.trecho) then
      raise exception '%: o trecho a tirar não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.trecho, '');
  end loop;
end $desfaz$;

drop function privado.travar_vagas_da_denuncia(uuid);
drop function privado.vaga_com_caso_separado(uuid);
drop function privado.vagas_da_denuncia(uuid);

commit;
