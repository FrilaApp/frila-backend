#!/usr/bin/env python3
"""Gera aplicar.sql, conferir.sql e voltar.sql do pacote de 23/12/2026 (as 18 migrações só da develop).

Lê só o git: o que o real tem vem de `origin/main`, o que entra vem de `origin/develop`. Não usa banco nem rede.
Os .sql não têm comando do psql (\\set etc.): rodam no editor SQL do painel e no psql (com -v ON_ERROR_STOP=1).

Uso: ./scripts/gerar-pacote-20261223.py [--conferir]   (--conferir falha se os arquivos diferirem do gerado)
"""
import hashlib
import pathlib
import re
import subprocess
import sys

REAL, NOVO = "origin/main", "origin/develop"
PASTA = pathlib.Path("supabase/operacao/pacote-20261223")
PACOTE_EM = "pacote de 23/12/2026"
# A 20261220180000 pode ir antes, sozinha (pasta própria). O pacote das 18 aceita o real com ou sem ela.
SOZINHA, SOZINHA_EM = "20261220180000", "pacote da 20261220180000, sozinha"
PASTA_SOZINHA = pathlib.Path("supabase/operacao/pacote-20261220180000")


def git(*a):
    return subprocess.check_output(["git", *a], text=True)


def arquivos(ref):
    return sorted(git("ls-tree", "--name-only", ref, "supabase/migrations/").split())


def texto(ref, f):
    return git("show", f"{ref}:{f}")


real = arquivos(REAL)
novo = arquivos(NOVO)
pacote = sorted(set(novo) - set(real))
assert not set(real) - set(novo), "o real tem migração que a develop não tem"
assert len(pacote) == 18, f"esperava 18 migrações, há {len(pacote)}"
for f in real:
    assert texto(REAL, f) == texto(NOVO, f), f"{f} mudou depois de aplicada"

versao = lambda f: f.rsplit("/", 1)[1].split("_", 1)[0]
nome = lambda f: f.rsplit("/", 1)[1].split("_", 1)[1][:-4]
versoes = ",".join(f"'{versao(f)}'" for f in pacote)
TOPO_REAL, N_REAL = max(versao(f) for f in real), len(real)
TOPO_PACOTE, N_PACOTE = max(max(versao(f) for f in pacote), TOPO_REAL), N_REAL + len(pacote)

CRIA = re.compile(r"^create\s+(?:or\s+replace\s+)?function\s+((?:public|privado)\.\w+)\s*\(", re.M | re.I)


def funcoes(s):
    """(nome, instrução inteira, corpo exato que o Postgres guarda em prosrc)"""
    for m in CRIA.finditer(s):
        t = s[m.start():]
        q = re.search(r"\bas\s+(\$\w*\$)", t, re.I)
        ini = q.end()
        fim = t.index(q.group(1), ini)
        depois = fim + len(q.group(1))
        # O último comando de um arquivo pode vir sem ';' (ex.: dump de função).
        resto = re.match(r"[^;]*;", t[depois:])
        inteira = t[:depois] + (resto.group(0) if resto else ";")
        yield m.group(1).lower(), inteira, t[ini:fim]


def estado(ref):
    """Última definição e último comentário de cada função, na ordem dos nomes (a do `db reset`)."""
    defs, coments = {}, {}
    for f in arquivos(ref):
        s = texto(ref, f)
        for n, inteira, corpo in funcoes(s):
            defs[n] = (inteira, corpo)
        for m in re.finditer(r"^comment on function\s+((?:public|privado)\.\w+)\s*\([^)]*\)\s+is\s+(?:'(?:[^']|'')*'\s*)+;",
                             s, re.M | re.I):
            coments[m.group(1).lower()] = m.group(0)
    return defs, coments


defs_real, coment_real = estado(REAL)
defs_novo, _ = estado(NOVO)
tocadas = sorted({n for f in pacote for n, _, _ in funcoes(texto(NOVO, f))})
trocadas = [n for n in tocadas if n in defs_real]
novas = [n for n in tocadas if n not in defs_real]
md5 = lambda s: hashlib.md5(s.encode()).hexdigest()


def md5_no_banco(n):
    esquema, f = n.split(".")
    return (f"(select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc\n"
            f"      where pronamespace = '{esquema}'::regnamespace and proname = '{f}')")


def exigir_funcoes(defs, lista, ausentes=()):
    sai = ""
    for n in lista:
        sai += (f"  if {md5_no_banco(n)} <> '{md5(defs[n][1])}' then\n"
                f"    raise exception 'recusado: o corpo de {n} não é o esperado';\n  end if;\n")
    for n in ausentes:
        sai += (f"  if {md5_no_banco(n)} <> 'ausente' then\n"
                f"    raise exception 'recusado: {n} já existe';\n  end if;\n")
    return sai


def exigir_historico(topo, total, do_pacote):
    return (f"  if (select max(version) from supabase_migrations.schema_migrations) <> '{topo}'\n"
            f"     or (select count(*) from supabase_migrations.schema_migrations) <> {total}\n"
            f"     or (select count(*) from supabase_migrations.schema_migrations where version in ({versoes})) <> {do_pacote} then\n"
            f"    raise exception 'recusado: o histórico não está como esperado (topo {topo}, {total} versões, {do_pacote} do pacote)';\n"
            "  end if;\n")


CABECA = """begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261223060000);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
"""


FUNCAO_SOZINHA = "privado.excluir_conta"
arq_sozinha = next(f for f in pacote if versao(f) == SOZINHA)
corpos_sozinha = {n: (i, c) for n, i, c in funcoes(texto(NOVO, arq_sozinha))}
assert list(corpos_sozinha) == [FUNCAO_SOZINHA]
comentario_sozinha = re.search(r"^comment on function\s+privado\.excluir_conta\s*\([^)]*\)\s+is\s+(?:'(?:[^']|'')*'\s*)+;",
                               texto(NOVO, arq_sozinha), re.M | re.I).group(0)
MARCA_SOZINHA = (f"exists (select 1 from supabase_migrations.schema_migrations where version = '{SOZINHA}'\n"
                 f"                 and statements = array['aplicada pelo {SOZINHA_EM}'])")


def exigir_antes_das_18():
    """O real como na main, com ou sem a 20261220180000 aplicada à parte."""
    outras = [n for n in trocadas if n != FUNCAO_SOZINHA]
    s = (f"  if {MARCA_SOZINHA} then\n"
         f"    if (select count(*) from supabase_migrations.schema_migrations) <> {N_REAL + 1}\n"
         f"       or (select count(*) from supabase_migrations.schema_migrations where version in ({versoes})) <> 1\n"
         f"       or {md5_no_banco(FUNCAO_SOZINHA)} <> '{md5(corpos_sozinha[FUNCAO_SOZINHA][1])}' then\n"
         f"      raise exception 'recusado: a {SOZINHA} está no histórico, mas o resto não confere';\n"
         "    end if;\n  else\n")
    s += exigir_historico(TOPO_REAL, N_REAL, 0) + exigir_funcoes(defs_real, [FUNCAO_SOZINHA])
    s += "  end if;\n" + exigir_funcoes(defs_real, outras, novas)
    return s


def aplicar():
    s = ("-- APLICAR o pacote de 23/12/2026 no real: uma transação só. Gerado por scripts/gerar-pacote-20261223.py;\n"
         "-- não edite à mão. Leia ROTEIRO.md antes. Recusa, sem escrever nada, se o banco não for o da `main`.\n"
         "-- MARCA casas CPF sem ninguém: 15 dias depois a rotina diária as anonimiza SEM VOLTA.\n")
    s += CABECA + "do $guarda$ begin\n" + exigir_antes_das_18() + "end $guarda$;\n"
    for f in pacote:
        s += f"\n-- ═══ {f} (byte a byte) ═══\n" + texto(NOVO, f).rstrip("\n") + "\n"
    s += "\n-- ═══ histórico ═══\ninsert into supabase_migrations.schema_migrations (version, name, statements) values\n"
    s += ",\n".join(f"  ('{versao(f)}', '{nome(f)}', array['aplicada pelo {PACOTE_EM}'])" for f in pacote) + "\non conflict (version) do nothing;\n"
    s += "\n-- Conferência dentro da transação: se algo não ficou como no ensaio, nada entra.\ndo $confere$ begin\n"
    s += exigir_historico(TOPO_PACOTE, N_PACOTE, len(pacote)) + exigir_funcoes(defs_novo, tocadas)
    s += "end $confere$;\ncommit;\n"
    return s


def conferir():
    linhas = ",\n".join(
        f"    ('{n}', '{md5(defs_real[n][1]) if n in defs_real else 'ausente'}', '{md5(defs_novo[n][1])}')" for n in tocadas)
    return f"""-- CONFERIR antes e depois do pacote de 23/12/2026. Só leitura; contagens e hashes: nenhum dado de pessoa.
-- Gerado por scripts/gerar-pacote-20261223.py; não edite à mão. Uma consulta só, para o editor do painel mostrar tudo.
with f(nome, antes, depois) as (values
{linhas}
), atual as (
  -- Com a {SOZINHA} já aplicada à parte, o "antes" da excluir_conta é o corpo dela (a mesma regra do aplicar.sql).
  select f.nome,
         case when f.nome = '{FUNCAO_SOZINHA}' and {MARCA_SOZINHA}
              then '{md5(corpos_sozinha[FUNCAO_SOZINHA][1])}' else f.antes end as antes,
         f.depois,
         coalesce((select string_agg(md5(p.prosrc), ',' order by md5(p.prosrc)) from pg_proc p
                    where p.pronamespace = split_part(f.nome, '.', 1)::regnamespace
                      and p.proname = split_part(f.nome, '.', 2)), 'ausente') as agora
    from f
)
select 1 as ordem, 'historico' as o_que,
       max(version) || ' | ' || count(*) || ' | do pacote: ' || count(*) filter (where version in ({versoes})) as valor
  from supabase_migrations.schema_migrations
union all
select 2, 'funcoes', count(*) filter (where agora = antes) || ' antes, ' || count(*) filter (where agora = depois) || ' depois, '
       || count(*) filter (where agora not in (antes, depois)) || ' DIFERENTES' from atual
union all
select 3, 'funcao diferente', nome from atual where agora not in (antes, depois)
union all
select 4, 'casas sem ninguem (cpf | cnpj)',
       count(*) filter (where length(documento) = 11) || ' | ' || count(*) filter (where length(documento) = 14)
  from public.estabelecimento e
 where not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
union all
select 5, 'dependentes das casas cpf sem ninguem (vagas | turnos)',
       count(distinct v.id) || ' | ' || count(distinct t.id)
  from public.estabelecimento e
  join public.vaga v on v.estabelecimento_id = e.id
  left join public.posicao p on p.vaga_id = v.id
  left join public.turno t on t.posicao_id = p.id
 where e.documento ~ '^[0-9]{{11}}$'
   and not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
union all
select 5, 'fotos das casas cpf sem ninguem', count(*)::text from privado.midia m
  join public.estabelecimento e on e.id = m.estabelecimento_id
 where e.documento ~ '^[0-9]{{11}}$'
   and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = e.id)
union all
select 6, 'documento_pepper no vault', count(*)::text from vault.secrets where name = 'documento_pepper'
union all
select 7, 'jobs do cron (total | ativos)', count(*) || ' | ' || count(*) filter (where active) from cron.job
union all
select 8, 'contas e sessoes', (select count(*) from auth.users) || ' | ' || (select count(*) from auth.sessions)
union all
select 9, 'sessoes renovadas em 15 min', count(*)::text from auth.sessions
 where coalesce(updated_at, created_at) > now() - interval '15 minutes'
order by 1, 3;
"""


def voltar():
    s = ("-- VOLTAR o pacote de 23/12/2026. Uma transação só; só roda no estado que o aplicar.sql deixou.\n"
         "-- Gerado por scripts/gerar-pacote-20261223.py; não edite à mão.\n"
         "-- NÃO VOLTA: casa já anonimizada (o script recusa), convites expirados pela marcação, documentos de conta\n"
         "-- coletados depois do pacote (a tabela é apagada) e pedidos de exclusão já concluídos.\n")
    s += CABECA + "do $guarda$ begin\n" + exigir_historico(TOPO_PACOTE, N_PACOTE, len(pacote)) + exigir_funcoes(defs_novo, tocadas)
    s += """  if exists (select 1 from public.estabelecimento where anonimizado_em is not null) then
    raise exception 'recusado: já há casa anonimizada; a volta exigiria o backup (ver ROTEIRO.md)';
  end if;
  if exists (select 1 from public.estabelecimento where documento !~ '^([0-9]{11}|[0-9]{14})$') then
    raise exception 'recusado: já há CNPJ alfanumérico cadastrado; a restrição antiga não o aceita';
  end if;
  if exists (select 1 from privado.identificador_documento where origem = 'conta') then
    raise exception 'recusado: já há documento de conta coletado; apagar é decisão à parte';
  end if;
end $guarda$;

-- gatilhos e objetos novos
drop trigger documento_conta_sync_membro on public.membro_estabelecimento;
drop trigger documento_conta_sync_estabelecimento on public.estabelecimento;
drop trigger documento_conta_limpa_anonimizada on public.usuario;
drop function public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text);
"""
    for n in trocadas:
        if n in ("public.criar_conta", "privado.meus_dados"):
            continue
        inteira = defs_real[n][0]
        s += f"\n-- ═══ {n}: como na main ═══\n" + re.sub(r"^create\s+(or\s+replace\s+)?function", "create or replace function", inteira, flags=re.I) + "\n"
        if n in coment_real:
            s += coment_real[n] + "\n"
    s += ("\n-- ═══ privado.meus_dados: a 20261216153000 renomeou a da main e criou outra por cima ═══\n"
          "drop function privado.meus_dados(uuid);\n"
          "alter function privado.meus_dados_sem_documento(uuid) rename to meus_dados;\n")
    # Comentário que o pacote trocou numa função que ele não redefine.
    so_comentadas = sorted({m.lower() for f in pacote for m in re.findall(
        r"^comment on function\s+((?:public|privado)\.\w+)", texto(NOVO, f), re.M | re.I)} - set(tocadas))
    for n in so_comentadas:
        if n in coment_real:
            s += f"\n-- ═══ {n}: comentário como na main ═══\n" + coment_real[n] + "\n"
    s += "\n-- ═══ public.criar_conta: a de seis argumentos, como na main ═══\n" + defs_real["public.criar_conta"][0] + "\n"
    s += coment_real["public.criar_conta"] + "\n"
    s += """revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) from public, anon;
grant  execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) to authenticated;

-- funções que não existiam
do $novas$
declare r record;
begin
  for r in select p.oid::regprocedure as assinatura from pg_proc p
            where (p.pronamespace::regnamespace::text || '.' || p.proname) in ("""
    s += ", ".join(f"'{n}'" for n in novas)
    s += """)
  loop
    execute 'drop function ' || r.assinatura;
  end loop;
end $novas$;

drop table privado.identificador_documento;
drop table privado.documento_reindexamento;
delete from privado.recurso_versao_minima where recurso = 'documento_profissional_obrigatorio';
delete from privado.recurso where chave = 'documento_profissional_obrigatorio';
alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso
  check (recurso in ('foto_de_perfil', 'chamada_direta', 'perfil_rico', 'checkin_por_codigo', 'busca_profissionais'));
alter table privado.config_auth drop column cooldown_reenvio_otp_segundos;
alter table public.estabelecimento drop constraint estabelecimento_anonimizacao_coerente;
drop index public.idx_estabelecimento_pf_sem_membros;
alter table public.estabelecimento drop column sem_membros_em, drop column anonimizado_em;
alter table public.estabelecimento alter column documento set not null, alter column ponto set not null;
alter table public.estabelecimento drop constraint estabelecimento_documento_check;
alter table public.estabelecimento add constraint estabelecimento_documento_check
  check (documento ~ '^([0-9]{11}|[0-9]{14})$');
"""
    s += ("\n-- Se a 20261220180000 foi aplicada à parte, antes, ela fica.\n"
          f"do $sozinha$ begin\n  if {MARCA_SOZINHA} then\n    execute $corpo$\n{corpos_sozinha[FUNCAO_SOZINHA][0]}\n$corpo$;\n    execute $comentario$\n{comentario_sozinha}\n$comentario$;\n"
          "  end if;\nend $sozinha$;\n")
    s += (f"\ndelete from supabase_migrations.schema_migrations where version in ({versoes})\n"
          f"   and statements = array['aplicada pelo {PACOTE_EM}'];\ndo $confere$ begin\n")
    s += exigir_antes_das_18() + "end $confere$;\ncommit;\n"
    return s


def sozinha():
    n = FUNCAO_SOZINHA
    antes, depois = md5(defs_real[n][1]), md5(corpos_sozinha[n][1])
    cab = "-- Gerado por scripts/gerar-pacote-20261223.py; não edite à mão. Só a 20261220180000 (privado.excluir_conta).\n"
    ap = ("-- APLICAR. Recusa, sem escrever, se o real não tiver a excluir_conta da main.\n" + cab + CABECA
          + "do $guarda$ begin\n" + exigir_historico(TOPO_REAL, N_REAL, 0) + exigir_funcoes(defs_real, [n])
          + "end $guarda$;\n\n" + texto(NOVO, arq_sozinha).rstrip("\n")
          + "\n\ninsert into supabase_migrations.schema_migrations (version, name, statements) values\n"
          + f"  ('{SOZINHA}', '{nome(arq_sozinha)}', array['aplicada pelo {SOZINHA_EM}']);\n"
          + "do $confere$ begin\n" + exigir_funcoes(corpos_sozinha, [n]) + "end $confere$;\ncommit;\n")
    co = ("-- CONFERIR antes e depois. Só leitura.\n" + cab
          + f"""select 'excluir_conta' as o_que,
       case {md5_no_banco(n)}
         when '{antes}' then 'a da main'
         when '{depois}' then 'a da {SOZINHA}'
         else 'OUTRA: pare' end as valor
union all
select 'historico', max(version) || ' | ' || count(*) || ' | a {SOZINHA}: ' || count(*) filter (where version = '{SOZINHA}')
  from supabase_migrations.schema_migrations
union all
select 'pedidos de exclusao (pendentes | concluidos)',
       count(*) filter (where estado = 'pendente') || ' | ' || count(*) filter (where estado = 'concluido')
  from public.pedido_de_exclusao;
""")
    vo = ("-- VOLTAR para a excluir_conta da main (bloco da 20261117010000). Só se o pacote das 18 não tiver entrado.\n"
          "-- Não desfaz pedido de exclusão já concluído.\n" + cab + CABECA
          + "do $guarda$ begin\n" + exigir_historico(SOZINHA, N_REAL + 1, 1) + exigir_funcoes(corpos_sozinha, [n])
          + "end $guarda$;\n\n"
          + re.sub(r"^create\s+(or\s+replace\s+)?function", "create or replace function", defs_real[n][0], flags=re.I)
          + "\n" + coment_real.get(n, "") + "\n"
          + f"delete from supabase_migrations.schema_migrations where version = '{SOZINHA}';\n"
          + "do $confere$ begin\n" + exigir_historico(TOPO_REAL, N_REAL, 0) + exigir_funcoes(defs_real, [n])
          + "end $confere$;\ncommit;\n")
    return {"aplicar.sql": ap, "conferir.sql": co, "voltar.sql": vo}


gerados = {PASTA / "aplicar.sql": aplicar(), PASTA / "conferir.sql": conferir(), PASTA / "voltar.sql": voltar(),
           **{PASTA_SOZINHA / k: v for k, v in sozinha().items()}}
PASTA.mkdir(parents=True, exist_ok=True)
PASTA_SOZINHA.mkdir(parents=True, exist_ok=True)
if "--conferir" in sys.argv:
    difere = [str(n) for n, c in gerados.items() if not n.exists() or n.read_text() != c]
    sys.exit(f"diferem do gerado: {difere}" if difere else 0)
for n, c in gerados.items():
    n.write_text(c)
print(f"real: {N_REAL} migrações, topo {TOPO_REAL}; depois: {N_PACOTE}, topo {TOPO_PACOTE}")
print(f"funções trocadas ({len(trocadas)}):", *trocadas)
print(f"funções novas ({len(novas)}):", *novas)
