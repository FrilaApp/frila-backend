-- Volta de 20261225385200_contestacao_segura_o_apagamento.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-contestacao-segura-o-apagamento.sql
-- Desfaça antes da voltar-endereco-igual-e-reservas.sql e antes de voltar migração que também troque o vigia de saúde.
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
  for r in select y.funcao, y.antes, y.depois from (select row_number() over () as n, x.* from (values
    ('privado.retirada_ainda_presa(uuid)',
     'select privado.pendencia_no_registro(e.id)',
     E'select privado.contestacao_pendente(e.id)\n      or privado.pendencia_no_registro(e.id)'),
    -- A foto segue presa enquanto a contestação estiver aberta, mesmo passado o prazo.
    ('privado.foto_guardada_por_decisao(uuid)',
     $a$e.decidido_em > privado.agora() - interval '6 months'$a$,
     $b$(e.decidido_em > privado.agora() - interval '6 months' or privado.contestacao_pendente(e.id)
            or not privado.apagamento_avisado(e.id))$b$),
    -- Sem o aviso há 7 dias, não se apaga. O conteúdo validado segue a regra própria.
    ('privado.apagar_conteudo_retirado_vencido()',
     'or privado.retirada_ainda_presa(e.id);',
     E'or privado.retirada_ainda_presa(e.id)\n      or not (privado.conteudo_validado(e.id) or privado.apagamento_avisado(e.id));'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'perform privado.pedir_expurgo_da_foto(e.referencia);',
     E'perform privado.pedir_expurgo_da_foto(e.referencia);\n        update privado.conteudo_escondido c set apagado_em = coalesce(c.apagado_em, privado.agora()) where c.id = e.id;'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'if found or v_linhas > 0 then',
     E'if found or v_linhas > 0 then\n      update privado.conteudo_escondido c set apagado_em = coalesce(c.apagado_em, privado.agora()) where c.id = e.id;'),
    ('privado.retirada_vencida(uuid)',
     'and not privado.retirada_ainda_presa(e.id))',
     E'and not privado.retirada_ainda_presa(e.id)\n       and (privado.conteudo_validado(e.id) or privado.apagamento_avisado(e.id)))'),
    ('privado.verificar_saude()',
     'privado.conferir_original_apagado() + privado.vigiar_ordens()',
     'privado.conferir_original_apagado() + privado.vigiar_ordens() + privado.vigiar_contestacoes()')
  ) x (funcao, antes, depois)) y order by y.n desc loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception '%: o trecho da ida não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $ajustes$;

drop function privado.vigiar_contestacoes(), privado.operacao_marcar_contestacao(uuid, text, text, uuid), privado.contestacao_pendente(uuid),
  privado.apagamento_avisado(uuid), privado.conteudo_ja_apagado(uuid);
drop table privado.contestacao_da_retirada;
alter table privado.conteudo_escondido drop column aviso_de_apagamento_em, drop column apagado_em;

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro
  add constraint equipe_registro_acao check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto')) not valid;
commit;
