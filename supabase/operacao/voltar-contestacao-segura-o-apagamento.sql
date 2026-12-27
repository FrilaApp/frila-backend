-- Volta de 20261225385200_contestacao_segura_o_apagamento.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-contestacao-segura-o-apagamento.sql
-- Recusa enquanto houver contestação sem resposta: sem a regra, a rotina apagaria o que se contesta. As linhas do registro da
-- equipe ficam, e a regra antiga da coluna de ação volta sem conferir o que já está gravado.

begin;
select set_config('lock_timeout', '2s', true);

do $recusa$
begin
  if exists (select 1 from privado.contestacao_da_retirada where respondida_em is null) then
    raise exception 'ha_contestacao_sem_resposta';
  end if;
end $recusa$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.retirada_ainda_presa(uuid)',
     'select privado.pendencia_no_registro(e.id)',
     E'select privado.contestacao_pendente(e.id)\n      or privado.pendencia_no_registro(e.id)'),
    -- A foto segue presa enquanto a contestação estiver aberta, mesmo passado o prazo.
    ('privado.foto_guardada_por_decisao(uuid)',
     $a$e.decidido_em > privado.agora() - interval '6 months'$a$,
     $b$(e.decidido_em > privado.agora() - interval '6 months' or privado.contestacao_pendente(e.id))$b$),
    ('privado.verificar_saude()',
     'privado.conferir_original_apagado() + privado.vigiar_ordens()',
     'privado.conferir_original_apagado() + privado.vigiar_ordens() + privado.vigiar_contestacoes()')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception '%: o trecho da ida não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $ajustes$;

drop function privado.vigiar_contestacoes(), privado.operacao_marcar_contestacao(uuid, text, text, uuid), privado.contestacao_pendente(uuid);
drop table privado.contestacao_da_retirada;

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro
  add constraint equipe_registro_acao check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto')) not valid;
commit;
