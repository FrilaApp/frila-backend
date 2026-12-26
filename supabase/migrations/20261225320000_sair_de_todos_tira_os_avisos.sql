-- "Sair de todos os dispositivos" também tira os aparelhos da conta da lista de avisos (public.dispositivo), na mesma transação
-- em que encerra as sessões e a confiança dos aparelhos. E o registro de aparelho (registrar_dispositivo) só grava com a sessão
-- de quem chama ainda aberta. Nas duas funções, assinatura, retorno e permissões não mudam.
--
-- Ordem das travas: o registro trava a própria sessão (for key share) antes de gravar; sair apaga a sessão antes de apagar a
-- lista. A exclusão de conta trava o usuario antes de apagar a lista e não apaga sessão, então não há ciclo.
-- O aparelho volta à lista quando a pessoa entra de novo (registrar_dispositivo).
--
-- Volta: supabase/operacao/voltar-sair-de-todos-tira-os-avisos.sql

select set_config('lock_timeout', '2s', true);

create or replace function privado.revogar_todos_dispositivos(
  p_usuario_id uuid
)
returns integer
language plpgsql
security definer set search_path = ''
as $$
declare
  v_agora     timestamptz := privado.agora();
  v_revogados integer := 0;
begin
  update privado.dispositivos_confiaveis
     set revogado_em = v_agora
   where usuario_id = p_usuario_id
     and revogado_em is null;

  get diagnostics v_revogados = row_count;

  delete from privado.sessoes_verificadas
   where usuario_id = p_usuario_id;

  delete from auth.sessions
   where user_id = p_usuario_id;

  -- Os avisos vão para os aparelhos desta lista: sair de todos tira a conta dela.
  delete from public.dispositivo
   where usuario_id = p_usuario_id;

  return v_revogados;
end $$;

create or replace function public.registrar_dispositivo(
  token_fcm text default null,
  plataforma text default null,
  versao_app text default null
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid         uuid := (select auth.uid());
  v_agora       timestamptz := privado.agora();
  v_token       text := pg_catalog.btrim(registrar_dispositivo.token_fcm);
  v_plataforma  public.plataforma;
  v_versao      text := nullif(pg_catalog.btrim(registrar_dispositivo.versao_app), '');
  v_disp        public.dispositivo%rowtype;
  v_sid_txt     text := (select auth.jwt()) ->> 'session_id';
  v_sessao      uuid := case when pg_input_is_valid(v_sid_txt, 'uuid') then v_sid_txt::uuid end;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  -- A sessão de quem chama precisa seguir aberta, e fica travada até o fim: quem sai espera este registro terminar, e só então
  -- apaga; um pedido com o acesso de uma sessão que já saiu não põe o aparelho de volta na lista.
  perform 1 from auth.sessions s
   where s.id = v_sessao and s.user_id = v_uid and (s.not_after is null or s.not_after > privado.agora())
     for key share;
  if not found then
    perform public.erro(401, 'nao_autenticado');
  end if;

  perform privado.exigir_conta_ativa();

  if v_token is null or v_token = '' then
    perform public.erro(422, 'campo_obrigatorio', 'token_fcm');
  end if;

  if pg_catalog.length(v_token) < 20 or pg_catalog.length(v_token) > 4096 then
    perform public.erro(422, 'campo_invalido', 'token_fcm');
  end if;

  if registrar_dispositivo.plataforma is null
     or pg_catalog.btrim(registrar_dispositivo.plataforma) = '' then
    perform public.erro(422, 'campo_obrigatorio', 'plataforma');
  end if;

  if not registrar_dispositivo.plataforma
         = any (pg_catalog.enum_range(null::public.plataforma)::text[]) then
    perform public.erro(422, 'campo_invalido', 'plataforma');
  end if;

  v_plataforma := registrar_dispositivo.plataforma::public.plataforma;

  if v_versao is not null and pg_catalog.length(v_versao) > 32 then
    perform public.erro(422, 'campo_invalido', 'versao_app');
  end if;

  insert into public.dispositivo (usuario_id, token_fcm, plataforma, versao_app, atualizado_em, vinculo_id)
  values (v_uid, v_token, v_plataforma, v_versao, v_agora, gen_random_uuid())
  on conflict (token_fcm) do update
    set usuario_id    = excluded.usuario_id,
        plataforma    = excluded.plataforma,
        versao_app    = coalesce(excluded.versao_app, public.dispositivo.versao_app),
        atualizado_em = excluded.atualizado_em,
        vinculo_id    = case
          when public.dispositivo.usuario_id = excluded.usuario_id then public.dispositivo.vinculo_id
          else gen_random_uuid()
        end
  returning * into v_disp;

  return pg_catalog.jsonb_build_object(
    'plataforma',    v_disp.plataforma,
    'atualizado_em', v_disp.atualizado_em,
    'vinculo_id',    v_disp.vinculo_id
  );
end $$;
