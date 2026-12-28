-- Volta de 20261225408000 (reenvio da chegada e da saída depois do prazo).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-registro-repetido.sql
--
-- Tira os dois atalhos. Nenhum registro muda. Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

do $volta$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('public.fazer_checkin(uuid,integer,timestamp with time zone,jsonb)',
     $a$  perform privado.exigir_janela(fazer_checkin.registrado_em, v_pos.inicio_em, v_pos.fim_em);

  -- Depois do fim, o reenvio da chegada já gravada (o mesmo turno e a mesma hora do toque) responde o registro, sem gravar
  -- nada. Dentro do prazo o reenvio segue como antes, e posição cancelada segue as conferências abaixo.
  if v_t.checkin_em = fazer_checkin.registrado_em and v_agora > v_pos.fim_em and v_pos.estado <> 'cancelada'
     and not privado.conta_de_demonstracao() then
    return privado.resposta_do_checkin(v_t, v_codigo);
  end if;
$a$,
     $b$  perform privado.exigir_janela(fazer_checkin.registrado_em, v_pos.inicio_em, v_pos.fim_em);
$b$),
    ('public.fazer_checkout(uuid,integer,timestamp with time zone)',
     $a$  perform privado.exigir_janela_checkout(fazer_checkout.registrado_em,
                                         v_pos.inicio_em, v_pos.fim_em);

  -- O reenvio da saída já gravada (o mesmo turno e a mesma hora do toque) responde o registro, mesmo que chegue depois do
  -- prazo, sem gravar nada. Posição cancelada segue as conferências abaixo.
  if v_t.checkout_em = fazer_checkout.registrado_em and v_pos.estado <> 'cancelada' then
    return jsonb_build_object(
      'turno_id',      v_t.id,
      'tipo',          coalesce(v_t.checkin_tipo, 'manual'),
      'verificacao',   v_t.verificacao,
      'registrado_em', v_t.checkout_em,
      'distancia_m',   v_t.checkout_distancia_m);
  end if;
$a$,
     $b$  perform privado.exigir_janela_checkout(fazer_checkout.registrado_em,
                                         v_pos.inicio_em, v_pos.fim_em);
$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception '% não está como se esperava', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $volta$;
