-- Volta a 20261225430000: `privado.gravar_funcoes` como era (apaga todas as funções e insere de novo).
-- Rodar com: psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-trocar-funcoes-mantem-servicos.sql

create or replace function privado.gravar_funcoes(prof uuid, funcoes uuid[])
returns void
language plpgsql
security definer set search_path = ''
as $$
declare
  v_validas int;
begin
  if funcoes is null then
    return;
  end if;

  if array_length(funcoes, 1) is null then
    perform public.erro(422, 'campo_obrigatorio', 'funcoes');
  end if;

  -- O catálogo é fechado de propósito (RN05): se a função fosse texto livre, a
  -- elegibilidade viraria busca por aproximação, e notificar quem não é elegível é o
  -- erro que mata o canal de notificação — que é o produto.
  select count(distinct f.id) into v_validas
    from public.funcao f
   where f.id = any (funcoes) and f.ativo;

  if v_validas is distinct from (select count(distinct x) from unnest(funcoes) x) then
    perform public.erro(422, 'campo_invalido', 'funcoes');
  end if;

  delete from public.profissional_funcao pf where pf.profissional_id = prof;
  insert into public.profissional_funcao (profissional_id, funcao_id)
  select prof, x from unnest(funcoes) x
  on conflict do nothing;
end $$;
