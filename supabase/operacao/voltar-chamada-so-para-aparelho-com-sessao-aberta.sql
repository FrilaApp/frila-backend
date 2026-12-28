-- Volta de 20261225402000 (a busca e a chamada contam só aparelho com a sessão aberta).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-chamada-so-para-aparelho-com-sessao-aberta.sql
--
-- A busca e a chamada voltam a olhar só a versão do aparelho. O envio continua com a regra da 20261225390000.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

-- Os mesmos trechos da migração, ao contrário.
do $volta$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.profissionais_na_busca(uuid,uuid,smallint,timestamptz,timestamptz,boolean,uuid)',
     $a$     and exists (select 1 from public.dispositivo d
                  where d.usuario_id = c.usuario_id
                    and privado.recurso_na_versao('chamada_direta', d.plataforma::text, d.versao_app))$a$,
     $b$     and privado.recebe_chamada(c.usuario_id)$b$),
    ('privado.pendencias_para_busca(uuid)',
     $a$       where not exists (select 1 from public.profissional p join public.dispositivo d on d.usuario_id = p.usuario_id
                          where p.id = p_profissional
                            and privado.recurso_na_versao('chamada_direta', d.plataforma::text, d.versao_app))$a$,
     $b$       where not exists (select 1 from public.profissional p
                          where p.id = p_profissional and privado.recebe_chamada(p.usuario_id))$b$),
    ('public.chamar_profissional(uuid,uuid,uuid,uuid,uuid,timestamptz,timestamptz,text,text,jsonb,bigint,boolean,boolean,boolean,text,text,boolean,integer)',
     $a$  v_sem_versao := not exists (select 1 from public.dispositivo d
                               where d.usuario_id = v_conta.id
                                 and privado.recurso_na_versao('chamada_direta', d.plataforma::text, d.versao_app));$a$,
     $b$  v_sem_versao := not privado.recebe_chamada(v_conta.id);$b$)
  ) x (funcao, depois, antes) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception '% não está como se esperava', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $volta$;

drop function privado.recebe_chamada(uuid);
