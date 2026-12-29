-- Volta da 20261225417000. Tira o toque, a lista e a confirmação à mão. Vem antes da volta da 20261225410000. O que foi
-- confirmado à mão continua confirmado, e o registro de quem confirmou fica.
begin;
set local lock_timeout = '5s';
do $volta$
declare
  c_novo constant text := E'\n  begin\n    perform privado.tocar_avisos_sem_confirmacao();\n  exception when others then\n    perform privado.registrar_falha_execucao(''aviso_sem_confirmacao'', ''erro'');\n  end;';
  v_def  text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_novo, '')) <> length(c_novo) then
    raise exception 'voltar aviso_sem_confirmacao: o passo não está no verificar_saude';
  end if;
  execute replace(v_def, c_novo, '');
  -- O registro é só de acréscimo: com confirmação gravada, a restrição ampliada fica.
  if not exists (select 1 from privado.equipe_registro r where r.acao = 'confirmar_aviso_a_mao') then
    select pg_get_constraintdef(c.oid) into v_def from pg_constraint c
     where c.conrelid = 'privado.equipe_registro'::regclass and c.conname = 'equipe_registro_acao';
    alter table privado.equipe_registro drop constraint equipe_registro_acao;
    execute 'alter table privado.equipe_registro add constraint equipe_registro_acao '
      || replace(v_def, '''confirmar_aviso_a_mao''::text, ', '');
  end if;
end $volta$;
do $passo$
declare
  c_passo constant text := E'\n    [''avisos_pedidos_encerrados'',        ''privado.limpar_avisos_pedidos(500)''],';
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_passo, '')) <> length(c_passo) then
    raise exception 'voltar aviso_sem_confirmacao: o passo não está na rotina diária';
  end if;
  execute replace(v_def, c_passo, '');
end $passo$;
drop function privado.tocar_avisos_sem_confirmacao(), privado.operacao_confirmar_aviso_a_mao(text, text, uuid),
  privado.operacao_listar_avisos_sem_confirmacao(uuid, uuid), privado.o_que_segura_o_aviso(uuid),
  privado.sem_relacao_com_o_aviso(uuid, uuid), privado.exigir_sem_relacao_com_o_aviso(uuid, uuid),
  privado.avisos_sem_confirmacao();
drop trigger alerta_primeiro_pedido on privado.alerta_emitido;
drop function privado.guardar_primeiro_pedido(), privado.pendencias_de_aviso(), privado.pendencias_do_protocolo(uuid),
  privado.protocolo_da_retirada(uuid), privado.limpar_avisos_pedidos(integer), privado.pendencia_de_aviso(text, uuid, boolean),
  privado.registrar_aviso_que_nao_saiu(text), privado.causa_do_aviso(integer, text);
drop table privado.toque_de_aviso, privado.aviso_pedido;
commit;
