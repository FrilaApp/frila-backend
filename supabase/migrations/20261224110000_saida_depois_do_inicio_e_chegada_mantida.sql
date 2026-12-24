-- A saída vale do início do turno em diante, e a chegada boa não é apagada por um toque pior (contrato 0.2.130).
--
-- 1. Check-out. A janela começava 60 minutos antes do início, o mesmo piso do check-in (20261111180000), sem um caso
--    que a pedisse. A saída não se desfaz, então agora ela só vale a partir do início previsto. Antes disso:
--    `422 fora_da_janela` com `details: antes_do_inicio`. O código é o que os apps já tratam, inclusive na fila sem
--    rede. O limite de fim + 60 min, o relógio adiantado e a isenção da conta de demonstração não mudam.
-- 2. Check-in por código. Com uma chegada dentro do raio e do prazo gravada, um novo toque longe ou sem posição não a
--    troca. Toque bom renova o prazo; chegada que já não vale é trocada, como antes.

-- ── 1. Check-out ───────────────────────────────────────────────────────────────
create or replace function privado.exigir_janela_checkout(registrado_em timestamp with time zone, inicio timestamp with time zone, fim timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if registrado_em is null then
    perform public.erro(422, 'campo_obrigatorio', 'registrado_em');
  end if;

  -- Dois minutos de folga para o relógio do aparelho adiantado
  if registrado_em > privado.agora() + interval '2 minutes' then
    perform public.erro(422, 'registro_no_futuro');
  end if;

  -- A conta de revisão da App Store atravessa a janela
  if privado.conta_de_demonstracao() then
    return;
  end if;

  -- Janela do check-out: do início previsto até 60 min após o fim previsto. O motivo separa a saída que ainda não
  -- vale da que já não vale, para a tela dizer a coisa certa.
  if registrado_em < inicio then
    perform public.erro(422, 'fora_da_janela', 'antes_do_inicio');
  end if;
  if registrado_em > (fim + interval '60 minutes') then
    perform public.erro(422, 'fora_da_janela');
  end if;
end $function$;

comment on function privado.exigir_janela_checkout(timestamptz, timestamptz, timestamptz) is
  'A janela do registro de saída (check-out): do início previsto até 60 min após o fim previsto, com 2 min de folga para relógio adiantado. Antes do início, fora_da_janela com details antes_do_inicio. Conta de demonstração atravessa.';

-- ── 2. Check-in ────────────────────────────────────────────────────────────────
-- A mesma conta de `gerar_codigo_checkin` e de `codigo_disponivel`: raio e prazo de `privado.regra_checkin_codigo`.
create function privado.chegada_vale(distancia_m integer, recebido_em timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(
    chegada_vale.distancia_m <= coalesce((select r.raio_proximidade_m from privado.regra_checkin_codigo r), 50)
    and privado.agora() - chegada_vale.recebido_em
        <= make_interval(secs => coalesce((select r.validade_proximidade_s from privado.regra_checkin_codigo r), 900)),
    false)
$$;
revoke all on function privado.chegada_vale(integer, timestamptz) from public, anon, authenticated;
comment on function privado.chegada_vale(integer, timestamptz) is
  'A chegada libera o código da casa: dentro do raio e do prazo de privado.regra_checkin_codigo, pelo relógio do servidor.';

-- O texto deste comportamento já está no contrato desde a 0.2.130; argumentos e retorno são os de antes.
-- contrato: corpo-sem-mudanca-de-superficie public.fazer_checkin 0.2.131
create or replace function public.fazer_checkin(turno_id uuid, distancia_m integer DEFAULT NULL::integer, registrado_em timestamp with time zone DEFAULT NULL::timestamp with time zone, sinais jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_uid          uuid := (select auth.uid());
  v_agora        timestamptz := privado.agora();
  v_pos          public.posicao%rowtype;
  v_t            public.turno%rowtype;
  v_tipo         public.tipo_registro;
  v_ver          public.verificacao_turno;
  v_codigo       boolean;           -- a chave do código vale para a casa do turno
  v_exigido      boolean := false;
  v_ja_registrou boolean := false;
  v_mantem       boolean := false;  -- a chegada gravada continua valendo e o toque novo é pior
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_perfil('profissional');

  if fazer_checkin.turno_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'turno_id');
  end if;

  v_pos := privado.turno_do_profissional(fazer_checkin.turno_id);
  if v_pos.id is null then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Trava de concorrência com FOR UPDATE para serializar execuções e evitar corridas
  select * into v_t from public.turno t where t.id = fazer_checkin.turno_id for update;
  v_codigo := privado.recurso_ligado_para('checkin_por_codigo',
                                          privado.estabelecimento_da_vaga(v_pos.vaga_id));

  -- Se já estiver verificado por qualquer caminho, o registro é imutável: devolve imediatamente
  if v_t.verificacao = 'verificado' then
    return privado.resposta_do_checkin(v_t, v_codigo);
  end if;

  -- Para fluxo legado (chave desligada), idempotência clássica: reenviar devolve o gravado
  if not v_codigo and v_t.checkin_em is not null then
    return privado.resposta_do_checkin(v_t, v_codigo);
  end if;

  perform privado.exigir_janela(fazer_checkin.registrado_em, v_pos.inicio_em, v_pos.fim_em);

  -- Decisão do JP (13/11/2026): tolerância zero. O toque que chega ao servidor após o fim previsto
  -- do turno é recusado com 422 fora_da_janela, mesmo que o celular diga que foi feito dentro da janela.
  if not privado.conta_de_demonstracao() and v_agora > v_pos.fim_em then
    perform public.erro(422, 'fora_da_janela');
  end if;

  if fazer_checkin.distancia_m is not null and fazer_checkin.distancia_m < 0 then
    perform public.erro(422, 'campo_invalido', 'distancia_m');
  end if;

  if v_codigo and fazer_checkin.sinais is not null
     and not privado.sinais_validos(fazer_checkin.sinais) then
    perform public.erro(422, 'campo_invalido', 'sinais');
  end if;

  v_ja_registrou := (v_t.checkin_em is not null);

  -- NOVO FLUXO SEMIAUTOMÁTICO (Direção JP 10/11/2026):
  -- Quando checkin_por_codigo está ligado, sinais nil JAMAIS auto-verificam.
  -- A presença NUNCA é verificada automaticamente pelo toque no app: fica sempre
  -- manual e pendente com codigo_exigido = true.
  -- Se o profissional já tinha tocado longe ou sem GPS, este novo toque renova a proximidade
  -- e o timestamp de recepção do servidor (checkin_recebido_em), preservando o instante inicial (checkin_em).
  -- A chegada boa (dentro do raio e do prazo) só é trocada por outra boa (0.2.130): um toque longe ou sem
  -- posição não a apaga nem estica o prazo dela.
  if v_codigo then
    v_tipo    := 'manual';
    v_ver     := 'pendente';
    v_exigido := true;
    v_mantem  := privado.chegada_vale(v_t.checkin_distancia_m, v_t.checkin_recebido_em)
                 and not privado.chegada_vale(fazer_checkin.distancia_m, v_agora);
  else
    if fazer_checkin.distancia_m is not null and fazer_checkin.distancia_m <= 200 then
      v_tipo := 'geolocalizado';
      v_ver  := 'verificado';
    else
      v_tipo := 'manual';
      v_ver  := 'pendente';
    end if;
    v_exigido := false;
  end if;

  update public.turno t
     set -- Preserva o instante original da 1ª chegada se já registrado; caso contrário usa o informado ou servidor
         checkin_em          = coalesce(v_t.checkin_em, fazer_checkin.registrado_em, v_agora),
         -- checkin_recebido_em atualiza para v_agora no servidor (renovando a janela de frescor de elegibilidade):
         checkin_recebido_em = case when v_mantem then v_t.checkin_recebido_em else v_agora end,
         checkin_tipo        = v_tipo,
         checkin_distancia_m = case when v_mantem then v_t.checkin_distancia_m
                                    when v_tipo = 'geolocalizado' or v_codigo
                                    then fazer_checkin.distancia_m else null end,
         verificacao         = v_ver
   where t.id = fazer_checkin.turno_id
  returning * into v_t;

  if v_exigido then
    insert into privado.checkin_codigo (turno_id, codigo_exigido) values (v_t.id, true)
      on conflict (turno_id) do update set codigo_exigido = true;
  end if;

  if v_ver = 'verificado' then
    perform privado.recalcular_comparecimento(v_pos.profissional_id);
  end if;

  -- RF13: Notifica membros do estabelecimento apenas no primeiro registro (sem duplicar notificações em reenvios)
  if not v_ja_registrou then
    perform privado.notificar_membros(
      privado.estabelecimento_da_vaga(v_pos.vaga_id),
      case when v_ver = 'verificado' then 'checkin'
           else 'checkin_manual_pendente' end::public.tipo_notificacao,
      v_t.id,
      jsonb_build_object('turno_id', v_t.id, 'vaga_id', v_pos.vaga_id));
  end if;

  return privado.resposta_do_checkin(v_t, v_codigo);
end $function$;
