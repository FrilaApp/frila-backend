-- RELIGAR depois do desligar.sql: devolve o nome da chave (o valor é o mesmo) e refaz o índice das casas, porque o que
-- mudou nas equipes enquanto estava desligada não foi indexado.
begin;
do $religa$
declare v_id uuid;
begin
  select id into v_id from vault.secrets where name = 'documento_pepper_desligada';
  if v_id is null then raise exception 'recusado: não há chave desligada no cofre'; end if;
  if exists (select 1 from vault.secrets where name = 'documento_pepper') then raise exception 'recusado: já há chave ligada'; end if;
  perform vault.update_secret(v_id, new_name => 'documento_pepper');
  if not privado.reindexar_documentos_estabelecimento() then raise exception 'recusado: o índice das casas não foi refeito'; end if;
end $religa$;
commit;
