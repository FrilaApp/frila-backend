-- Volta da 20261225389000 (nome em análise). Recusa enquanto houver nome trocado ou original guardado: devolva antes, com
-- ./scripts/moderar.sh <banco> nome-devolver. A anotação de quem trocou sai junto.
begin;
set local lock_timeout = '5s';
do $volta$
declare
  r     record;
  v_def text;
begin
  if exists (select 1 from privado.conteudo_escondido where conteudo = 'nome' and original ? 'nome') then
    raise exception 'há nome trocado na guarda: devolva antes de voltar';
  end if;
  for r in select * from (values
    ('privado.nome_curto(text)',
     $b$select case when p_nome in ('Nome em análise', 'Nome retirado') then p_nome
              when n.partes is null$b$,
     'select case when n.partes is null'),
    ('privado.apagar_conteudo_retirado_vencido()', $b$'recado', 'motivo', 'nome']$b$, $a$'recado', 'motivo']$a$),
    ('privado.original_existe(uuid)', $b$'motivo', 'evento_nome', 'nome']$b$, $a$'motivo', 'evento_nome']$a$),
    ('privado.retirada_urgente(uuid)', $b$and (e.conteudo = 'nome' or e.regra::text in$b$, 'and (e.regra::text in'),
    ('privado.retirada_ainda_presa(uuid)', $b$when 'nome' then exists (
             select 1 from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
              where d.conteudo = 'nome' and coalesce(o.usuario_id, o.estabelecimento_id) = e.referencia
                and (o.resolvido_em is null
                     or d.separada_em is not null and exists (
                          select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id
                             and (g.marca = 'indicio' and g.validado_em is null
                                  or g.marca = 'sem_indicio' and g.aviso_decisao is null))))
           or exists (
             select 1 from privado.ordem_de_autoridade m
              where m.alvo = case when (e.original ->> 'casa')::boolean then 'estabelecimento' else 'conta' end
                and m.alvo_id = e.referencia and m.encerrada_em is null
                and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date))
           else false$b$, 'else false'),
    ('privado.operacao_encerrar_denuncia(uuid,text,uuid)', $b$if exists (
    select 1 from privado.conteudo_escondido e join privado.denuncia_detalhe d on d.ocorrencia_id = v_d.id and d.conteudo = 'nome'
     where e.conteudo = 'nome' and e.referencia = coalesce(v_d.usuario_id, v_d.estabelecimento_id)
       and e.devolvido_em is null and e.decisao is null) then
    perform public.erro(409, 'nome_em_analise', 'falta nome-devolver ou nome-retirar no protocolo ' || (
      select e.original ->> 'ocorrencia_id' from privado.conteudo_escondido e
       where e.conteudo = 'nome' and e.referencia = coalesce(v_d.usuario_id, v_d.estabelecimento_id)
         and e.devolvido_em is null and e.decisao is null limit 1));
  end if;

  update public.ocorrencia o$b$, 'update public.ocorrencia o'),
    ('privado.verificar_saude()', E'\n  begin\n    v_alertas := v_alertas + privado.vigiar_nomes_em_analise();\n  exception when others then\n    raise warning ''conferência dos nomes em análise falhou (%)'', sqlstate;\n  end;\n  begin\n    perform privado.tocar();', E'\n  begin\n    perform privado.tocar();'),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', $b$where d.ocorrencia_id = v_id for no key update of e;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = v_id::text
     order by e.escondido_em desc limit 1 for no key update;
    if found and v_acao = 'em_analise' and (privado.denuncia_separada(v_id)
         or exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = v_id and g.marca in ('indicio', 'sem_indicio'))) then
      perform public.erro(409, 'caso_separado');
    end if;
  end if;$b$, 'where d.ocorrencia_id = v_id for no key update of e;')
  ) x (funcao, depois, antes) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if position(r.depois in v_def) = 0 then
      raise exception 'voltar nome em análise: trecho não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta$;
drop function privado.operacao_trocar_nome(uuid, uuid, text, text, text);
drop function privado.vigiar_nomes_em_analise();
drop table privado.troca_de_nome;
delete from privado.conteudo_escondido where conteudo = 'nome';
alter table privado.conteudo_escondido drop constraint conteudo_escondido_tipo;
alter table privado.conteudo_escondido add constraint conteudo_escondido_tipo check (conteudo in
  ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento'));
commit;
