-- CONFERIR antes e depois do pacote de 19/12/2026. Só leitura e só contagens, nomes e hashes: nenhum dado de pessoa.
-- Gerado por scripts/ensaio-pacote-real.sh --gerar; não edite à mão.
\set ON_ERROR_STOP on
begin transaction read only;
set local statement_timeout = '30s';
select 'historico', max(version), count(*), count(*) filter (where version in ('20261127080000','20261127090000','20261127130000','20261219192500','20261219234000')) as do_pacote
  from supabase_migrations.schema_migrations;
select 'funcao', f.nome,
       case when p.oid is null then 'ausente' when md5(p.prosrc) = f.antes then 'antes' when md5(p.prosrc) = f.depois then 'depois' else 'DIFERENTE' end,
       md5(p.prosrc), p.prosecdef, array_to_string(p.proconfig, ','),
       (select string_agg(a::text, ' ' order by a::text) from unnest(p.proacl) a)
  from (values
    ('privado.perfil_com_servicos(public.profissional)', '010630e7cd5f17f4e65e2a58e0a24b21', 'e81b0d95af76416f555477879b27f94e'),
    ('public.detalhe_chamada(uuid)', '87182fc3e11588c8a09d7e18854076ed', '45087275d75aa7d8d11bcd8867af4c06'),
    ('public.sair_da_equipe(uuid)', '62e24e7458eaf7ae32ec686f13b3d763', '442c42846555f8340ba5b2cb9de5dd89'),
    ('public.minhas_chamadas(text,text,integer)', 'efa5a78ae498632d0095df10a8b3e009', 'a2207bed97e0fd599c2a013d5d3bf6aa'),
    ('privado.apagar_registros_de_aparelho_vencidos(integer)', '-', '83bf519452bb17cbb11f3ab1048f2b4d')
  ) f(nome, antes, depois)
  left join pg_proc p on p.oid = to_regprocedure(f.nome)
 order by f.nome;
select 'job', count(*) as agendados, count(*) filter (where jobname = 'apagar_registros_de_aparelho_vencidos' and active) as limpeza_aparelhos from cron.job;
-- Contagens: o pacote não apaga nem altera linha; a limpeza só roda no horário dela (05:53 UTC).
select 'aparelhos', count(*) as total,
       count(*) filter (where least(expira_em, revogado_em) <= privado.agora() - interval '30 days') as vencidos_ha_30_dias,
       count(*) filter (where least(expira_em, revogado_em) <= privado.agora() - interval '30 days'
                          and exists (select 1 from privado.sessoes_verificadas sv join auth.sessions s on s.id = sv.session_id
                                       where sv.dispositivo_id = d.id)) as desses_com_sessao_viva
  from privado.dispositivos_confiaveis d;
select 'pedidos', count(*) as total,
       count(*) filter (where least(expira_em, usado_em) <= privado.agora() - interval '30 days') as vencidos_ha_30_dias
  from privado.desafios_dispositivo;
select 'intocados', (select count(*) from auth.users) as contas, (select count(*) from auth.sessions) as sessoes,
       (select count(*) from privado.sessoes_verificadas) as marcas, (select count(*) from public.usuario) as usuarios;
rollback;
