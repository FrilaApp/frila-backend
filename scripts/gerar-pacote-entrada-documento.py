#!/usr/bin/env python3
"""Gera os .sql do pacote da entrada com CPF ou CNPJ.

Adaptado de scripts/gerar-pacote-20261223.py (João Paulo, #773), de onde vêm o método e boa parte da volta.
Lê só o git: não usa banco nem rede. O que o real tem = `origin/main` mais as migrações aplicadas por pacote que
ainda não têm espelho na `main` (JA_NO_REAL). O que entra vem de `origin/develop`, byte a byte.

A guarda não olha o topo nem o total do histórico, porque outros pacotes entram antes: confere o corpo de cada função
que vai trocar, a ausência das novas e que as migrações do pacote ainda não estão lá. Corpo diferente = recusa; aí se
gera de novo, com a `main` em dia, e se repete o ensaio.

Uso: ./scripts/gerar-pacote-entrada-documento.py [--conferir]   (--conferir falha se os arquivos diferirem do gerado)
"""
import hashlib
import pathlib
import re
import subprocess
import sys

REAL, NOVO = "origin/main", "origin/develop"
JA_NO_REAL = ["20261220180000"]
PASTA = pathlib.Path("supabase/operacao/pacote-entrada-com-documento")
MARCA = "aplicada pelo pacote da entrada com documento"
ENTRAM = ["20261127041000", "20261127051000", "20261216120000", "20261216153000", "20261216170000", "20261224280000"]
# O apagamento da casa com CPF (outro trabalho) troca uma função deste pacote: com ele no banco, a volta recusa.
APAGAMENTO = ["20261223050000", "20261223060000"]


def git(*a):
    return subprocess.check_output(["git", *a], text=True)


def arquivos(ref):
    return sorted(git("ls-tree", "--name-only", ref, "supabase/migrations/").split())


versao = lambda f: f.rsplit("/", 1)[1].split("_", 1)[0]
nome = lambda f: f.rsplit("/", 1)[1].split("_", 1)[1][:-4]
md5 = lambda s: hashlib.md5(s.encode()).hexdigest()
na_main, na_develop = arquivos(REAL), arquivos(NOVO)
por_versao = {versao(f): f for f in na_develop}
texto = {v: git("show", f"{NOVO}:{f}") for v, f in por_versao.items()}
for f in na_main:
    # Um pacote pequeno pode ter chegado à `main` antes de chegar à `develop`: vale o texto da `main`.
    aplicada = git("show", f"{REAL}:{f}")
    assert texto.setdefault(versao(f), aplicada) == aplicada, f"{f} mudou depois de aplicada"

CRIA = re.compile(r"^create\s+(?:or\s+replace\s+)?function\s+((?:public|privado)\.\w+)\s*\(", re.M | re.I)
COMENTA = re.compile(r"^comment on function\s+((?:public|privado)\.\w+)\s*\([^)]*\)\s+is\s+(?:'(?:[^']|'')*'\s*)+;", re.M | re.I)


# Migração que troca só trechos de uma função: os pares (sai, entra) são lidos do próprio texto dela.
TROCA_TRECHOS = {"20261224280000": "public.criar_conta"}


def trocar_trechos(v, corpo):
    s = texto[v]
    bloco = s[s.index("array array["):s.index("  loop\n", s.index("array array["))]
    literais = [m.group(2) if m.group(1) is None else m.group(1).replace("\\n", "\n").replace("''", "'")
                for m in re.finditer(r"E'((?:[^']|'')*)'|\$novo\$(.*?)\$novo\$", bloco, re.S)]
    assert literais and len(literais) % 2 == 0, f"não li os trechos de {v}"
    for sai, entra in zip(literais[::2], literais[1::2]):
        assert corpo.count(sai) == 1, f"{v}: o trecho não aparece uma vez só"
        corpo = corpo.replace(sai, entra)
    return corpo


def funcoes(s):
    """(nome, instrução inteira, corpo exato que o Postgres guarda em prosrc)"""
    for m in CRIA.finditer(s):
        t = s[m.start():]
        q = re.search(r"\bas\s+(\$\w*\$)", t, re.I)
        fim = t.index(q.group(1), q.end())
        resto = re.match(r"[^;]*;", t[fim + len(q.group(1)):])
        yield m.group(1).lower(), t[:fim + len(q.group(1))] + (resto.group(0) if resto else ";"), t[q.end():fim]


def estado(versoes):
    """Última definição e último comentário de cada função, com essas migrações na ordem dada."""
    defs, coments = {}, {}
    for v in versoes:
        for n, inteira, corpo in funcoes(texto[v]):
            defs[n] = (inteira, corpo)
        if v in TROCA_TRECHOS:
            n = TROCA_TRECHOS[v]
            inteira, corpo = defs[n]
            novo = trocar_trechos(v, corpo)
            defs[n] = (inteira.replace(corpo, novo), novo)
        for m in COMENTA.finditer(texto[v]):
            coments[m.group(1).lower()] = m.group(0)
    return defs, coments


base = sorted({versao(f) for f in na_main} | set(JA_NO_REAL))
assert not set(ENTRAM) & set(base), "o pacote já está no real"
antes, depois = estado(base), estado(base + ENTRAM)
tocadas = sorted({n for v in ENTRAM for n, _, _ in funcoes(texto[v])})


def no_banco(n):
    esquema, f = n.split(".")
    return (f"(select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc\n"
            f"      where pronamespace = '{esquema}'::regnamespace and proname = '{f}')")


def exigir(defs, lista, quando):
    s = ""
    for n in lista:
        esperado = md5(defs[n][1]) if n in defs else "ausente"
        s += (f"  if {no_banco(n)} <> '{esperado}' then\n"
              f"    raise exception 'recusado ({quando}): {n} não está como esperado';\n  end if;\n")
    return s


def lista_sql(vs):
    return ",".join(f"'{v}'" for v in vs)


def historico(vs, quantas, quando, oque="deste pacote"):
    return (f"  if (select count(*) from supabase_migrations.schema_migrations where version in ({lista_sql(vs)})) <> {quantas} then\n"
            f"    raise exception 'recusado ({quando}): o histórico não tem {quantas} das {len(vs)} migrações {oque}';\n  end if;\n")


CABECA = """begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261224000001);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
"""
GERADO = "-- Gerado por scripts/gerar-pacote-entrada-documento.py; não edite à mão. Leia o ROTEIRO.md antes.\n"


def aplicar():
    s = "-- APLICAR o pacote. Uma transação só; recusa, sem escrever nada, se o banco não estiver como no ensaio.\n" + GERADO
    s += CABECA + "do $guarda$ begin\n" + historico(ENTRAM, 0, "antes") + exigir(antes[0], tocadas, "antes") + "end $guarda$;\n"
    for v in ENTRAM:
        s += f"\n-- ═══ {por_versao[v]} (byte a byte) ═══\n" + texto[v].rstrip("\n") + "\n"
    s += "\n-- ═══ histórico ═══\ninsert into supabase_migrations.schema_migrations (version, name, statements) values\n"
    s += ",\n".join(f"  ('{v}', '{nome(por_versao[v])}', array['{MARCA}'])" for v in ENTRAM) + ";\n"
    s += "\ndo $confere$ begin\n" + historico(ENTRAM, len(ENTRAM), "depois") + exigir(depois[0], tocadas, "depois")
    return s + "end $confere$;\ncommit;\n"


def repor(fora=()):
    """As funções trocadas, como eram antes, com o comentário de antes."""
    defs, coments = antes
    s = ""
    for n in tocadas:
        if n in defs and n not in fora:
            s += f"\n-- ═══ {n}: como antes ═══\n"
            s += re.sub(r"^create\s+(or\s+replace\s+)?function", "create or replace function", defs[n][0], flags=re.I) + "\n"
            s += coments.get(n, "") + "\n"
    comentadas = {m.group(1).lower() for v in ENTRAM for m in COMENTA.finditer(texto[v])} - set(tocadas)
    for n in sorted(comentadas & set(coments)):
        s += f"\n-- ═══ {n}: comentário de antes ═══\n{coments[n]}\n"
    return s


def tirar_novas():
    novas = [n for n in tocadas if n not in antes[0]]
    return ("\ndo $novas$\ndeclare r record;\nbegin\n  for r in select p.oid::regprocedure as assinatura from pg_proc p\n"
            "            where (p.pronamespace::regnamespace::text || '.' || p.proname) in ("
            + ", ".join(f"'{n}'" for n in novas)
            + ")\n  loop\n    execute 'drop function ' || r.assinatura;\n  end loop;\nend $novas$;\n")


def voltar():
    s = ("-- VOLTAR o pacote. Uma transação só.\n" + GERADO
         + "-- Recusa se já houver CNPJ com letras cadastrado ou documento informado por alguém na própria conta.\n")
    s += CABECA + "do $guarda$ begin\n" + historico(APAGAMENTO, 0, "antes", "do apagamento da casa com CPF")
    s += historico(ENTRAM, len(ENTRAM), "antes") + exigir(depois[0], tocadas, "antes")
    s += """  if exists (select 1 from public.estabelecimento where documento !~ '^([0-9]{11}|[0-9]{14})$') then
    raise exception 'recusado: já há CNPJ com letras cadastrado; a restrição antiga não o aceita';
  end if;
  if exists (select 1 from privado.identificador_documento where origem = 'conta') then
    raise exception 'recusado: já há documento informado em conta; apagar é decisão à parte (ver ROTEIRO.md)';
  end if;
end $guarda$;

drop trigger documento_conta_sync_membro on public.membro_estabelecimento;
drop trigger documento_conta_sync_estabelecimento on public.estabelecimento;
drop trigger documento_conta_limpa_anonimizada on public.usuario;
drop function public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text);
drop function privado.meus_dados(uuid);
alter function privado.meus_dados_sem_documento(uuid) rename to meus_dados;
"""
    s += repor(fora=("privado.meus_dados",))
    s += """revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) from public, anon;
grant  execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) to authenticated;
"""
    s += tirar_novas()
    s += """
drop table privado.identificador_documento;
drop table privado.documento_reindexamento;
delete from privado.recurso_versao_minima where recurso = 'documento_profissional_obrigatorio';
delete from privado.recurso where chave = 'documento_profissional_obrigatorio';
alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso
  check (recurso in ('foto_de_perfil', 'chamada_direta', 'perfil_rico', 'checkin_por_codigo', 'busca_profissionais'));
alter table privado.config_auth drop column cooldown_reenvio_otp_segundos;
alter table public.estabelecimento drop constraint estabelecimento_documento_check;
alter table public.estabelecimento add constraint estabelecimento_documento_check
  check (documento ~ '^([0-9]{11}|[0-9]{14})$');
"""
    s += (f"\ndelete from supabase_migrations.schema_migrations where version in ({lista_sql(ENTRAM)})\n"
          f"   and statements = array['{MARCA}'];\ndo $confere$ begin\n" + historico(ENTRAM, 0, "depois"))
    return s + exigir(antes[0], tocadas, "depois") + "end $confere$;\ncommit;\n"


def conferir():
    linhas = ",\n".join(f"    ('{n}', '{md5(antes[0][n][1]) if n in antes[0] else 'ausente'}', '{md5(depois[0][n][1])}')" for n in tocadas)
    return f"""-- CONFERIR antes e depois. Só leitura: contagens e resumos, nenhum dado de pessoa.
{GERADO}begin read only;
with f(nome, antes, depois) as (values
{linhas}
), atual as (
  select f.*, coalesce((select string_agg(md5(p.prosrc), ',' order by md5(p.prosrc)) from pg_proc p
                         where p.pronamespace = split_part(f.nome, '.', 1)::regnamespace
                           and p.proname = split_part(f.nome, '.', 2)), 'ausente') as agora
    from f
), julgada as (
  select nome, case agora when depois then 'depois' when antes then 'antes' else 'DIFERENTE' end as situacao from atual
)
select 1, 'historico do pacote', count(*) || ' de {len(ENTRAM)}' from supabase_migrations.schema_migrations where version in ({lista_sql(ENTRAM)})
union all
select 2, 'funcoes do pacote', count(*) filter (where situacao = 'antes') || ' antes, '
       || count(*) filter (where situacao = 'depois') || ' depois, ' || count(*) filter (where situacao = 'DIFERENTE') || ' DIFERENTES'
  from julgada
union all
select 3, 'funcao DIFERENTE', nome from julgada where situacao = 'DIFERENTE'
union all
select 4, 'chave da entrada por documento no cofre', count(*)::text from vault.secrets where name = 'documento_pepper'
union all
select 5, 'chaves de envio de documento no cofre (tem de ser 0)', count(*)::text from vault.secrets where name in ('storage_url', 'storage_jwt_secret')
union all
select 6, 'pedidos de verificacao de identidade (tem de ser 0)', count(*)::text from privado.verificacao_identidade
union all
select 7, 'casas (cpf | cnpj | outras)', count(*) filter (where length(documento) = 11) || ' | '
       || count(*) filter (where length(documento) = 14) || ' | ' || count(*) filter (where documento is null) from public.estabelecimento
union all
select 8, 'casas sem ninguem (cpf | cnpj)', count(*) filter (where length(documento) = 11) || ' | ' || count(*) filter (where length(documento) = 14)
  from public.estabelecimento e where not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
union all
select 9, 'maior numero de contas numa casa', coalesce(max(n), 0)::text from (select count(*) as n from public.membro_estabelecimento group by estabelecimento_id) c
union all
select 10, 'contas e sessoes', (select count(*) from auth.users) || ' | ' || (select count(*) from auth.sessions)
union all
select 11, 'sessoes renovadas em 15 min', count(*)::text from auth.sessions where coalesce(refreshed_at::timestamptz, created_at) > now() - interval '15 minutes'
union all
-- O prazo das RPCs tem de ser menor que o do registro de comando lento.
select 13, 'prazo por comando: ' || rolname, coalesce((select c from unnest(rolconfig) c where c like 'statement_timeout=%'), 'SEM PRAZO')
  from pg_roles where rolname in ('authenticated', 'authenticator')
union all
-- Se o banco registrar comando com os valores, o documento digitado pode ficar no registro (ver ROTEIRO.md).
select 12, 'registro do banco: ' || name, setting from pg_settings
 where name in ('log_statement', 'log_min_duration_statement', 'log_min_duration_sample', 'log_parameter_max_length_on_error',
                'auto_explain.log_min_duration', 'auto_explain.log_nested_statements', 'pgaudit.log', 'pgaudit.log_parameter')
order by 1, 2, 3;
rollback;
"""


gerados = {PASTA / "conferir.sql": conferir(), PASTA / "aplicar.sql": aplicar(), PASTA / "voltar.sql": voltar()}
if "--conferir" in sys.argv:
    difere = [str(n) for n, c in gerados.items() if not n.exists() or n.read_text() != c]
    sys.exit(f"diferem do gerado: {difere}" if difere else 0)
for n, c in gerados.items():
    n.parent.mkdir(parents=True, exist_ok=True)
    n.write_text(c)
print("trocadas:", *[n for n in tocadas if n in antes[0]], "| novas:", *[n for n in tocadas if n not in antes[0]])
