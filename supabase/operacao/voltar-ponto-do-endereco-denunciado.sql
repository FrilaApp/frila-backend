-- Volta de 20261225377000_ponto_no_mapa_do_endereco_denunciado.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-ponto-do-endereco-denunciado.sql
-- Recusa enquanto houver ponto exato fora do ar: voltar o devolveria à vista. A coluna fica.

begin;
set local lock_timeout = '2s';

do $volta$
declare
  r     record;
  v_def text;
begin
  if exists (select 1 from privado.texto_da_vaga_ocultado t where t.ponto is not null) then
    raise exception 'ha_ponto_fora_do_ar';
  end if;
  drop trigger conteudo_escondido_ponto_da_vaga on privado.conteudo_escondido;
  for r in select * from (values
    ('privado.enderecos_do_arquivo(jsonb)',
     $a$when (x.o #>> '{vaga,local}' = 'Texto não disponível'
                                                or x.o #>> '{vaga,local}' = 'Endereço após a confirmação' and exists (select 1 from public.vaga w
                                                     where w.id = g.vaga_id and privado.casa_mostra_endereco(w.estabelecimento_id)))
                                               and g.local is not null$a$,
     $b$when x.o #>> '{vaga,local}' = 'Texto não disponível' and g.local is not null$b$),
    ('privado.definir_ponto_publico_da_vaga()',
     'new.ponto_publico := case when new.mostra_endereco then new.ponto when privado.ponto_reservado(new.id) then privado.centro_para_a_vaga(new.regiao_administrativa) else privado.ponto_publico(new.estabelecimento_id, new.regiao_administrativa, new.ponto) end;',
     'new.ponto_publico := privado.ponto_publico(new.estabelecimento_id, new.regiao_administrativa, new.ponto);'),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)', E',\n         ponto             = coalesce(g.ponto, v.ponto)', ''),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)', ', ponto = coalesce(g.ponto, v.ponto)', ''),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)', ', ponto = null', ''),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)', E',\n           ponto             = coalesce(v_guardado.ponto, g.ponto)', ''),
    ('privado.definir_ponto_publico_da_vaga()',
     ' and not privado.ponto_reservado(new.id)', ''),
    ('privado.apagar_conteudo_retirado_vencido()',
     E',\n           ponto = case when v_fica then t.ponto end', '')
  ) x (funcao, tirar, por) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.tirar, ''))) <> length(r.tirar) then
      raise exception '%: o trecho a tirar não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.tirar, r.por);
  end loop;
end $volta$;

drop function privado.acompanhar_ponto_da_vaga();
drop function privado.ponto_reservado(uuid);
drop function privado.centro_para_a_vaga(text);
update public.vaga v set mostra_endereco = v.mostra_endereco
 where v.id in (select e.referencia from privado.conteudo_escondido e where e.conteudo = 'texto_vaga' and e.devolvido_em is null);

commit;
