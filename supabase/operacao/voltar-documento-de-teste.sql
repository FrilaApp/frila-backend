-- A volta da migração 20261225160000. Vai ao servidor como migração nova, nunca à mão.
--
-- As operações voltam a perguntar por privado.documento_valido, o vigia deixa de avisar, e a tabela e a função saem. Antes da
-- primeira mudança confere cada função e o bloco do vigia; se outra migração mexeu neles, PARA sem trocar nada. Vai num bloco
-- só. As contas criadas com um número reservado continuam existindo, sem poder informar o número outra vez.

do $volta$
declare
  c_antes  constant text := 'privado.documento_aceito(';
  c_novo   constant text := 'privado.documento_valido(';
  c_bloco  constant text := $bloco$  -- Documento de teste: avisa sempre que houver linha na tabela.
  declare v_documentos_de_teste integer;
  begin
    select count(*) into v_documentos_de_teste from privado.documento_de_teste;
    if v_documentos_de_teste > 0 and privado.emitir_alerta('documento_de_teste_no_banco', v_documentos_de_teste) then
      v_alertas := v_alertas + 1;
    end if;
  end;

$bloco$;
  c_funcoes constant text[] := array[
    'privado.conta_do_documento(text,public.perfil_conta)',
    'privado.resolver_login_por_documento(text,text)',
    'public.cadastrar_estabelecimento(text,text,public.tipo_estabelecimento,text,jsonb,text)',
    'public.criar_conta(public.perfil_conta,text,text,date,text,text,text,text,text)',
    'public.informar_documento(text)'
  ];
  v_funcao text;
  v_def    text;
begin
  perform set_config('lock_timeout', '2s', true);
  foreach v_funcao in array c_funcoes loop
    v_def := pg_get_functiondef(v_funcao::regprocedure);
    if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
      raise exception 'voltar_documento_de_teste: % não está como a 20261225160000 deixou', v_funcao;
    end if;
  end loop;
  v_def := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  if length(v_def) - length(replace(v_def, c_bloco, '')) <> length(c_bloco) then
    raise exception 'voltar_documento_de_teste: verificar_saude não está como a 20261225160000 deixou';
  end if;

  execute replace(v_def, c_bloco, '');
  foreach v_funcao in array c_funcoes loop
    execute replace(pg_get_functiondef(v_funcao::regprocedure), c_antes, c_novo);
  end loop;
  drop table privado.documento_de_teste;
  drop function privado.documento_aceito(text);
end $volta$;
