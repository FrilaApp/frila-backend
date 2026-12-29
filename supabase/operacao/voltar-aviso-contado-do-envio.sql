-- Volta da 20261225410000. Devolve a data do alerta ao momento do pedido. O que já tem data fica. Recusa enquanto houver
-- retirada a até 8 dias de vencer esperando a confirmação do envio.
-- Vem antes da volta da 20261225405000.
begin;

-- A mesma trava da ida: espera a rotina em andamento terminar e segura a seguinte.
do $trava$
begin
  perform set_config('lock_timeout', '5s', true);
  lock table privado.guarda_menor, privado.conteudo_escondido in access exclusive mode;
exception when lock_not_available or deadlock_detected then
  raise exception 'volta não aplicada: há uma rotina em andamento; tente de novo';
end $trava$;

-- Conferido com as travas presas e pela hora do relógio. Um dia de folga sobre os 7.
do $espera$
begin
  if exists (select 1 from privado.conteudo_escondido e
              where e.decisao = 'retirar' and e.aviso_de_apagamento_em is null
                and privado.vence_o_original(e.decisao, e.decidido_em) <= clock_timestamp() + interval '8 days'
                and (e.devolvido_em is null and not privado.conteudo_ja_apagado(e.id)
                     or e.devolvido_em is not null and (e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome'))) then
    raise exception 'volta não aplicada: há retirada a até 8 dias de vencer esperando a confirmação do envio do alerta';
  end if;
end $espera$;

comment on column privado.conteudo_escondido.aviso_de_apagamento_em is null;

create or replace function privado.confirmar_aviso_de_apagamento(p_codigo text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then
    return;
  end if;
  update privado.vaga_ocultada o set aviso_de_apagamento_em = privado.agora()
   where privado.vaga_avisada_em(o.vaga_id) is null and replace(o.ocorrencia_id::text, '-', '') = right(p_codigo, 32);
  update privado.texto_da_vaga_ocultado t set aviso_de_apagamento_em = privado.agora()
   where privado.texto_avisado_em(t.vaga_id) is null and replace(t.ocorrencia_id::text, '-', '') = right(p_codigo, 32);
end $$;

create or replace function privado.vagas_do_alvo(p_alvo text, p_id uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(g.id), '{}') from public.vaga g
   where case p_alvo
           when 'vaga' then g.id = p_id
           when 'estabelecimento' then g.estabelecimento_id = p_id
           when 'conta' then g.publicado_por = p_id
           when 'chamada' then g.id = (select c.vaga_id from public.chamada c where c.id = p_id)
           when 'ocorrencia' then g.id = (select p.vaga_id from public.ocorrencia o
                                          join public.posicao p on p.id = coalesce(o.posicao_id, (select tu.posicao_id from public.turno tu where tu.id = o.turno_id))
                                         where o.id = p_id)
         end
$$;

do $volta$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.vaga_escondida_presa(uuid)', 1,
     $a$or exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'texto_vaga' and (e.referencia = p_vaga or p_vaga = any (privado.vagas_listadas(e.original)))
                    and privado.retirada_ainda_presa(e.id))
      or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)$a$,
     $b$or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)$b$),
    ('privado.texto_escondido_preso(uuid)', 1,
     $a$or exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'texto_vaga' and (e.referencia = p_vaga or p_vaga = any (privado.vagas_listadas(e.original)))
                    and privado.retirada_ainda_presa(e.id))
      or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)$a$,
     $b$or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)$b$),
    ('privado.vigiar_contestacoes()', 2,
     $a$'apagamento_em_7_dias_' || replace(coalesce(p.id, e.id)::text, '-', '') as codigo$a$,
     $b$'apagamento_em_7_dias_' || left(replace(coalesce(p.id, e.id)::text, '-', ''), 8) as codigo$b$),
    ('privado.vigiar_contestacoes()', 2,
     $a$    -- A data é a do envio, que a função de e-mail confirma: até lá o pedido se repete.
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em > v_agora - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
$a$,
     $b$    if privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1)) then
      update privado.conteudo_escondido e set aviso_de_apagamento_em = v_agora where e.id = v_c.id;
      v_total := v_total + 1;
    end if;
$b$),
    ('privado.vigiar_contestacoes()', 1,
     $a$and privado.vence_o_original(e.decisao, e.decidido_em) <= v_agora + interval '7 days'
       and (privado.retirada_urgente(e.id)$a$,
     $b$and e.decidido_em <= v_agora - interval '6 months' + interval '7 days'
       and (privado.retirada_urgente(e.id)$b$)
  ) x (funcao, vezes, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> r.vezes * length(r.antes) then
      raise exception 'volta do aviso_contado_do_envio: trecho esperado não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $volta$;

commit;
