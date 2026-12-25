-- Volta de 20261225230000 (a equipe segue o manual). Antes das voltas do #865 para trás.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-manual-da-equipe.sql
--
-- ATENÇÃO: depois dela, ocultar, reexibir, suspender, reativar, classificar, corrigir, gravar a regra, tirar do arquivo e marcar o
-- suporte voltam a aceitar qualquer conta ativa que não seja a do alvo. Nenhum dado muda, e a lista da equipe fica como está.
-- Volte junto o `scripts/moderar.sh`, que usa as funções apagadas aqui, e a função `enviar-email`, que sem o campo diz os dois prazos.
begin;
set local lock_timeout = '2s';

drop function privado.retiradas_com_motivo();
drop function privado.como_ficou_no_arquivo(uuid);
drop function privado.sobre_o_conteudo(text, uuid, uuid);

CREATE OR REPLACE FUNCTION privado.operacao_exigir_operador(operador uuid, alvo uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if operador is null then
    perform public.erro(422, 'campo_obrigatorio', 'operador_id');
  end if;

  -- Conta ativa: a ocorrência aponta para ela (`autor_id not null references usuario`).
  if not exists (select 1 from public.usuario u
                  where u.id = operador and u.estado = 'ativa') then
    perform public.erro(422, 'campo_invalido', 'operador_id');
  end if;

  -- Quem age sobre a própria conta ou a própria vaga não é a Equipe Frila agindo.
  if operador = alvo then
    perform public.erro(422, 'campo_invalido', 'operador_id');
  end if;
end $function$
;

CREATE OR REPLACE FUNCTION privado.dados_do_email(p_ocorrencia_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_o      public.ocorrencia%rowtype;
  v_email  text;
  v_estado public.estado_conta;
  v_prazo  date;
  v_decidir timestamptz;
  v_automatico text;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia_id;
  if not found then
    return null;
  end if;

  select u.email::text, u.estado into v_email, v_estado
    from public.usuario u where u.id = v_o.autor_id;

  select d.automatico into v_automatico from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id;
  if v_o.tipo = 'denuncia' and (privado.motivo_urgente(v_o.motivo) or v_automatico is not null) then
    v_decidir := privado.denuncia_decidir_ate(v_o.id);
    v_prazo   := (v_decidir at time zone 'America/Sao_Paulo')::date;
  else
    v_prazo := coalesce(v_o.email_prazo_ate, privado.prazo_de_resposta(v_o.criada_em));
  end if;

  return jsonb_build_object(
    'ocorrencia_id',      v_o.id,
    'tipo',               v_o.tipo::text,
    'motivo',             v_o.motivo,
    'criada_em',          v_o.criada_em,
    'prazo_resposta_ate', v_prazo,
    -- A casa ou a pessoa, sem dizer qual: o e-mail da equipe cita o protocolo, e quem
    -- abre o protocolo vê o resto.
    'alvo_tipo',          case
                            when v_o.estabelecimento_id is not null then 'estabelecimento'
                            when v_o.usuario_id is not null         then 'profissional'
                          end,
    'equipe_pendente',    v_o.email_equipe_em is null,
    -- Conta anonimizada perdeu o endereço (RF25): não há para onde mandar, e insistir
    -- seria retentativa infinita. `suspensa` continua recebendo — é justamente quem
    -- precisa do protocolo da contestação (RF24).
    'autor_pendente',     v_o.email_autor_em is null
                            and v_email is not null
                            and v_estado <> 'anonimizada'
                            and not exists (select 1 from privado.denuncia_detalhe d left join privado.conteudo_escondido e on e.id = d.escondido_id
                                             where d.ocorrencia_id = v_o.id and v_o.resolvido_em is not null and (e.decisao is not null or d.fora_do_frila_em is not null)),
    'autor_email',        case when v_estado <> 'anonimizada' then v_email end,
    'tentativas',         v_o.email_tentativas
  ) || case when v_decidir is null then '{}'::jsonb
            else jsonb_build_object('decidir_ate', v_decidir, 'conteudo_oculto', privado.denuncia_esconde(v_o.id)) end
    || case when v_automatico in ('limite', 'ma_fe') then jsonb_build_object('freio', v_automatico) else '{}'::jsonb end
    || case when privado.denuncia_separada(v_o.id) then '{"separada": true}'::jsonb
            when exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and privado.denuncia_espera_decisao(v_o.id) and privado.aviso_segurado(d.escondido_id))
            then '{"aviso_segurado": true}'::jsonb
            when privado.denuncia_de_conteudo_mantido(v_o.id) and v_o.resolvido_em is null
            then jsonb_build_object('mantido_antes', true, 'resposta_pronta', privado.motivo_da_resposta_pronta(v_o.id)) else '{}'::jsonb end;
end $function$
;

commit;
