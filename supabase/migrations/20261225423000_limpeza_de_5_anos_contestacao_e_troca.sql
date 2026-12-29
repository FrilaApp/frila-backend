-- 20261225423000_limpeza_de_5_anos_contestacao_e_troca.sql
--
-- Dois ajustes na limpeza de 5 anos (20261225409000 e 20261225415000):
-- * os 5 anos contam da última decisão ou da última resposta a uma contestação, o que vier por último;
-- * no registro que só o funcionamento do sistema segura, saem também a contestação respondida, com o histórico, e, na troca
--   de nome, o motivo e quem trocou. Ficam a ação, a data, a ordem e as ligações.
-- E a rotina diária passa a guardar o que devolveu, só em números, por 30 dias.
--
-- Volta: supabase/operacao/voltar-limpeza-de-5-anos-contestacao-e-troca.sql.

set local lock_timeout = '2s';

alter table privado.troca_de_nome alter column operador_id drop not null;
comment on column privado.troca_de_nome.operador_id is 'Quem fez a troca. Vazio: saiu na limpeza de 5 anos.';

-- A limpeza do motivo agora também toca a contestação e a troca de nome: as duas são presas sem esperar nos dois casos.
create or replace function privado.travar_ligadas_sem_esperar(p_escondido uuid, p_apaga boolean)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_retirada boolean;
  v_codigos  uuid[];
begin
  -- privado.anotar_foto_sensivel, nos dois casos.
  perform 1 from privado.retirada_de_foto_sensivel x where x.retirada = p_escondido for update nowait;
  -- Saem com o registro, e a limpeza do motivo também os altera.
  perform 1 from privado.contestacao_da_retirada c where c.escondido_id = p_escondido for update nowait;
  perform 1 from privado.troca_de_nome n where n.escondido_id = p_escondido for update nowait;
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
  -- As outras ligações com o registro.
  perform 1 from privado.liberacao_de_texto l where l.escondido_id = p_escondido for no key update nowait;
  perform 1 from privado.aviso_da_reanalise_desfeita a where a.escondido_id = p_escondido for update nowait;
end $$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    -- A resposta dada há menos de 5 anos segura o registro inteiro, também na releitura sob as travas. Vem antes dos motivos
    -- que só o sistema tem, e depois dos outros, que seguem sendo o motivo informado.
    ('privado.o_que_segura_a_decisao(uuid)',
     $a$when exists (select 1 from e join privado.codigo_de_texto k on k.escondido_id = e.id$a$,
     $b$when exists (select 1 from privado.contestacao_da_retirada c
                  where c.escondido_id = p_escondido and c.respondida_em > privado.agora() - interval '5 years') then 'resposta_recente'
    when exists (select 1 from e join privado.codigo_de_texto k on k.escondido_id = e.id$b$),
    -- O que já perdeu o motivo volta ao lote enquanto a contestação ou a troca de nome ainda o guardar.
    ('privado.apagar_decisoes_vencidas(integer)',
     $a$or e.reanalises_desfeitas <> '[]'))$a$,
     $b$or e.reanalises_desfeitas <> '[]'
                    or exists (select 1 from privado.contestacao_da_retirada c where c.escondido_id = e.id)
                    or exists (select 1 from privado.troca_de_nome n
                                where n.escondido_id = e.id and (n.motivo is distinct from c_marca or n.operador_id is not null))))$b$),
    ('privado.apagar_decisoes_vencidas(integer)',
     E'reanalises_desfeitas = ''[]''\n       where e.id = v_c.id;',
     E'reanalises_desfeitas = ''[]''\n       where e.id = v_c.id;\n'
     || E'      delete from privado.contestacao_da_retirada c where c.escondido_id = v_c.id;\n'
     || E'      update privado.troca_de_nome n set motivo = c_marca, operador_id = null\n'
     || E'       where n.escondido_id = v_c.id and (n.motivo is distinct from c_marca or n.operador_id is not null);'),
    -- A rotina guarda o resultado antes de devolver; a falha em guardar não a derruba.
    ('privado.executar_retencao_diaria()',
     E'return v_resultado || jsonb_build_object(''falhas'', v_falhas, ''decisoes_para_depois'',\n'
     || E'    coalesce(nullif(current_setting(''frila.decisoes_para_depois'', true), ''''), ''0'')::integer);',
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
     || E'  return v_resultado;')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'limpeza_de_5_anos: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

create table privado.resultado_da_rotina (
  id           bigint generated always as identity primary key,
  executada_em timestamptz not null default privado.agora(),
  passos       jsonb not null
);
comment on table privado.resultado_da_rotina is
  'O que cada passo da rotina diária devolveu, só em números, para a conferência. Fica 30 dias.';
alter table privado.resultado_da_rotina enable row level security;
revoke all on privado.resultado_da_rotina from public, anon, authenticated, service_role;
grant select on privado.resultado_da_rotina to service_role;

create function privado.guardar_resultado_da_rotina(p_resultado jsonb)
returns void language plpgsql security definer set search_path to '' as $$
begin
  -- Só números, também os de dentro de um passo que devolve vários; das falhas, a quantidade.
  insert into privado.resultado_da_rotina (passos)
  select coalesce(jsonb_object_agg(x.chave, x.valor), '{}') || jsonb_build_object(
           'falhas', jsonb_array_length(coalesce(p_resultado -> 'falhas', '[]')))
    from (select e.key as chave,
                 case jsonb_typeof(e.value)
                   when 'number' then e.value
                   when 'object' then (select jsonb_object_agg(f.key, f.value) from jsonb_each(e.value) f
                                        where jsonb_typeof(f.value) = 'number')
                 end as valor
            from jsonb_each(p_resultado) e where e.key <> 'falhas') x
   where x.valor is not null;
end $$;

revoke all on function privado.guardar_resultado_da_rotina(jsonb) from public, anon, authenticated;
