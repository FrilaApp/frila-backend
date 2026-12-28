-- 20261225408000_registro_repetido_depois_do_prazo.sql
--
-- O reenvio da chegada e da saída já gravadas responde o que está gravado, também depois do prazo. A resposta do registro pode
-- se perder no caminho, e o aplicativo repete o envio com a mesma hora do toque (`registrado_em`).
--
--   * Reenvio é o mesmo turno, da mesma conta, com a mesma hora do toque.
--   * Nada passa a ser aceito fora do prazo, e o reenvio não grava nada. As conferências da hora do toque seguem valendo.
--   * A primeira saída e a primeira chegada tardias seguem recusadas. Posição cancelada segue como antes.
--
-- Volta: supabase/operacao/voltar-registro-repetido.sql.

set local lock_timeout = '2s';

-- Cada troca conferida: texto diferente para a migração.
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('public.fazer_checkin(uuid,integer,timestamp with time zone,jsonb)',
     $a$  perform privado.exigir_janela(fazer_checkin.registrado_em, v_pos.inicio_em, v_pos.fim_em);
$a$,
     $b$  perform privado.exigir_janela(fazer_checkin.registrado_em, v_pos.inicio_em, v_pos.fim_em);

  -- Depois do fim, o reenvio da chegada já gravada (o mesmo turno e a mesma hora do toque) responde o registro, sem gravar
  -- nada. Dentro do prazo o reenvio segue como antes, e posição cancelada segue as conferências abaixo.
  if v_t.checkin_em = fazer_checkin.registrado_em and v_agora > v_pos.fim_em and v_pos.estado <> 'cancelada'
     and not privado.conta_de_demonstracao() then
    return privado.resposta_do_checkin(v_t, v_codigo);
  end if;
$b$),
    ('public.fazer_checkout(uuid,integer,timestamp with time zone)',
     $a$  perform privado.exigir_janela_checkout(fazer_checkout.registrado_em,
                                         v_pos.inicio_em, v_pos.fim_em);
$a$,
     $b$  perform privado.exigir_janela_checkout(fazer_checkout.registrado_em,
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
$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception 'registro_repetido: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
