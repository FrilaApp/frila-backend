-- Vaga que perde o endereço por exclusão de conta perde junto o ponto no mapa.
--
-- Endereço e ponto são o mesmo dado em duas formas, e saem na mesma hora. Mais de uma rotina troca `vaga.local` por
-- '[removido por exclusão de conta]'; por isso a regra fica na tabela, e não em cada uma.
-- O ponto passa ao de privado.ponto_expurgado(), o mesmo que a vaga recebe aos 5 anos. A vaga que mantém o endereço (turno
-- com presença verificada, ou em andamento) mantém o ponto.
--
-- A migração não depende de vaga.ponto_publico (20261224100000): pode ser aplicada antes ou depois dela, e o resultado é o
-- mesmo. O comando do fim aplica a regra às vagas que já existem e escreve quantas mudou. Não há como voltar: o ponto some
-- de propósito.

select set_config('lock_timeout', '5s', true);

create function privado.ponto_sai_com_o_endereco()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  new.ponto := privado.ponto_expurgado();
  -- O ponto público é refeito aqui: vaga_ponto_publico só dispara quando o comando cita as colunas dele.
  if exists (select 1 from pg_catalog.pg_attribute a
              where a.attrelid = tg_relid and a.attname = 'ponto_publico' and not a.attisdropped) then
    new.ponto_publico := coalesce(privado.ponto_publico(new.estabelecimento_id, new.regiao_administrativa, new.ponto), new.ponto);
  end if;
  return new;
end $$;
revoke all on function privado.ponto_sai_com_o_endereco() from public, anon, authenticated;

create trigger vaga_endereco_removido_leva_o_ponto
  before insert or update of local, ponto on public.vaga
  for each row when (new.local = '[removido por exclusão de conta]')
  execute function privado.ponto_sai_com_o_endereco();

do $existentes$
declare
  v_vagas integer;
  v_casas integer;
begin
  with corrigidas as (
    update public.vaga
       set ponto = privado.ponto_expurgado()
     where local = '[removido por exclusão de conta]'
       and not (ponto operator(extensions.=) privado.ponto_expurgado())
    returning estabelecimento_id
  )
  select count(*), count(distinct estabelecimento_id) into v_vagas, v_casas from corrigidas;
  raise notice 'ponto_sai_com_o_endereco: vagas_corrigidas=% casas=%', v_vagas, v_casas;
end $existentes$;
