-- O painel da casa monta o cartão de cada pessoa uma vez por chamada, e não uma vez por lugar.
--
-- O cartão custa várias consultas pequenas (o nome que o leitor pode ver, a reputação, as funções). Numa casa em que a mesma pessoa
-- ocupou muitos lugares do período, ele era montado de novo a cada um. Agora painel_estabelecimento monta antes os cartões das pessoas
-- do período e, em cada lugar, só pega o dela. A resposta é a mesma, letra por letra; o contrato não muda.
--
-- São duas leituras seguidas: quem for confirmado entre uma e outra não está nos cartões prontos, e o dele é montado na hora.
--
-- Volta, numa migração nova: as mesmas três trocas ao contrário.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  v_par text[];
  v_def text := pg_get_functiondef('public.painel_estabelecimento(uuid,timestamptz,timestamptz)'::regprocedure);
begin
  foreach v_par slice 1 in array array[
    [E'  v_pendentes jsonb;\nbegin\n', E'  v_pendentes jsonb;\n  v_cartoes   jsonb;\nbegin\n'],
    [E'  v_agora := privado.agora();\n', $b$  v_agora := privado.agora();

  -- O cartão de cada pessoa do período, uma vez só: {"<id do profissional>": cartão}.
  select jsonb_object_agg(x.id::text, privado.cartao_basico_profissional(x.id))
    into v_cartoes
    from (select distinct p.profissional_id as id
            from public.posicao p
            join public.vaga v on v.id = p.vaga_id
           where v.estabelecimento_id = v_estab
             and v.inicio_em < v_ate
             and v.fim_em    > v_de
             and p.profissional_id is not null) x;
$b$],
    ['else privado.cartao_basico_profissional(p.profissional_id) end', 'else coalesce(v_cartoes -> p.profissional_id::text, privado.cartao_basico_profissional(p.profissional_id)) end']
  ] loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception 'painel_estabelecimento mudou: confira onde entra o cartão montado uma vez por pessoa';
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
end $troca$;
