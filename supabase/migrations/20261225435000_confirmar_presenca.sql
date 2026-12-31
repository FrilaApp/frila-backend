-- A equipe confirma a presença de um turno em casa sem ninguém (20261225435000).
-- Vem depois de 20261225429000, que traz privado.exigir_sem_relacao_com_a_vaga.

set local lock_timeout = '5s';

-- ── 1. O registro de quem confirmou ──────────────────────────────────────────
-- Sai junto com a ocorrência, com o prazo e as travas dela. O fim do turno fica aqui porque o turno pode sair antes.
-- `if not exists`: a volta guarda a tabela quando já há confirmação, e a migração pode ser aplicada de novo.
create table if not exists privado.presenca_confirmada_pela_equipe (
  ocorrencia_id  uuid        primary key references public.ocorrencia (id) on delete cascade,
  turno_id       uuid        not null unique,
  fim_do_turno   timestamptz not null,
  confirmada_por uuid        not null,
  confirmada_em  timestamptz not null,
  motivo         text        not null
);
comment on table privado.presenca_confirmada_pela_equipe is
  'Presença confirmada pela Equipe Frila: quem, quando e por quê. Sai com a ocorrência, 5 anos depois do fim do turno.';
alter table privado.presenca_confirmada_pela_equipe enable row level security;
revoke all on privado.presenca_confirmada_pela_equipe from public, anon, authenticated, service_role;

-- O que os apps recebem em `checkin_confirmado_por`.
create or replace function privado.quem_confirmou_o_checkin(p_turno uuid, p_confirmado_em timestamptz)
returns text language sql stable security definer set search_path to '' as $$
  select case
           when exists (select 1 from privado.presenca_confirmada_pela_equipe x where x.turno_id = p_turno) then 'equipe_frila'
           when p_confirmado_em is not null then 'estabelecimento'
         end
$$;
revoke all on function privado.quem_confirmou_o_checkin(uuid, timestamptz) from public, anon, authenticated;

-- ── 2. A confirmação ─────────────────────────────────────────────────────────
create function privado.operacao_confirmar_presenca(p_posicao uuid, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_pos    public.posicao%rowtype;
  v_t      public.turno%rowtype;
  v_estab  uuid;
  v_motivo text := btrim(p_motivo);
  v_agora  timestamptz := privado.agora();
  v_oc     uuid;
begin
  if p_posicao is null then
    perform public.erro(422, 'campo_obrigatorio', 'posicao_id');
  end if;
  select v.estabelecimento_id into v_estab
    from public.posicao p join public.vaga v on v.id = p.vaga_id
   where p.id = p_posicao;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'posicao_id');
  end if;
  -- A casa presa até o fim: ninguém entra nela enquanto a equipe confirma.
  perform 1 from public.estabelecimento e where e.id = v_estab for update;
  select * into v_pos from public.posicao p where p.id = p_posicao for update;
  select * into v_t from public.turno t where t.posicao_id = v_pos.id for update;

  perform privado.operacao_exigir_operador(p_operador, privado.usuario_do_profissional(v_pos.profissional_id));
  perform privado.exigir_sem_relacao_com_a_vaga(v_pos.vaga_id, p_operador);

  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = v_estab) then
    perform public.erro(409, 'casa_com_equipe', 'posicao_id');
  end if;
  if v_t.id is null or v_t.checkin_em is null then
    perform public.erro(409, 'checkin_pendente', 'posicao_id');
  end if;

  if v_t.verificacao = 'verificado' then
    select o.id into v_oc from public.ocorrencia o
     where o.turno_id = v_t.id and o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'presenca_confirmada';
    if not found then
      perform public.erro(409, 'checkin_ja_confirmado', 'posicao_id');
    end if;
    return jsonb_build_object('posicao_id', v_pos.id, 'turno_id', v_t.id, 'ja_estava_confirmada', true,
                              'confirmada_em', v_t.checkin_confirmado_em, 'ocorrencia_id', v_oc);
  end if;
  -- Só o turno que a rotina já fechou sem a confirmação.
  if v_t.verificacao <> 'nao_verificado' or v_pos.estado <> 'cumprida' or v_pos.falta then
    perform public.erro(409, 'turno_nao_fechado', 'posicao_id');
  end if;

  update public.turno t
     set verificacao = 'verificado', checkin_confirmado_em = v_agora
   where t.id = v_t.id;
  perform privado.recalcular_comparecimento(v_pos.profissional_id);

  -- Sem estabelecimento_id: não é decisão sobre conteúdo da casa. O motivo escrito fica só no registro.
  insert into public.ocorrencia (tipo, posicao_id, turno_id, usuario_id, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_pos.id, v_t.id, privado.usuario_do_profissional(v_pos.profissional_id), p_operador,
          'Confirmação de presença pela Equipe Frila: o motivo está no registro da confirmação.', v_agora, v_agora,
          'Presença confirmada pela Equipe Frila.')
  returning id into v_oc;
  insert into privado.presenca_confirmada_pela_equipe (ocorrencia_id, turno_id, fim_do_turno, confirmada_por, confirmada_em, motivo)
  values (v_oc, v_t.id, v_pos.fim_em, p_operador, v_agora, v_motivo);

  return jsonb_build_object('posicao_id', v_pos.id, 'turno_id', v_t.id, 'ja_estava_confirmada', false,
                            'confirmada_em', v_agora, 'ocorrencia_id', v_oc);
end $$;
comment on function privado.operacao_confirmar_presenca(uuid, text, uuid) is
  'Confirma a presença de um turno fechado como não verificado, com a chegada registrada, em casa sem ninguém na equipe. Exige conta da equipe sem relação com a vaga e motivo de 10 caracteres. Repetir não muda nada. Só o service_role executa.';
revoke all on function privado.operacao_confirmar_presenca(uuid, text, uuid) from public, anon, authenticated;
grant execute on function privado.operacao_confirmar_presenca(uuid, text, uuid) to service_role;

-- ── 3. Os pontos que já existem ──────────────────────────────────────────────
-- A classe e o prazo da ocorrência, quem confirmou nas respostas aos apps, o recálculo do comparecimento e a anulação de
-- falta. Um trecho por função,
-- sobre o texto que está no banco. O trecho que já está no lugar fica como está.
do $trechos$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.ato_da_equipe',
     $a$then 'denuncia_encerrada'$a$,
     $b$then 'denuncia_encerrada'
           when p_motivo like 'Confirmação de presença pela Equipe Frila:%' or p_resultado like 'Presença confirmada pela Equipe Frila%' then 'presenca_confirmada'$b$),
    ('privado.prazo_da_ocorrencia',
     $a$
    else
      espera := 'sem_classe';
  end case;$a$,
     $b$
      -- A presença que a equipe confirmou não sai antes do turno: enquanto ele existir, é o que diz que foi a equipe. Sem o
      -- turno, o prazo conta do fim dele.
      if exists (select 1 from privado.presenca_confirmada_pela_equipe x join public.turno t on t.id = x.turno_id
                  where x.ocorrencia_id = o.id) then
        vence_em := null;
        espera := 'turno_existe';
      else
        vence_em := coalesce((select x.fim_do_turno + interval '5 years' from privado.presenca_confirmada_pela_equipe x
                               where x.ocorrencia_id = o.id), vence_em);
      end if;

    else
      espera := 'sem_classe';
  end case;$b$),
    ('privado.turno_em_json',
     $a$'checkin_confirmado_em',   t.checkin_confirmado_em,$a$,
     $b$'checkin_confirmado_em',   t.checkin_confirmado_em,
    'checkin_confirmado_por',  privado.quem_confirmou_o_checkin(t.id, t.checkin_confirmado_em),$b$),
    ('public.painel_estabelecimento',
     $a$'checkin_confirmado_em', t.checkin_confirmado_em,$a$,
     $b$'checkin_confirmado_em', t.checkin_confirmado_em,
                        'checkin_confirmado_por', privado.quem_confirmou_o_checkin(t.id, t.checkin_confirmado_em),$b$),
    -- Vale para os três caminhos que recalculam: o comando, os gatilhos e o fechamento em lote.
    ('privado.recalcular_comparecimento',
     $a$select count(*) into v_verificados$a$,
     $b$-- O profissional fica preso antes da contagem: quem chega depois espera e conta já com o que o outro gravou.
  perform 1 from public.profissional p where p.id = prof for no key update;

  select count(*) into v_verificados$b$),
    ('privado.anular_falta',
     $a$if v_pos.estado <> 'cancelada' then$a$,
     $b$perform privado.exigir_sem_relacao_com_a_vaga(v_pos.vaga_id, v_operador);

  if v_pos.estado <> 'cancelada' then$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regproc::oid);
    continue when position(r.depois in v_def) > 0;
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'confirmar_presenca: o trecho esperado não está como se esperava em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $trechos$;
