-- Só números: bloqueios que hoje têm turno confirmado pela frente (entre a conta do profissional e alguém da casa, nos dois
-- sentidos). Só lê, e roda antes e depois de qualquer migração desta frente.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/contar-bloqueios-com-turno.sql
with par as (
  select distinct po.id as posicao_id, v.estabelecimento_id, po.profissional_id,
         b.autor_id = pr.usuario_id as profissional_bloqueou
    from public.posicao po
    join public.vaga v on v.id = po.vaga_id
    join public.profissional pr on pr.id = po.profissional_id
    join public.membro_estabelecimento m on m.estabelecimento_id = v.estabelecimento_id
    join public.bloqueio b on (b.autor_id = pr.usuario_id and b.bloqueado_id = m.usuario_id)
                           or (b.autor_id = m.usuario_id and b.bloqueado_id = pr.usuario_id)
   where po.estado = 'confirmada' and po.fim_em > privado.agora()
)
select count(distinct posicao_id)                                            as turnos,
       count(distinct (estabelecimento_id, profissional_id))                 as pares,
       count(distinct posicao_id) filter (where profissional_bloqueou)       as turnos_bloqueados_pelo_profissional,
       count(distinct posicao_id) filter (where not profissional_bloqueou)   as turnos_bloqueados_pela_casa
  from par;
