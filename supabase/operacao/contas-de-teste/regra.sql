-- Quem é conta de teste, por regra. Só leitura; devolve usuario_id e motivo.
-- Usada pelo conferir.sql, pelo aplicar.sql e pelo scripts/gerar-painel.sql, para a regra ser uma só.
-- Espera a variável "lista" do psql: as contas do time, separadas por ";" (ver ROTEIRO.md).
-- Conta de demonstração (usuario.demonstracao) já fica fora das métricas e não entra aqui.
--
-- As datas são fixas de propósito: o que valia até elas não pode pegar uma casa de verdade que chegue depois.
--   04/11/2026: antes disso o app não estava na loja nem a web no ar.
--   17/12/2026: até 16/12, todas as vagas, casas e turnos eram do time ou de teste (frila-docs, produto/frila.md).
select c.usuario_id, min(c.motivo) as motivo
from (
  select u.id as usuario_id, '1 criada antes de o app estar na loja' as motivo
    from public.usuario u
   where u.criado_em < timestamptz '2026-11-04 00:00-03'
  union all
  select v.publicado_por, '2 casa ou vaga até 16/12/2026'
    from public.vaga v
   where v.publicado_em < timestamptz '2026-12-17 00:00-03'
  union all
  select m.usuario_id, '2 casa ou vaga até 16/12/2026'
    from public.membro_estabelecimento m
   where m.criado_em < timestamptz '2026-12-17 00:00-03'
  union all
  select pr.usuario_id, '3 candidatura ou turno nessas vagas'
    from public.vaga v
    join public.posicao p on p.vaga_id = v.id
    left join public.candidatura ca on ca.posicao_id = p.id
    join public.profissional pr on pr.id in (p.profissional_id, ca.profissional_id)
   where v.publicado_em < timestamptz '2026-12-17 00:00-03'
  union all
  select u.id, '4 na lista de contas do time'
    from public.usuario u
    join (
      select case when i ~ '^nome:'
                  then replace(btrim(substr(i, 6)), ' ', '%') || '%' end as nome,
             case when i ~ '^[^@]+@(gmail|googlemail)[.]com$'
                  then replace(split_part(split_part(i, '@', 1), '+', 1), '.', '') || '@gmail.com'
                  when i ~ '@' then i end as email
        from (select btrim(translate(lower(x), 'áàâãéêíóôõúç', 'aaaaeeiooouc')) as i
                from string_to_table(:'lista', ';') x) bruto
       where i <> ''
    ) l
      on translate(lower(u.nome), 'áàâãéêíóôõúç', 'aaaaeeiooouc') like l.nome
      or case when lower(u.email::text) ~ '@(gmail|googlemail)[.]com$'
              then replace(split_part(split_part(lower(u.email::text), '@', 1), '+', 1), '.', '') || '@gmail.com'
              else lower(u.email::text) end = l.email
  union all
  select u.id, '5 criada e excluída em até 15 minutos'
    from public.usuario u
   where u.anonimizado_em <= u.criado_em + interval '15 minutes'
) c
join public.usuario u on u.id = c.usuario_id
where not coalesce(u.demonstracao, false)
group by c.usuario_id
