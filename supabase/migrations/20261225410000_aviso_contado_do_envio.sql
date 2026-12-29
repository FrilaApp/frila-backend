-- 20261225410000_aviso_contado_do_envio.sql
--
-- O alerta de apagamento do conteúdo retirado passa a contar como o da vaga escondida: a data é a do envio confirmado pela
-- função `enviar-email`, e o pedido se repete a cada dia até a confirmação. O código na fila leva o protocolo inteiro. A
-- confirmação vale para o que está a até 7 dias de vencer. A data que as retiradas traziam é a do pedido, e não a do envio:
-- ela sai do que a rotina ainda pede, e o alerta é pedido de novo.
--
-- Publique a função enviar-email junto. Volta: supabase/operacao/voltar-aviso-contado-do-envio.sql.

comment on column privado.conteudo_escondido.aviso_de_apagamento_em is
  'Quando o alerta de 7 dias saiu para a equipe. Nulo: ainda não saiu, e a rotina o pede de novo.';

-- A troca espera a rotina em andamento terminar e segura a seguinte até o fim. A rotina lê a guarda_menor antes de tudo, e é
-- por ela que se começa a travar. Sem as travas em 5 segundos, nada muda.
do $trava$
begin
  perform set_config('lock_timeout', '5s', true);
  lock table privado.guarda_menor, privado.conteudo_escondido in access exclusive mode;
exception when lock_not_available or deadlock_detected then
  raise exception 'aviso_contado_do_envio: há uma rotina em andamento; aplique de novo';
end $trava$;

-- A data gravada no pedido sai do que a rotina ainda pede: a retirada que não saiu e a reanálise com o que não voltou.
update privado.conteudo_escondido e set aviso_de_apagamento_em = null
 where e.aviso_de_apagamento_em is not null and e.decisao = 'retirar'
   and (e.devolvido_em is null and e.apagado_em is null
          and (privado.retirada_urgente(e.id) or e.conteudo <> 'foto_perfil' or privado.original_existe(e.id))
        or e.devolvido_em is not null and (e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome'));

-- A confirmação do envio vale para a vaga inteira, o texto escondido à mão e o conteúdo retirado.
create or replace function privado.confirmar_aviso_de_apagamento(p_codigo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_ate timestamptz := privado.agora() + interval '7 days';
begin
  if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then
    return;
  end if;
  update privado.vaga_ocultada o set aviso_de_apagamento_em = privado.agora()
   where privado.vaga_avisada_em(o.vaga_id) is null and replace(o.ocorrencia_id::text, '-', '') = right(p_codigo, 32)
     and privado.vaga_escondida_vence_em(o.vaga_id) <= v_ate;
  update privado.texto_da_vaga_ocultado t set aviso_de_apagamento_em = privado.agora()
   where privado.texto_avisado_em(t.vaga_id) is null and replace(t.ocorrencia_id::text, '-', '') = right(p_codigo, 32)
     and privado.texto_escondido_vence_em(t.vaga_id) <= v_ate;
  -- O código do conteúdo retirado é o do protocolo da primeira denúncia; sem denúncia, o da própria retirada.
  update privado.conteudo_escondido e set aviso_de_apagamento_em = privado.agora()
   where e.aviso_de_apagamento_em is null and e.decisao = 'retirar'
     and privado.vence_o_original(e.decisao, e.decidido_em) <= v_ate
     and p_codigo = 'apagamento_em_7_dias_' || replace(coalesce(
           (select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
             where d.escondido_id = e.id order by o.criada_em, o.id limit 1), e.id)::text, '-', '');
end $$;

-- Uma ordem sobre uma denúncia trava as vagas dela.
create or replace function privado.vagas_do_alvo(p_alvo text, p_id uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(g.id), '{}') from public.vaga g
   where case p_alvo
           when 'vaga' then g.id = p_id
           when 'estabelecimento' then g.estabelecimento_id = p_id
           when 'conta' then g.publicado_por = p_id
           when 'chamada' then g.id = (select c.vaga_id from public.chamada c where c.id = p_id)
           when 'ocorrencia' then g.id in (select privado.vagas_da_denuncia(p_id)) or g.id = (select p.vaga_id from public.ocorrencia o
                                          join public.posicao p on p.id = coalesce(o.posicao_id, (select tu.posicao_id from public.turno tu where tu.id = o.turno_id))
                                         where o.id = p_id)
         end
$$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  -- Os dois laços da rotina, o da retirada e o da reanálise, pedem o alerta e não gravam a data.
  for r in select * from (values
    ('privado.vaga_escondida_presa(uuid)', 1,
     $a$or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)$a$,
     $b$or exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'texto_vaga' and (e.referencia = p_vaga or p_vaga = any (privado.vagas_listadas(e.original)))
                    and privado.retirada_ainda_presa(e.id))
      or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)$b$),
    ('privado.texto_escondido_preso(uuid)', 1,
     $a$or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)$a$,
     $b$or exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'texto_vaga' and (e.referencia = p_vaga or p_vaga = any (privado.vagas_listadas(e.original)))
                    and privado.retirada_ainda_presa(e.id))
      or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)$b$),
    ('privado.vigiar_contestacoes()', 2,
     $a$'apagamento_em_7_dias_' || left(replace(coalesce(p.id, e.id)::text, '-', ''), 8) as codigo$a$,
     $b$'apagamento_em_7_dias_' || replace(coalesce(p.id, e.id)::text, '-', '') as codigo$b$),
    ('privado.vigiar_contestacoes()', 2,
     $a$    if privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1)) then
      update privado.conteudo_escondido e set aviso_de_apagamento_em = v_agora where e.id = v_c.id;
      v_total := v_total + 1;
    end if;
$a$,
     $b$    -- A data é a do envio, que a função de e-mail confirma: até lá o pedido se repete.
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em > v_agora - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
$b$),
    -- O pedido conta os 6 meses com a mesma função da confirmação.
    ('privado.vigiar_contestacoes()', 1,
     $a$and e.decidido_em <= v_agora - interval '6 months' + interval '7 days'$a$,
     $b$and privado.vence_o_original(e.decisao, e.decidido_em) <= v_agora + interval '7 days'$b$)
  ) x (funcao, vezes, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> r.vezes * length(r.antes) then
      raise exception 'aviso_contado_do_envio: trecho esperado não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
