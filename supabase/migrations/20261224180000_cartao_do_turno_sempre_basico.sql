-- No turno e no painel, a casa lê sempre o mesmo cartão da pessoa: id, nome, funções e reputação (contrato 0.2.134).
--
-- As duas respostas traziam também os campos do perfil completo (serviços, regiões, cursos, apresentação), que dependem
-- de quem lê. Um cartão que muda de tamanho diz à casa algo que ela não precisa saber. Nenhum app mostra esses campos
-- nas duas telas; quem quer o perfil completo abre `perfil_publico`, que não muda.
--
-- A troca é feita sobre a definição em vigor, e para se o trecho não estiver lá exatamente uma vez.

select set_config('lock_timeout', '2s', true);

create function privado.cartao_basico_profissional(p_profissional uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_object_agg(c.key, c.value)
    from jsonb_each(privado.perfil_publico_profissional(p_profissional)) c
   where c.key in ('id', 'tipo', 'nome', 'funcoes', 'reputacao')
$$;
revoke all on function privado.cartao_basico_profissional(uuid) from public, anon, authenticated;
comment on function privado.cartao_basico_profissional(uuid) is
  'O cartão da pessoa em meus_turnos e no painel da casa: só os campos que não dependem de quem lê.';

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select *
      from (values
        ('privado.turno_em_json(uuid,uuid)'::regprocedure,
         'else privado.perfil_publico_profissional(p.profissional_id)
             || jsonb_build_object(''nome'',',
         'else privado.cartao_basico_profissional(p.profissional_id)
             || jsonb_build_object(''nome'','),
        ('public.painel_estabelecimento(uuid,timestamptz,timestamptz)'::regprocedure,
         'else privado.perfil_publico_profissional(p.profissional_id) end,',
         'else privado.cartao_basico_profissional(p.profissional_id) end,')
      ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if (length(v_antes) - length(replace(v_antes, v_alvo.trecho, ''))) <> length(v_alvo.trecho) then
      raise exception '%: o cartão da pessoa não está como esperado', v_alvo.funcao;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;
