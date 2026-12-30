-- Atualizar o perfil com as funções não apaga mais o que as funções mantidas têm.
--
-- O app manda a lista de funções em toda gravação do perfil. A gravação apagava todas e inseria de novo, e a cascata levava os serviços,
-- os preços e as especialidades de todas. Agora sai só a função que saiu da lista e entra só a que falta.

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
  -- Duas gravações do mesmo perfil esperam uma pela outra: vale a lista da última, inteira.
  perform 1 from public.profissional p where p.id = prof for no key update;
  delete from public.profissional_funcao pf
   where pf.profissional_id = prof
     and not exists (select 1 from unnest(funcoes) x where x = pf.funcao_id);
  insert into public.profissional_funcao (profissional_id, funcao_id)
  select prof, x from unnest(funcoes) x
  on conflict do nothing;
end $$;
