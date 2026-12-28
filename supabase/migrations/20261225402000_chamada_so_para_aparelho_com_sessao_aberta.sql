-- Na busca de profissionais e na chamada direta, "tem aparelho que recebe o aviso" quer dizer: aparelho na versão mínima da chamada
-- direta e com a sessão aberta, pela mesma regra do envio (privado.aparelhos_de_sessao_encerrada, 20261225390000). Registro sem
-- sessão anotada conta, como no envio. A regra mora em privado.recebe_chamada, usada pela busca, pela pendência do perfil e pela
-- chamada. Os códigos e as respostas não mudam.
--
-- Volta: supabase/operacao/voltar-chamada-so-para-aparelho-com-sessao-aberta.sql.

select set_config('lock_timeout', '2s', true);

create function privado.recebe_chamada(p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.dispositivo d
     where d.usuario_id = p_usuario
       and privado.recurso_na_versao('chamada_direta', d.plataforma::text, d.versao_app)
       and not exists (select 1 from privado.aparelhos_de_sessao_encerrada(array[d.id])))
$$;
comment on function privado.recebe_chamada(uuid) is
  'Se a conta tem aparelho que recebe a chamada direta: na versão mínima e, quando a sessão está anotada, com ela aberta.';
revoke all on function privado.recebe_chamada(uuid) from public, anon, authenticated, service_role;

-- Cada troca conferida: se o texto não for o esperado, a migração para.
do $troca$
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
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception '% não está como se esperava', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $troca$;
