-- supabase/operacao/voltar-painel-uma-vez-por-pessoa.sql
--
-- A volta da migração 20261225110000. Vai ao servidor como migração nova, nunca à mão.
--
-- O painel da casa volta a montar o cartão da pessoa em cada lugar. A resposta é a mesma, só mais lenta; nenhum dado muda. Se alguma
-- migração posterior mexeu nesses trechos do painel, ou se a volta já foi dada, para sem mudar nada.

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
    -- As mesmas trocas da migração, ao contrário: sai a segunda, volta a primeira.
    if length(v_def) - length(replace(v_def, v_par[2], '')) <> length(v_par[2]) then
      raise exception 'voltar_painel: painel_estabelecimento não está como a 20261225110000 deixou. Confira o que voltar';
    end if;
    v_def := replace(v_def, v_par[2], v_par[1]);
  end loop;
  execute v_def;
end $troca$;
