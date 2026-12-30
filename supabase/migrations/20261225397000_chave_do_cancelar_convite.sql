-- `recursos.cancelar_convite`: o app só mostra os convites pendentes e o cancelar quando o servidor diz.
--
-- A chave nasce desligada e, desligada, o campo não vem: a resposta é a mesma de antes. Ligar e desligar é por
-- privado.mudar_cancelar_convite, que guarda o registro (supabase/operacao/cancelar-convite.md).
-- Volta: supabase/operacao/voltar-chave-do-cancelar-convite.sql

select set_config('lock_timeout', '2s', true);

create table privado.cancelar_convite_registro (
  ordem     bigint      generated always as identity,
  ligado    boolean     not null,
  motivo    text,
  mudada_em timestamptz not null
);
comment on table privado.cancelar_convite_registro is
  'Cada vez que a chave recursos.cancelar_convite foi ligada ou desligada, com o motivo. Sem dado pessoal.';
alter table privado.cancelar_convite_registro enable row level security;
revoke all on table privado.cancelar_convite_registro from public, anon, authenticated, service_role;
grant select on table privado.cancelar_convite_registro to service_role;

-- Desligar nunca é recusado por falta de motivo.
create function privado.mudar_cancelar_convite(p_ligar boolean, p_motivo text)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  if p_ligar is null or (p_ligar and p_motivo is null)
     or length(btrim(p_motivo)) not between 5 and 200 then
    raise exception 'motivo_obrigatorio' using errcode = '22023', hint = 'De 5 a 200 letras, sem dado pessoal.';
  end if;
  update privado.recurso set ligado = p_ligar where chave = 'cancelar_convite';
  insert into privado.cancelar_convite_registro (ligado, motivo, mudada_em)
  values (p_ligar, btrim(p_motivo), privado.agora());
  return p_ligar;
end $$;
comment on function privado.mudar_cancelar_convite(boolean, text) is
  'Liga ou desliga o recurso cancelar_convite da configuração do app e registra. Só o service_role executa.';
revoke all on function privado.mudar_cancelar_convite(boolean, text) from public, anon, authenticated;
grant execute on function privado.mudar_cancelar_convite(boolean, text) to service_role;

-- Sem versão mínima por plataforma: app que não conhece o campo o ignora.
insert into privado.recurso (chave, ligado) values ('cancelar_convite', false) on conflict (chave) do nothing;

do $recurso$
declare
  c_config constant text := E'\'recursos\', ';
  v_def    text := pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_config, '')) <> length(c_config) then
    raise exception 'configuracao_do_app mudou: confira onde entra cancelar_convite';
  end if;
  execute replace(v_def, c_config, c_config || E'case when privado.recurso_ligado(\'cancelar_convite\')\n'
    || E'                      then jsonb_build_object(\'cancelar_convite\', true) else \'{}\'::jsonb end || ');
end $recurso$;
