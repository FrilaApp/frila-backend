-- Volta de 20261225435000_confirmar_presenca.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Roda antes da volta da 20261225429000. Sem nenhuma confirmação gravada, desfaz tudo. Com alguma, tira só o comando e a
-- conferência da anulação de falta: o registro, a classe, o prazo, a trava do recálculo e o `checkin_confirmado_por` ficam, para o que já foi
-- confirmado continuar saindo no prazo e aparecendo como confirmação da equipe. As presenças confirmadas ficam.
-- Depois, apague a linha da migração em supabase_migrations.schema_migrations.
set local lock_timeout = '5s';

do $volta$
declare
  r        record;
  v_def    text;
  v_guarda boolean;
begin
  if to_regprocedure('privado.exigir_sem_relacao_com_a_vaga(uuid,uuid)') is null then
    raise exception 'voltar confirmar presença: a volta da 20261225429000 já rodou, e ela vem depois desta. Pare e chame quem cuida do banco.';
  end if;
  lock table public.ocorrencia in share row exclusive mode;
  v_guarda := exists (select 1 from privado.presenca_confirmada_pela_equipe)
           or exists (select 1 from public.ocorrencia o
                       where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'presenca_confirmada');

  for r in select * from (values
    ('privado.ato_da_equipe',
     $b$then 'denuncia_encerrada'
           when p_motivo like 'Confirmação de presença pela Equipe Frila:%' or p_resultado like 'Presença confirmada pela Equipe Frila%' then 'presenca_confirmada'$b$,
     $a$then 'denuncia_encerrada'$a$),
    ('privado.prazo_da_ocorrencia',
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
  end case;$b$,
     $a$
    else
      espera := 'sem_classe';
  end case;$a$),
    ('privado.turno_em_json',
     $b$'checkin_confirmado_em',   t.checkin_confirmado_em,
    'checkin_confirmado_por',  privado.quem_confirmou_o_checkin(t.id, t.checkin_confirmado_em),$b$,
     $a$'checkin_confirmado_em',   t.checkin_confirmado_em,$a$),
    ('public.painel_estabelecimento',
     $b$'checkin_confirmado_em', t.checkin_confirmado_em,
                        'checkin_confirmado_por', privado.quem_confirmou_o_checkin(t.id, t.checkin_confirmado_em),$b$,
     $a$'checkin_confirmado_em', t.checkin_confirmado_em,$a$),
    ('privado.recalcular_comparecimento',
     $b$-- O profissional fica preso antes da contagem: quem chega depois espera e conta já com o que o outro gravou.
  perform 1 from public.profissional p where p.id = prof for no key update;

  select count(*) into v_verificados$b$,
     $a$select count(*) into v_verificados$a$),
    ('privado.anular_falta',
     $b$perform privado.exigir_sem_relacao_com_a_vaga(v_pos.vaga_id, v_operador);

  if v_pos.estado <> 'cancelada' then$b$,
     $a$if v_pos.estado <> 'cancelada' then$a$)
  ) x (funcao, antes, depois) loop
    continue when v_guarda and r.funcao <> 'privado.anular_falta';
    v_def := pg_get_functiondef(r.funcao::regproc::oid);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'confirmar_presenca: o trecho esperado não está como se esperava em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;

  if v_guarda then
    raise notice 'Há presença confirmada: o registro, a classe, o prazo e o checkin_confirmado_por ficaram.';
  else
    drop function privado.quem_confirmou_o_checkin(uuid, timestamptz);
    drop table privado.presenca_confirmada_pela_equipe;
  end if;
end $volta$;

drop function privado.operacao_confirmar_presenca(uuid, text, uuid);
