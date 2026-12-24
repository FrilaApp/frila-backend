-- A falta de quem desistiu fica suspensa enquanto a equipe analisa a denúncia da própria pessoa sobre aquele turno.
--
-- Quem desiste a menos de 24 h do início leva falta (RN12), e ela pesa na taxa de comparecimento na hora. Quando a
-- desistência vem de assédio, discriminação ou risco à segurança, a pessoa não pode perder reputação antes de alguém
-- olhar o caso. A falta continua gravada em `posicao.falta`; o que muda é a conta.
--
-- A falta fica fora da conta quando tudo isto vale:
--   * foi a própria pessoa que desistiu, antes do início do turno: quem não apareceu, foi trocado por atraso ou saiu
--     depois do início continua com a falta;
--   * ela denunciou por `assedio`, `discriminacao` ou `risco_seguranca`, informando o turno;
--   * a denúncia foi feita antes da desistência ou até 24 h depois dela;
--   * a denúncia está aberta.
-- Vale a primeira denúncia assim de cada turno que ainda estava aberta na desistência ou veio depois dela. Encerrada essa,
-- outra sobre o mesmo turno não suspende de novo. A que a equipe encerrou antes da desistência não entra na conta.
-- Quando a equipe a encerra (`ocorrencia.resolvido_em`), a falta volta a contar; para tirá-la de vez, `anular_falta`.
--
-- Quem lê a conta: a própria pessoa e as outras casas leem sem a falta suspensa; quem é membro da casa daquele turno lê com ela,
-- como antes da denúncia, no perfil, no cartão e no painel. O formato das respostas não muda. A equipe vê quantas vezes cada pessoa usou
-- isto em privado.faltas_suspensas_por_pessoa().

select set_config('lock_timeout', '2s', true);

create index ocorrencia_denuncia_por_turno on public.ocorrencia (turno_id, autor_id) where tipo = 'denuncia' and turno_id is not null;

-- ── 1. A regra, num lugar só ───────────────────────────────────────────────────
-- A denúncia que vale para a falta de cada posição: uma linha por posição, ou nenhuma.
create function privado.denuncia_que_suspende_falta(p_posicao uuid)
returns table (ocorrencia_id uuid, criada_em timestamptz, resolvido_em timestamptz)
language sql stable security definer set search_path to '' as $$
  select d.id, d.criada_em, d.resolvido_em
    from public.posicao p
    join public.profissional pr on pr.id = p.profissional_id
    join public.turno t on t.posicao_id = p.id
    -- O servidor também grava cancelamento em nome da própria pessoa (não comparecimento e suspensão da conta): o motivo e a
    -- hora os separam da desistência.
    join lateral (select min(c.criada_em) as em from public.ocorrencia c
                   where c.posicao_id = p.id and c.tipo = 'cancelamento' and c.autor_id = pr.usuario_id
                     and c.motivo not in ('no_show_sem_checkin', 'suspensão de conta') and c.criada_em < p.inicio_em) desistencia
      on desistencia.em is not null
    join public.ocorrencia d
      on d.turno_id = t.id and d.autor_id = pr.usuario_id and d.tipo = 'denuncia'
     and d.motivo in ('assedio', 'discriminacao', 'risco_seguranca')
     and d.criada_em <= desistencia.em + interval '24 hours'
     and (d.resolvido_em is null or d.resolvido_em >= desistencia.em)
   where p.id = p_posicao
   order by d.criada_em, d.id
   limit 1
$$;

create function privado.falta_suspensa(p_posicao uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_que_suspende_falta(p_posicao) d where d.resolvido_em is null)
$$;
comment on function privado.falta_suspensa(uuid) is
  'A falta desta posição está fora da conta: a pessoa desistiu antes do início, denunciou por assédio, discriminação ou risco (até 24 h depois) e a equipe ainda não encerrou a denúncia.';

-- ── 2. As contas de falta ───────────────────────────────────────────────
do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select *
      from (values
        ('privado.recalcular_comparecimento(uuid)'::regprocedure,
         'where p.profissional_id = prof and p.falta;',
         'where p.profissional_id = prof and p.falta and not privado.falta_suspensa(p.id);'),
        ('privado.reconciliar_comparecimento()'::regprocedure,
         'count(*) filter (where pos.falta)',
         'count(*) filter (where pos.falta and not privado.falta_suspensa(pos.id))'),
        ('public.perfil_profissional_em_json(public.profissional)'::regprocedure,
         'where p.profissional_id = prof.id and p.falta)',
         'where p.profissional_id = prof.id and p.falta and not privado.falta_suspensa(p.id))')
      ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if (length(v_antes) - length(replace(v_antes, v_alvo.trecho, ''))) <> length(v_alvo.trecho) then
      raise exception '%: a conta de faltas não está como esperado', v_alvo.funcao;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

-- O que os outros leem (perfil público, cartão da busca, painel e turnos). `lidas` são as faltas suspensas que o leitor vê contadas:
-- as dos turnos de uma casa da qual ele é membro. Sem nenhuma, vale a taxa guardada.
create or replace function privado.reputacao_profissional(p_profissional uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object(
    'positivas',           p.aval_positivas,
    'total',               p.aval_total,
    'taxa_comparecimento', p.taxa_comparecimento,
    'turnos_realizados',   p.turnos_realizados,
    'turnos_considerados', p.turnos_realizados + f.contadas + f.lidas)
    || case when f.lidas = 0 then '{}'::jsonb
            else jsonb_build_object('taxa_comparecimento', round(p.turnos_realizados::numeric / (p.turnos_realizados + f.contadas + f.lidas), 3)) end
    from public.profissional p
   cross join lateral (
     select count(*) filter (where not s.suspensa)
            + coalesce((select h.faltas from privado.profissional_reputacao_expurgada h where h.profissional_id = p.id), 0) as contadas,
            count(*) filter (where s.suspensa and exists (
              select 1 from public.vaga g
                join public.membro_estabelecimento m on m.estabelecimento_id = g.estabelecimento_id
               where g.id = x.vaga_id and m.usuario_id = (select auth.uid()))) as lidas
       from public.posicao x
      cross join lateral (select privado.falta_suspensa(x.id) as suspensa) s
      where x.profissional_id = p.id and x.falta) f
   where p.id = p_profissional
$$;

-- ── 3. A taxa acompanha a denúncia ─────────────────────────────────────────────
create function privado.recalcular_pela_denuncia()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_prof uuid;
begin
  select p.profissional_id into v_prof
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
    join public.profissional pr on pr.id = p.profissional_id
   where t.id = new.turno_id and pr.usuario_id = new.autor_id and p.falta;
  if v_prof is not null then
    perform privado.recalcular_comparecimento(v_prof);
  end if;
  return null;
end $$;

create trigger ocorrencia_denuncia_recalcula_falta
  after insert or update of resolvido_em on public.ocorrencia
  for each row when (new.tipo = 'denuncia' and new.turno_id is not null)
  execute function privado.recalcular_pela_denuncia();

-- ── 4. O que a equipe vê ───────────────────────────────────────────────────────
create function privado.faltas_suspensas_por_pessoa()
returns table (usuario_id uuid, suspensas_agora bigint, ja_encerradas bigint, ultima_denuncia_em timestamptz)
language sql stable security definer set search_path to '' as $$
  select pr.usuario_id,
         count(*) filter (where d.resolvido_em is null and p.falta),
         count(*) filter (where d.resolvido_em is not null),
         max(d.criada_em)
    from public.posicao p
    join public.profissional pr on pr.id = p.profissional_id
   cross join lateral privado.denuncia_que_suspende_falta(p.id) d
   where p.falta or exists (select 1 from privado.anulacao_falta a where a.posicao_id = p.id)
   group by pr.usuario_id
   order by count(*) desc, max(d.criada_em) desc
$$;
comment on function privado.faltas_suspensas_por_pessoa() is
  'Para a Equipe Frila: quantas faltas cada pessoa tem suspensas agora por denúncia, quantas já passaram por isso e quando foi a última.';

revoke all on function
  privado.denuncia_que_suspende_falta(uuid), privado.falta_suspensa(uuid),
  privado.recalcular_pela_denuncia(), privado.faltas_suspensas_por_pessoa()
from public, anon, authenticated;

-- ── 5. Quem já está nesta situação ─────────────────────────────────────────────
select privado.recalcular_comparecimento(x.profissional_id)
  from (select distinct p.profissional_id from public.posicao p where p.falta and privado.falta_suspensa(p.id)) x;
