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
    ('privado.apagar_conteudo_retirado_vencido()', $b$'motivo', 'evento_nome', 'nome'];$b$, $a$'motivo', 'evento_nome'];$a$),
    ('privado.retirada_ainda_presa(uuid)',
     $b$
      or e.conteudo = 'nome' and (privado.denuncia_separada((e.original ->> 'ocorrencia_id')::uuid)
           or exists (select 1 from public.ocorrencia o where o.id = (e.original ->> 'ocorrencia_id')::uuid and o.resolvido_em is null))$b$,
     '')
  ) x (funcao, depois, antes) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if position(r.depois in v_def) = 0 then
      raise exception 'voltar nome em análise: trecho não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta$;
drop function privado.operacao_trocar_nome(uuid, uuid, text, text, text);
drop table privado.troca_de_nome;
delete from privado.conteudo_escondido where conteudo = 'nome';
alter table privado.conteudo_escondido drop constraint conteudo_escondido_tipo;
alter table privado.conteudo_escondido add constraint conteudo_escondido_tipo check (conteudo in
  ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento'));
commit;
