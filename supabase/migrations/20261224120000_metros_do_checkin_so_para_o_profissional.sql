-- Os metros da chegada e da saída são só do profissional (contrato 0.2.132).
--
-- A casa precisa saber se a presença está confirmada e como (`checkin_tipo`, `verificacao`), não a quantos metros a
-- pessoa estava. Os campos continuam nas respostas, nulos para a casa: nenhum app instalado quebra. O servidor segue
-- guardando os metros, que decidem o raio e o código da chegada.

set local lock_timeout = '5s';

-- ── 1. O turno: meus_turnos e exportação ───────────────────────────────────────
-- Troca só as duas linhas, sobre a definição em vigor, para não desfazer outra mudança da mesma função. Se as linhas não
-- estiverem lá, a migração para aqui.
do $$
declare
  v_def text := pg_get_functiondef('privado.turno_em_json(uuid, uuid)'::regprocedure);
  v_campo text;
  v_antes text;
begin
  foreach v_campo in array array['checkin_distancia_m', 'checkout_distancia_m'] loop
    v_antes := v_def;
    v_def := regexp_replace(v_def, '(''' || v_campo || ''',\s*)t\.' || v_campo || ',',
      '\1case when privado.usuario_do_profissional(p.profissional_id) = autor then t.' || v_campo || ' end,');
    if v_def = v_antes then
      raise exception 'privado.turno_em_json não tem mais a linha de %', v_campo;
    end if;
  end loop;
  execute v_def;
end $$;

-- ── 2. A leitura direta da tabela ──────────────────────────────────────────────
-- A política `turno_leitura` decide as linhas; as duas colunas de metros ficam fora da API. Coluna nova na tabela
-- precisa entrar nesta lista para ser lida pela API.
revoke select on public.turno from authenticated;
grant select (id, posicao_id, checkin_em, checkin_tipo, checkin_confirmado_em, checkout_em, verificacao,
              valor_acordado_centavos, checkin_recebido_em, checkout_recebido_em, a_caminho_em)
  on public.turno to authenticated;

-- ── 3. A confirmação da chegada pela casa ──────────────────────────────────────
create or replace function public.confirmar_checkin_manual(turno_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_uid uuid := (select auth.uid());
  v_pos public.posicao%rowtype;
  v_t   public.turno%rowtype;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  perform privado.exigir_conta_ativa();

  if confirmar_checkin_manual.turno_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'turno_id');
  end if;

  select p.* into v_pos
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
   where t.id = confirmar_checkin_manual.turno_id;

  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- RF20: quem confirma é a casa.
  if not privado.eh_membro(privado.estabelecimento_da_vaga(v_pos.vaga_id)) then
    perform public.erro(403, 'sem_permissao');
  end if;

  -- A trava do turno (0.2.69).
  select * into v_t from public.turno t where t.id = confirmar_checkin_manual.turno_id for update;

  if v_t.checkin_em is null then
    perform public.erro(409, 'checkin_pendente');
  end if;

  if v_t.checkin_tipo <> 'manual' then
    perform public.erro(409, 'checkin_ja_confirmado');
  end if;

  if v_t.checkin_confirmado_em is not null then
    return jsonb_build_object(
      'turno_id',      v_t.id,
      'tipo',          v_t.checkin_tipo,
      'verificacao',   v_t.verificacao,
      'registrado_em', v_t.checkin_em,
      'distancia_m',   null);  -- 0.2.132: os metros são só do profissional
  end if;

  -- Posição cancelada vem antes da trava de prazo (409 vaga_encerrada, posicao_cancelada).
  if v_pos.estado = 'cancelada' then
    perform public.erro(409, 'vaga_encerrada', 'posicao_cancelada');
  end if;

  -- Trava de prazo com tolerância tardia de 24 horas (Decisão JP 12/11/2026).
  if privado.agora() > v_pos.fim_em + privado.prazo_da_confirmacao_tardia() or v_t.verificacao = 'nao_verificado' then
    perform public.erro(422, 'fora_da_janela');
  end if;

  update public.turno t
     set checkin_confirmado_em = privado.agora(),
         verificacao           = 'verificado'
   where t.id = confirmar_checkin_manual.turno_id
  returning * into v_t;

  perform privado.recalcular_comparecimento(v_pos.profissional_id);

  return jsonb_build_object(
    'turno_id',      v_t.id,
    'tipo',          v_t.checkin_tipo,
    'verificacao',   v_t.verificacao,
    'registrado_em', v_t.checkin_em,
    'distancia_m',   null);  -- 0.2.132: os metros são só do profissional
end $function$;
