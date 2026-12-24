-- A troca de senha que perdeu a resposta do Auth pode ser concluída.
--
-- A função definir-senha troca a senha no Auth e depois, no banco, tira a pendência e revoga os outros aparelhos. Se o Auth
-- demora e a resposta não chega, a senha pode ter entrado sem o resto. Para saber, a função abre a troca aqui antes de pedir:
-- fica guardada a impressão (sha256) da senha cifrada daquele momento. Se a impressão atual é outra, alguma troca entrou.
--
-- A impressão diz que a senha mudou, e não para qual. Quem diz isso é o Auth, ao recusar a mesma senha: a função só conclui com
-- as duas coisas. A primeira troca sem desfecho vale até ser concluída, por no máximo 1 dia; a que o Auth recusou de vez é
-- fechada na hora. A linha não serve para descobrir a senha: é o resumo de um valor já cifrado. Só o servidor lê.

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

create function privado.limpar_trocas_de_senha_abertas()
returns integer language plpgsql security definer set search_path to '' as $$
declare v_total integer;
begin
  delete from privado.troca_de_senha_aberta where aberta_em <= privado.agora() - interval '1 day';
  get diagnostics v_total = row_count;
  return v_total;
end $$;

-- Devolve a impressão de agora, a do começo do pedido, e se a troca é deste pedido ou já estava aberta.
create function privado.abrir_troca_de_senha(p_usuario_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_agora_e text := privado.impressao_da_senha(p_usuario_id);
begin
  perform privado.limpar_trocas_de_senha_abertas();
  -- A troca que já está aberta fica: é com a senha de antes dela que se compara a mesma senha.
  insert into privado.troca_de_senha_aberta (usuario_id, senha_antes, aberta_em)
  values (p_usuario_id, v_agora_e, privado.agora())
  on conflict (usuario_id) do nothing;
  return jsonb_build_object('impressao', v_agora_e, 'aberta_agora', found);
end $$;

-- O Auth recusou o pedido que abriu a troca: não há o que concluir. A que veio de um pedido anterior não é fechada por aqui.
create function privado.desistir_da_troca_de_senha(p_usuario_id uuid, p_impressao text)
returns void language sql security definer set search_path to '' as $$
  delete from privado.troca_de_senha_aberta where usuario_id = p_usuario_id and senha_antes = p_impressao
$$;

create function privado.senha_mudou_desde(p_usuario_id uuid, p_impressao text)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.impressao_da_senha(p_usuario_id) <> p_impressao
$$;

create function privado.senha_mudou_na_troca(p_usuario_id uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.troca_de_senha_aberta t
                  where t.usuario_id = p_usuario_id
                    and t.aberta_em > privado.agora() - interval '1 day'
                    and t.senha_antes <> privado.impressao_da_senha(p_usuario_id))
$$;
comment on function privado.senha_mudou_na_troca(uuid) is
  'A conta tem uma troca de senha aberta e a senha de agora já não é a de antes dela: alguma troca entrou no Auth e falta concluir.';

revoke all on function
  privado.impressao_da_senha(uuid), privado.limpar_trocas_de_senha_abertas(), privado.abrir_troca_de_senha(uuid),
  privado.desistir_da_troca_de_senha(uuid, text), privado.senha_mudou_desde(uuid, text), privado.senha_mudou_na_troca(uuid)
from public, anon, authenticated;
grant execute on function
  privado.limpar_trocas_de_senha_abertas(), privado.abrir_troca_de_senha(uuid), privado.desistir_da_troca_de_senha(uuid, text),
  privado.senha_mudou_desde(uuid, text), privado.senha_mudou_na_troca(uuid)
to service_role;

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

-- A troca vencida sai na higiene diária, mesmo que ninguém troque a senha.
do $higiene$
declare
  c_antes constant text := '    ''falha_execucao'',       v_falhas_removidas';
  v_def text := pg_get_functiondef('privado.higienizar_tabelas()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'higienizar_tabelas mudou: confira onde entra a troca de senha';
  end if;
  execute replace(v_def, c_antes, c_antes || E',\n    ''troca_de_senha_aberta'', privado.limpar_trocas_de_senha_abertas()');
end $higiene$;
