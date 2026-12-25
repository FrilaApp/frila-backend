-- DESLIGAR a entrada por documento, na hora e para todos. Não apaga a chave: só troca o nome dela no cofre, e a função
-- passa a responder "indisponível" (503) a quem usa CPF ou CNPJ. Entrar com e-mail e senha não muda.
begin;
do $desliga$
declare v_id uuid;
begin
  select id into v_id from vault.secrets where name = 'documento_pepper';
  if v_id is null then raise exception 'recusado: a chave não está no cofre; a entrada por documento já está desligada'; end if;
  perform vault.update_secret(v_id, new_name => 'documento_pepper_desligada');
end $desliga$;
commit;
