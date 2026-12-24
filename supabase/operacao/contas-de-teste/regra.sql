-- Quem é conta de teste, por regra. Só leitura; devolve usuario_id e motivo.
-- Usada pelo conferir.sql e pelo scripts/gerar-painel.sql, para a regra ser uma só. Não marca nem muda conta.
-- Espera a variável "lista" do psql: as contas do time, separadas por ";" (ver LEIA-ME.md).
-- Conta de demonstração (usuario.demonstracao) já fica fora das métricas e não entra aqui.
--
-- 04/11/2026 e 17/12/2026 são datas de corte das contas internas; o motivo está no frila-docs. São fixas de
-- propósito: uma casa que chegue depois não é pega.
select c.usuario_id, min(c.motivo) as motivo
from (
  select u.id as usuario_id, '1 criada antes da data de corte' as motivo
    from public.usuario u
   where u.criado_em < timestamptz '2026-11-04 00:00-03'
  union all
  select v.publicado_por, '2 vaga ou casa antes da data de corte'
    from public.vaga v
   where v.publicado_em < timestamptz '2026-12-17 00:00-03'
  union all
  select m.usuario_id, '2 vaga ou casa antes da data de corte'
    from public.membro_estabelecimento m
   where m.criado_em < timestamptz '2026-12-17 00:00-03'
  union all
  select u.id, '3 na lista de contas do time'
    from public.usuario u
    join (
      select case when i ~ '^nome:'
                  then replace(btrim(substr(i, 6)), ' ', '%') || '%' end as nome,
             case when i ~ '^[^@]+@(gmail|googlemail)[.]com$'
                  then replace(split_part(split_part(i, '@', 1), '+', 1), '.', '') || '@gmail.com'
                  when i ~ '@' then i end as email
        from (select btrim(translate(lower(x), 'áàâãéêíóôõúç', 'aaaaeeiooouc')) as i
                from string_to_table(:'lista', ';') x) bruto
       where i <> '' and i <> 'nome:'
    ) l
      on translate(lower(u.nome), 'áàâãéêíóôõúç', 'aaaaeeiooouc') like l.nome
      or case when lower(u.email::text) ~ '@(gmail|googlemail)[.]com$'
              then replace(split_part(split_part(lower(u.email::text), '@', 1), '+', 1), '.', '') || '@gmail.com'
              else lower(u.email::text) end = l.email
  union all
  select u.id, '4 criada e excluída em até 15 minutos'
    from public.usuario u
   where u.anonimizado_em <= u.criado_em + interval '15 minutes'
) c
join public.usuario u on u.id = c.usuario_id
where not coalesce(u.demonstracao, false)
group by c.usuario_id
