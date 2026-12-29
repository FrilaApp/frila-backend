-- Volta da 20261225423000. Vem antes das voltas da 20261225415000 e da 20261225409000. O que já saiu não volta.
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-limpeza-de-5-anos-contestacao-e-troca.sql
--
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

create or replace function privado.travar_ligadas_sem_esperar(p_escondido uuid, p_apaga boolean)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_retirada boolean;
  v_codigos  uuid[];
begin
  -- privado.anotar_foto_sensivel, nos dois casos.
  perform 1 from privado.retirada_de_foto_sensivel x where x.retirada = p_escondido for update nowait;
  if not p_apaga then
    return;
  end if;
  select e.decisao = 'retirar' and e.devolvido_em is null into v_retirada from privado.conteudo_escondido e where e.id = p_escondido;
  -- privado.acompanhar_escondido e, pelas ligações do código, a foto barrada.
  perform 1 from privado.codigo_do_caso k where k.escondido_id = p_escondido for update nowait;
  v_codigos := array(select k.codigo_id from privado.codigo_do_caso k where k.escondido_id = p_escondido);
  if v_retirada then
    perform 1 from privado.codigo_de_reenvio c where c.id = any (v_codigos) for no key update nowait;
  else
    perform 1 from privado.codigo_de_reenvio c where c.id = any (v_codigos) for update nowait;
    perform 1 from privado.foto_barrada b where b.codigo_id = any (v_codigos) for no key update nowait;
  end if;
  -- privado.acompanhar_codigo_de_texto.
  perform 1 from privado.codigo_de_texto t where t.escondido_id = p_escondido for update nowait;
  -- As ligações com o registro.
  perform 1 from privado.liberacao_de_texto l where l.escondido_id = p_escondido for no key update nowait;
  perform 1 from privado.contestacao_da_retirada c where c.escondido_id = p_escondido for update nowait;
  perform 1 from privado.troca_de_nome n where n.escondido_id = p_escondido for update nowait;
  perform 1 from privado.aviso_da_reanalise_desfeita a where a.escondido_id = p_escondido for update nowait;
end $$;

do $volta$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.o_que_segura_a_decisao(uuid)',
     $a$when exists (select 1 from privado.contestacao_da_retirada c
                  where c.escondido_id = p_escondido and c.respondida_em > privado.agora() - interval '5 years') then 'resposta_recente'
    when exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = p_escondido)$a$,
     $b$when exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = p_escondido)$b$),
    ('privado.apagar_decisoes_vencidas(integer)',
     $a$or e.reanalises_desfeitas <> '[]'
                    or exists (select 1 from privado.contestacao_da_retirada c where c.escondido_id = e.id)
                    or exists (select 1 from privado.troca_de_nome n
                                where n.escondido_id = e.id and (n.motivo is distinct from c_marca or n.operador_id is not null))))$a$,
     $b$or e.reanalises_desfeitas <> '[]'))$b$),
    ('privado.apagar_decisoes_vencidas(integer)',
     E'\n      delete from privado.contestacao_da_retirada c where c.escondido_id = v_c.id;\n'
     || E'      update privado.troca_de_nome n set motivo = c_marca, operador_id = null\n'
     || E'       where n.escondido_id = v_c.id and (n.motivo is distinct from c_marca or n.operador_id is not null);',
     ''),
    ('privado.executar_retencao_diaria()',
     E'v_resultado := v_resultado || jsonb_build_object(''falhas'', v_falhas, ''decisoes_para_depois'',\n'
     || E'    coalesce(nullif(current_setting(''frila.decisoes_para_depois'', true), ''''), ''0'')::integer);\n'
     || E'  -- Os totais não podem desfazer a noite: nem a falha em guardá-los, nem a falha em registrá-la. A limpeza dos\n'
     || E'  -- antigos não depende da gravação nova.\n'
     || E'  begin\n    delete from privado.resultado_da_rotina r where r.executada_em < privado.agora() - interval ''30 days'';\n'
     || E'  exception when others then\n    begin\n'
     || E'      perform privado.registrar_falha_execucao(''executar_retencao_diaria'', ''resultado_antigo_ficou'');\n'
     || E'    exception when others then\n      null;\n    end;\n  end;\n'
     || E'  begin\n    perform privado.guardar_resultado_da_rotina(v_resultado);\n  exception when others then\n    begin\n'
     || E'      perform privado.registrar_falha_execucao(''executar_retencao_diaria'', ''resultado_nao_guardado'');\n'
     || E'    exception when others then\n      null;\n    end;\n  end;\n'
     || E'  return v_resultado;',
     E'return v_resultado || jsonb_build_object(''falhas'', v_falhas, ''decisoes_para_depois'',\n'
     || E'    coalesce(nullif(current_setting(''frila.decisoes_para_depois'', true), ''''), ''0'')::integer);')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'voltar limpeza_de_5_anos: % não está como se esperava', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $volta$;

drop function privado.guardar_resultado_da_rotina(jsonb);
drop table privado.resultado_da_rotina;

-- Com troca já sem quem a fez, a coluna continua aceitando vazio.
do $coluna$
begin
  if not exists (select 1 from privado.troca_de_nome n where n.operador_id is null) then
    alter table privado.troca_de_nome alter column operador_id set not null;
  end if;
end $coluna$;
comment on column privado.troca_de_nome.operador_id is null;
