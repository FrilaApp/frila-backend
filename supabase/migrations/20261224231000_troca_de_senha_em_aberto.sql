-- A troca de senha que perdeu a resposta do Auth pode ser concluída.
--
-- A função definir-senha troca a senha no Auth e depois, no banco, tira a pendência e revoga os outros aparelhos. Se o Auth
-- demora e a resposta não chega, a senha pode ter entrado sem o resto. Para saber, a função abre a troca aqui antes de pedir:
-- fica guardada a impressão (sha256) da senha cifrada daquele momento. Depois, se a impressão atual é outra, a senha entrou.
--
-- A primeira troca sem desfecho vale até ser concluída, por no máximo 1 dia. A linha não serve para descobrir a senha: é o
-- resumo de um valor já cifrado. Só o servidor lê.

select set_config('lock_timeout', '2s', true);

create table privado.troca_de_senha_aberta (
  usuario_id  uuid primary key references auth.users (id) on delete cascade,
  senha_antes text not null,
  aberta_em   timestamptz not null default now()
);
alter table privado.troca_de_senha_aberta enable row level security;
revoke all on privado.troca_de_senha_aberta from public, anon, authenticated;
comment on table privado.troca_de_senha_aberta is
  'Troca de senha pedida ao Auth e ainda sem desfecho conhecido. senha_antes é o sha256 da senha cifrada antes do pedido. Sai ao concluir ou depois de 1 dia. Só o servidor lê.';

create function privado.impressao_da_senha(p_usuario_id uuid)
returns text language sql stable security definer set search_path to '' as $$
  select encode(sha256(convert_to(coalesce(u.encrypted_password, ''), 'UTF8')), 'hex') from auth.users u where u.id = p_usuario_id
$$;

create function privado.abrir_troca_de_senha(p_usuario_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  delete from privado.troca_de_senha_aberta where aberta_em <= privado.agora() - interval '1 day';
  -- A troca que já está aberta fica: é com a senha de antes dela que se compara.
  insert into privado.troca_de_senha_aberta (usuario_id, senha_antes, aberta_em)
  values (p_usuario_id, privado.impressao_da_senha(p_usuario_id), privado.agora())
  on conflict (usuario_id) do nothing;
end $$;

create function privado.senha_mudou_na_troca(p_usuario_id uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.troca_de_senha_aberta t
                  where t.usuario_id = p_usuario_id
                    and t.aberta_em > privado.agora() - interval '1 day'
                    and t.senha_antes <> privado.impressao_da_senha(p_usuario_id))
$$;
comment on function privado.senha_mudou_na_troca(uuid) is
  'A conta tem uma troca de senha aberta e a senha de agora já não é a de antes dela: a troca entrou no Auth e falta concluir.';

revoke all on function privado.impressao_da_senha(uuid), privado.abrir_troca_de_senha(uuid), privado.senha_mudou_na_troca(uuid)
from public, anon, authenticated;
grant execute on function privado.abrir_troca_de_senha(uuid), privado.senha_mudou_na_troca(uuid) to service_role;

-- Concluir a definição da senha fecha a troca, na mesma transação.
do $troca$
declare
  c_antes constant text := E'  delete from privado.contas_senha_pendente\n   where usuario_id = p_usuario_id;\n';
  v_def text := pg_get_functiondef('privado.concluir_definicao_senha(uuid,uuid,text)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'concluir_definicao_senha mudou: confira onde a troca é fechada';
  end if;
  execute replace(v_def, c_antes, c_antes || E'\n  delete from privado.troca_de_senha_aberta\n   where usuario_id = p_usuario_id;\n');
end $troca$;
