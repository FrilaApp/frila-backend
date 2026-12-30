-- 20261225230000_manual_da_equipe.sql
--
-- A equipe segue o manual (supabase/operacao/equipe-frila.md):
--   1. toda ação da equipe pede conta ativa na lista (`privado.conta_equipe`), e não só as que já pediam;
--   2. `retiradas` diz do que se trata e o motivo gravado;
--   3. quem classifica lê como ficou;
--   4. o e-mail interno de denúncia de motivo `outro` sabe se há foto, para cobrar o mesmo prazo do alerta e da fila.
--
-- Volta: supabase/operacao/voltar-manual-da-equipe.sql.

set lock_timeout = '5s';

-- ── 1. Toda ação da equipe pede a lista ───────────────────────────────────────
-- É a porta por onde passam ocultar, reexibir, suspender, reativar, classificar, corrigir, gravar a regra, tirar do arquivo e marcar o
-- suporte. A recusa de fora da lista vem por último: as recusas que já existiam continuam iguais.
create or replace function privado.operacao_exigir_operador(operador uuid, alvo uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

-- ── 2 e 3. O que a equipe lê sobre uma retirada ───────────────────────────────
create function privado.sobre_o_conteudo(p_conteudo text, p_referencia uuid, p_retirada uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case p_conteudo
           when 'foto_perfil' then
             case when exists (select 1 from privado.midia m where m.id = p_referencia and m.estabelecimento_id is not null)
                  then 'foto da casa' else 'foto de perfil' end
           when 'texto_vaga' then
             case when exists (select 1 from public.ocorrencia o where o.id = p_retirada and o.resultado like 'Vaga ocultada%')
                  then 'vaga inteira' else 'texto da vaga' end
             || coalesce((select ' (' || f.nome || ', ' || to_char(v.inicio_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') || ')'
                            from public.vaga v join public.funcao f on f.id = v.funcao_id where v.id = p_referencia), '')
           when 'texto_perfil' then 'texto do perfil'
           when 'recado_chamada' then 'recado de chamada'
           when 'motivo_cancelamento' then 'motivo de cancelamento'
           else p_conteudo
         end
$$;

-- As linhas de `retiradas_para_a_equipe`, com o que são e o motivo. Só o que a equipe ou a conferência gravaram: nada vem da
-- denúncia, nem o relato, nem quem denunciou, nem o motivo que a pessoa marcou.
create function privado.retiradas_com_motivo()
returns table (retirada uuid, situacao text, conteudo text, referencia uuid, desde timestamptz, sobre text, motivo text)
language sql
stable
security definer
set search_path = ''
as $$
  select r.retirada, r.situacao, r.conteudo, r.referencia, r.desde,
         privado.sobre_o_conteudo(r.conteudo, r.referencia, r.retirada),
         case when r.retirada is null then null else coalesce(
           (select regexp_replace(o.motivo, '^Moderação Diretriz 1\.2( \(texto\))?: ', '')
              from public.ocorrencia o
             where o.id = r.retirada and o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'),
           (select e.decisao_motivo from privado.conteudo_escondido e where e.id = r.retirada),
           (select 'foto recusada: ' || case m.motivo_recusa
                                          when 'foto_inadequada' then 'foto inadequada para o perfil'
                                          when 'texto_ou_dado_pessoal' then 'texto ou dado pessoal na foto'
                                          when 'nao_e_pessoa_ou_servico' then 'a foto não mostra uma pessoa nem um serviço'
                                          else m.motivo_recusa end
              from privado.decisao_da_foto f join privado.midia m on m.id = f.midia_id
             where f.retirada_id = r.retirada and m.motivo_recusa is not null),
           'sem motivo guardado') end
    from privado.retiradas_para_a_equipe() r
   order by r.desde
$$;

-- O que ficou gravado, em frases, a partir do número de uma retirada ou de uma ocorrência. O caso separado não aparece, como na lista.
create function privado.como_ficou_no_arquivo(p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  with alvo as (
    select t.* from privado.retiradas() t
     where (t.retirada = p_id or t.retirada in (select privado.retiradas_ligadas(p_id)))
       and not privado.retirada_separada(t.retirada)
  )
  select coalesce(
    nullif(concat_ws(E'\n',
      (select string_agg(format('Retirada %s (%s): %s; %s.', t.retirada, privado.sobre_o_conteudo(t.conteudo, t.referencia, t.retirada),
                case t.classificacao when 'pendente' then 'sem classificação' else 'classificação ' || t.classificacao end,
                case when t.fora then 'fora do arquivo dos dados'
                     when t.classificacao = 'pendente' then 'ainda não entra no arquivo dos dados'
                     else 'entra no arquivo dos dados de quem publicou' end), E'\n' order by t.em, t.retirada) from alvo t),
      (select format('Ocorrência %s: fora do arquivo dos dados.', x.ocorrencia_id) from privado.ocorrencia_fora_do_arquivo x
        where x.ocorrencia_id = p_id)), ''),
    'Nenhuma retirada ligada a este número.')
$$;

revoke all on function privado.sobre_o_conteudo(text, uuid, uuid), privado.retiradas_com_motivo(), privado.como_ficou_no_arquivo(uuid)
  from public, anon, authenticated;
grant execute on function privado.sobre_o_conteudo(text, uuid, uuid), privado.retiradas_com_motivo(), privado.como_ficou_no_arquivo(uuid)
  to service_role;

-- ── 4. O e-mail interno sabe se a denúncia de motivo `outro` tem foto ─────────
create or replace function privado.dados_do_email(p_ocorrencia_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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
    -- Em `outro`, o prazo do alerta e da fila depende da foto (`privado.denuncia_prazo_ate`).
    || case when v_o.tipo = 'denuncia' and v_o.motivo = 'outro' then jsonb_build_object('com_foto', v_o.midia_id is not null) else '{}'::jsonb end
    || case when v_automatico in ('limite', 'ma_fe') then jsonb_build_object('freio', v_automatico) else '{}'::jsonb end
    || case when privado.denuncia_separada(v_o.id) then '{"separada": true}'::jsonb
            when exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and privado.denuncia_espera_decisao(v_o.id) and privado.aviso_segurado(d.escondido_id))
            then '{"aviso_segurado": true}'::jsonb
            when privado.denuncia_de_conteudo_mantido(v_o.id) and v_o.resolvido_em is null
            then jsonb_build_object('mantido_antes', true, 'resposta_pronta', privado.motivo_da_resposta_pronta(v_o.id)) else '{}'::jsonb end;
end $$;

reset lock_timeout;
