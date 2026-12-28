-- Volta de 20261225376000_guarda_de_6_meses_do_conteudo_retirado.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-guarda-de-6-meses.sql
-- Recusa enquanto houver foto presa só pela decisão: sem a condição, a rotina a apagaria. O texto já apagado não volta, e as
-- respostas sobre o endereço ficam gravadas.

begin;
set local lock_timeout = '2s';

do $trava$
begin
  if exists (select 1 from privado.midia m where m.guardada_pelo_caso and privado.foto_guardada_por_decisao(m.id)) then
    raise exception 'ha_foto_guardada';
  end if;
end $trava$;

do $volta$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     E'\n           endereco_no_problema = case when v_decisao = ''retirar'' and e.conteudo = ''texto_vaga'' then privado.resposta_do_endereco() end,'),
    ('privado.executar_retencao_diaria()',
     $b$
    ['conteudo_retirado_vencido',        'privado.apagar_conteudo_retirado_vencido()'],$b$),
    ('privado.foto_presa_a_caso(uuid)',
     E'\n      or privado.foto_guardada_por_decisao(p_midia)')
  ) x (funcao, tirar) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.tirar, ''))) <> length(r.tirar) then
      raise exception '%: o trecho a tirar não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.tirar, '');
  end loop;
end $volta$;

drop function privado.apagar_conteudo_retirado_vencido();
drop function privado.foto_guardada_por_decisao(uuid);
drop function privado.retirada_ainda_presa(uuid);
drop function privado.turno_no_prazo(uuid);
drop function privado.resposta_do_endereco();
drop function privado.vagas_do_registro(uuid);
drop function privado.retirada_urgente(uuid);

commit;
