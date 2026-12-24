-- minhas_chamadas pulava uma chamada por página, para o profissional e para a casa.
--
-- O proximo_cursor era montado com o item limite+1, lido só para saber se havia mais e não devolvido, e a
-- página seguinte usa `<`: aquele item nunca aparecia. O cursor passa a apontar para o último item devolvido.
--
-- O formato do cursor não muda, então o já emitido continua aceito. Ele aponta para o item pulado e segue do
-- seguinte, como antes; recarregar a lista traz tudo.
--
-- Corpo copiado de 20261108070000, com só a mudança acima.

select set_config('lock_timeout', '2s', true);

-- contrato: corpo-sem-mudanca-de-superficie public.minhas_chamadas 0.2.124

create or replace function public.minhas_chamadas(
  estado text default null,
  cursor text default null,
  limite int default 20
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_uid       uuid := (select auth.uid());
  v_perfil    text;
  v_prof_id   uuid;
  v_limite    int := coalesce(minhas_chamadas.limite, 20);
  v_cursor_ts timestamptz;
  v_cursor_id uuid;
  v_itens     jsonb := '[]'::jsonb;
  v_prox      text := null;
  v_ult_ts    timestamptz;
  v_ult_id    uuid;
  r           record;
  v_cont      int := 0;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  if not coalesce((select rec.ligado from privado.recurso rec where rec.chave = 'chamada_direta'), false) then
    perform public.erro(403, 'sem_permissao', 'recurso_desligado');
  end if;
  -- Conta anonimizada (excluída) é 401 e suspensa é 403, pela mesma porta das outras RPCs (RF25,
  -- RN13). O JWT pode seguir válido depois da exclusão: a recusa tem de vir do banco.
  perform privado.exigir_conta_ativa();

  select perfil into v_perfil from public.usuario where id = v_uid;
  if v_perfil is null then perform public.erro(404, 'nao_encontrado'); end if;

  if v_limite < 1 or v_limite > 20 then
    perform public.erro(422, 'campo_invalido', 'limite');
  end if;

  if minhas_chamadas.estado is not null
     and minhas_chamadas.estado not in ('aberta', 'aceita', 'recusada', 'expirada', 'cancelada', 'encerrada') then
    perform public.erro(422, 'campo_invalido', 'estado');
  end if;

  if minhas_chamadas.cursor is not null then
    begin
      v_cursor_ts := (split_part(convert_from(decode(minhas_chamadas.cursor, 'base64'), 'UTF8'), '#', 1))::timestamptz;
      v_cursor_id := (split_part(convert_from(decode(minhas_chamadas.cursor, 'base64'), 'UTF8'), '#', 2))::uuid;
    exception when others then
      perform public.erro(422, 'cursor_invalido');
    end;
    if v_cursor_ts is null or v_cursor_id is null then
      perform public.erro(422, 'cursor_invalido');
    end if;
  end if;

  if v_perfil = 'profissional' then
    select id into v_prof_id from public.profissional where usuario_id = v_uid;
    for r in
      select c.*, v.funcao_id, v.inicio_em, v.fim_em, v.valor_centavos, f.nome as funcao_nome, f.categoria as funcao_categoria
        from public.chamada c
        join public.vaga v on v.id = c.vaga_id
        join public.funcao f on f.id = v.funcao_id
       where c.profissional_id = v_prof_id
         and (minhas_chamadas.estado is null or c.estado = minhas_chamadas.estado)
         and not privado.bloqueado_com_estabelecimento(v_uid, c.estabelecimento_id)
         and (v_cursor_ts is null or (c.criada_em, c.id) < (v_cursor_ts, v_cursor_id))
       order by c.criada_em desc, c.id desc
       limit (v_limite + 1)
    loop
      v_cont := v_cont + 1;
      if v_cont <= v_limite then
        v_itens := v_itens || jsonb_build_array(
          jsonb_build_object(
            'id',                 r.id,
            'vaga_id',            r.vaga_id,
            'profissional_id',    r.profissional_id,
            'estabelecimento_id', r.estabelecimento_id,
            'estado',             r.estado,
            'recado',             r.recado,
            'motivo_recusa',      r.motivo_recusa,
            'expira_em',          r.expira_em,
            'respondida_em',      r.respondida_em,
            'criada_em',          r.criada_em,
            'funcao',             jsonb_build_object('id', r.funcao_id, 'nome', r.funcao_nome, 'categoria', r.funcao_categoria),
            'inicio_em',          r.inicio_em,
            'fim_em',             r.fim_em,
            'valor_centavos',     r.valor_centavos,
            'outra_parte',        privado.estabelecimento_publico(r.estabelecimento_id)
          )
        );
        v_ult_ts := r.criada_em;
        v_ult_id := r.id;
      else
        v_prox := encode(convert_to(v_ult_ts::text || '#' || v_ult_id::text, 'UTF8'), 'base64');
      end if;
    end loop;
  else
    -- Contratante: chamadas das casas de que é membro
    for r in
      select c.*, v.funcao_id, v.inicio_em, v.fim_em, v.valor_centavos, f.nome as funcao_nome, f.categoria as funcao_categoria
        from public.chamada c
        join public.vaga v on v.id = c.vaga_id
        join public.funcao f on f.id = v.funcao_id
        join public.membro_estabelecimento me on me.estabelecimento_id = c.estabelecimento_id
       where me.usuario_id = v_uid
         and (minhas_chamadas.estado is null or c.estado = minhas_chamadas.estado)
         and not privado.bloqueado_com_estabelecimento(privado.usuario_do_profissional(c.profissional_id), c.estabelecimento_id)
         and (v_cursor_ts is null or (c.criada_em, c.id) < (v_cursor_ts, v_cursor_id))
       order by c.criada_em desc, c.id desc
       limit (v_limite + 1)
    loop
      v_cont := v_cont + 1;
      if v_cont <= v_limite then
        v_itens := v_itens || jsonb_build_array(
          jsonb_build_object(
            'id',                 r.id,
            'vaga_id',            r.vaga_id,
            'profissional_id',    r.profissional_id,
            'estabelecimento_id', r.estabelecimento_id,
            'estado',             r.estado,
            'recado',             r.recado,
            'motivo_recusa',      r.motivo_recusa,
            'expira_em',          r.expira_em,
            'respondida_em',      r.respondida_em,
            'criada_em',          r.criada_em,
            'funcao',             jsonb_build_object('id', r.funcao_id, 'nome', r.funcao_nome, 'categoria', r.funcao_categoria),
            'inicio_em',          r.inicio_em,
            'fim_em',             r.fim_em,
            'valor_centavos',     r.valor_centavos,
            'outra_parte',        privado.perfil_publico_profissional(r.profissional_id)
          )
        );
        v_ult_ts := r.criada_em;
        v_ult_id := r.id;
      else
        v_prox := encode(convert_to(v_ult_ts::text || '#' || v_ult_id::text, 'UTF8'), 'base64');
      end if;
    end loop;
  end if;

  return jsonb_build_object('itens', v_itens, 'proximo_cursor', v_prox);
end $$;
