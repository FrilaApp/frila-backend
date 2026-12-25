#!/usr/bin/env python3
"""Gera os .sql do pacote da entrada com CPF ou CNPJ.

Adaptado de scripts/gerar-pacote-20261223.py (#773), de onde vêm o método e boa parte da volta.
Lê só o git e `resumos.tsv`: não usa banco nem rede. A base de destino é `origin/main` mais as migrações já aplicadas nela por
pacote e ainda sem espelho na `main` (JA_NO_DESTINO). O que entra vem de `origin/develop`, byte a byte.

A guarda não olha o topo nem o total do histórico, porque outros pacotes entram antes: confere a definição inteira e o dono de
cada função que vai trocar, a ausência das novas, as duas restrições que vai recriar, que a coluna e o recurso que cria não
existem, e que as migrações do pacote não estão lá. Diferente = recusa; aí se mede de novo, com a `main` em dia, e se repete o
ensaio. Os resumos de `resumos.tsv` são medidos pelo ensaio num banco montado como a base de destino.

Uso: ./scripts/gerar-pacote-entrada-documento.py [--conferir]   (--conferir falha se os arquivos diferirem do gerado)
     ./scripts/gerar-pacote-entrada-documento.py --consulta      imprime a consulta que mede os resumos (o ensaio a usa)
"""
import hashlib
import pathlib
import re
import subprocess
import sys

DESTINO, NOVO = "origin/main", "origin/develop"
JA_NO_DESTINO = ["20261220180000"]
PASTA = pathlib.Path("supabase/operacao/pacote-entrada-com-documento")
MARCA = "aplicada pelo pacote da entrada com documento"
ENTRAM = ["20261127041000", "20261127051000", "20261216120000", "20261216153000", "20261216170000", "20261224280000", "20261225140000", "20261225150000"]
# Há migração que troca trechos de uma função em vez de recriá-la, e o `create or replace` não aparece no texto dela. Cada troca
# é declarada: TROCA_TRECHOS (acima do `trocar_trechos`) reconstrói a definição; a do vigia, que já existe no destino, é conferida
# no banco e voltada pelo par $antes$/$novo$. `conferir_trocas` reprova a que ficar de fora, para não sumir da guarda e da volta.
TROCA_VIGIA = "20261225150000"
VIGIA = "privado.verificar_saude"
# O apagamento da casa com CPF (outro trabalho) troca uma função deste pacote: com ele no banco, a volta recusa.
APAGAMENTO = ["20261223050000", "20261223060000"]


def git(*a):
    return subprocess.check_output(["git", *a], text=True)


def arquivos(ref):
    return sorted(git("ls-tree", "--name-only", ref, "supabase/migrations/").split())


versao = lambda f: f.rsplit("/", 1)[1].split("_", 1)[0]
nome = lambda f: f.rsplit("/", 1)[1].split("_", 1)[1][:-4]
md5 = lambda s: hashlib.md5(s.encode()).hexdigest()
na_main, na_develop = arquivos(DESTINO), arquivos(NOVO)
por_versao = {versao(f): f for f in na_develop}
texto = {v: git("show", f"{NOVO}:{f}") for v, f in por_versao.items()}
for f in na_main:
    # Um pacote pequeno pode ter chegado à `main` antes de chegar à `develop`: vale o texto da `main`.
    aplicada = git("show", f"{DESTINO}:{f}")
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


def conferir_trocas():
    """Toda migração do pacote que lê a definição de uma função para trocá-la cita só funções de troca declarada."""
    for v in ENTRAM:
        sql = re.sub(r"--[^\n]*", "", texto[v])
        if "pg_get_functiondef" not in sql:
            continue
        declaradas = {TROCA_TRECHOS[v]} if v in TROCA_TRECHOS else set()
        if v == TROCA_VIGIA:
            declaradas.add(VIGIA)
        citadas = {n.lower() for n in re.findall(r"((?:public|privado)\.\w+)\([^)']*\)'::regprocedure", sql)}
        if not declaradas or citadas != declaradas:
            sys.exit(f"{v} troca trecho de {', '.join(sorted(citadas)) or 'função que o gerador não leu'} e o declarado é "
                     f"{', '.join(sorted(declaradas)) or 'nada'}: declare a troca")
        if v == TROCA_VIGIA:
            vezes = (sql.count("$antes$"), sql.count("$novo$"), len(re.findall(r"^\s*execute\s+replace\(", sql, re.M)))
            if vezes != (2, 2, 1):
                sys.exit(f"{v}: o gerador só sabe voltar um par de trechos do vigia: declare a troca")


conferir_trocas()
base = sorted({versao(f) for f in na_main} | set(JA_NO_DESTINO))
assert not set(ENTRAM) & set(base), "o pacote já está na base de destino"
antes, depois = estado(base), estado(base + ENTRAM)
tocadas = sorted({n for v in ENTRAM for n, _, _ in funcoes(texto[v])})


# As duas restrições que o pacote derruba e recria.
RESTRICOES = ["public.estabelecimento.estabelecimento_documento_check",
              "privado.recurso_versao_minima.recurso_versao_minima_recurso"]
# As tabelas que o pacote cria e a volta derruba: confere a estrutura inteira, para não levar junto o que outra migração pôs.
TABELAS = ["privado.identificador_documento", "privado.documento_reindexamento"]
OBJETOS = tocadas + [VIGIA] + RESTRICOES + TABELAS


def no_banco(n):
    """Resumo do que está no banco. Vale com search_path vazio, para os nomes saírem sempre por inteiro."""
    if n in TABELAS:
        return estrutura(n)
    if n in RESTRICOES:
        esquema, tabela, restricao = n.split(".")
        return (f"(select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint\n"
                f"      where conrelid = '{esquema}.{tabela}'::regclass and conname = '{restricao}')")
    esquema, f = n.split(".")
    # Definição, dono, comentário e permissões.
    um = ("md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)\n"
          "      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')\n"
          "      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))")
    return (f"(select coalesce(string_agg({um}, ',' order by {um}), 'ausente') from pg_proc p\n"
            f"      where p.pronamespace = '{esquema}'::regnamespace and p.proname = '{f}')")


def estrutura(n):
    """Dono, RLS, comentários, permissões, colunas, restrições, índices, gatilhos e políticas de uma tabela."""
    lista = lambda x: f"(select string_agg(a, ',' order by a) from unnest({x}::text[]) a)"
    return f"""(select coalesce((select md5(concat_ws(' | ', pg_get_userbyid(c.relowner), c.relrowsecurity, c.relforcerowsecurity,
      obj_description(c.oid, 'pg_class'), {lista('c.relacl')},
      (select string_agg(concat_ws(':', t.attname, format_type(t.atttypid, t.atttypmod), t.attnotnull, t.attidentity, t.attgenerated,
              pg_get_expr(d.adbin, d.adrelid), col_description(c.oid, t.attnum), {lista('t.attacl')}), ';' order by t.attname)
         from pg_attribute t left join pg_attrdef d on d.adrelid = t.attrelid and d.adnum = t.attnum
        where t.attrelid = c.oid and t.attnum > 0 and not t.attisdropped),
      (select string_agg(conname || ' ' || pg_get_constraintdef(oid), ';' order by conname) from pg_constraint where conrelid = c.oid),
      (select string_agg(pg_get_indexdef(indexrelid), ';' order by pg_get_indexdef(indexrelid)) from pg_index where indrelid = c.oid),
      (select string_agg(pg_get_triggerdef(oid), ';' order by tgname) from pg_trigger where tgrelid = c.oid and not tgisinternal),
      (select string_agg(concat_ws(':', polname, polcmd, pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid), polroles::regrole[]), ';' order by polname)
         from pg_policy where polrelid = c.oid)))
    from pg_class c where c.oid = to_regclass('{n}')), 'ausente'))"""


def consulta():
    return "set search_path = '';\n" + "\nunion all\n".join(f"select '{n}|' || {no_banco(n)}" for n in OBJETOS) + ";\n"


def resumos():
    """objeto -> (antes, depois), como o ensaio mediu."""
    f = PASTA / "resumos.tsv"
    if not f.exists():
        sys.exit("falta resumos.tsv: rode o ensaio com PACOTE_MEDIR=1")
    r = {l.split("\t")[0]: tuple(l.split("\t")[1:3]) for l in f.read_text().splitlines() if l and not l.startswith("#")}
    if set(r) != set(OBJETOS):
        sys.exit(f"resumos.tsv não cobre os objetos do pacote: rode o ensaio com PACOTE_MEDIR=1 ({sorted(set(r) ^ set(OBJETOS))})")
    return r


def exigir(quem, quando, fora=()):
    """quem: 0 = como antes do pacote; 1 = como depois."""
    r = resumos()
    s = "  perform set_config('search_path', '', true);\n"
    for n in OBJETOS:
        if n in fora:
            continue
        s += (f"  if {no_banco(n)} <> '{r[n][quem]}' then\n"
              f"    raise exception 'recusado ({quando}): {n} não está como esperado';\n  end if;\n")
    return s + "  perform set_config('search_path', caminho, true);\n"


# O que o pacote cria sem reclamar se já existir, e a volta apagaria.
PREEXISTENCIA = """  if exists (select 1 from pg_attribute where attrelid = 'privado.config_auth'::regclass
              and attname = 'cooldown_reenvio_otp_segundos' and not attisdropped) then
    raise exception 'recusado (antes): a coluna privado.config_auth.cooldown_reenvio_otp_segundos já existe';
  end if;
  if exists (select 1 from privado.recurso where chave = 'documento_profissional_obrigatorio')
     or exists (select 1 from privado.recurso_versao_minima where recurso = 'documento_profissional_obrigatorio') then
    raise exception 'recusado (antes): o recurso documento_profissional_obrigatorio já existe';
  end if;
"""
# Divergência que o conferir.sql mostra e que os resumos não pegam. Com chave no cofre, o aplicar reindexaria na hora.
ANTES_DE_APLICAR = """  if exists (select 1 from vault.secrets where name in ('documento_pepper', 'documento_pepper_desligada')) then
    raise exception 'recusado (antes): já há chave da entrada por documento no cofre; pare e apure de onde veio';
  end if;
  if exists (select 1 from vault.secrets where name in ('storage_url', 'storage_jwt_secret')) then
    raise exception 'recusado (antes): há chave de envio de documento no cofre; pare e apure de onde veio';
  end if;
  if exists (select 1 from privado.verificacao_identidade) then
    raise exception 'recusado (antes): há pedido de verificação de identidade; pare e apure de onde veio';
  end if;
"""
# O que a volta apagaria sem ser do pacote, e a entrada ainda ligada.
ANTES_DE_VOLTAR = """  if exists (select 1 from vault.secrets where name = 'documento_pepper') then
    raise exception 'recusado (antes): a entrada por documento está ligada; rode desligar.sql antes';
  end if;
  if exists (select 1 from privado.recurso_versao_minima where recurso = 'documento_profissional_obrigatorio') then
    raise exception 'recusado (antes): há versão mínima em privado.recurso_versao_minima para documento_profissional_obrigatorio; apague-a antes';
  end if;
  if not exists (select 1 from privado.recurso where chave = 'documento_profissional_obrigatorio' and not ligado) then
    raise exception 'recusado (antes): o recurso documento_profissional_obrigatorio não está como o pacote deixou; desligue-o antes';
  end if;
"""
GUARDA = "do $guarda$\ndeclare caminho text := current_setting('search_path');\nbegin\n"
CONFERE = "do $confere$\ndeclare caminho text := current_setting('search_path');\nbegin\n"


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
    s += CABECA + GUARDA + historico(ENTRAM, 0, "antes") + ANTES_DE_APLICAR + PREEXISTENCIA + exigir(0, "antes") + "end $guarda$;\n"
    for v in ENTRAM:
        s += f"\n-- ═══ {por_versao[v]} (byte a byte) ═══\n" + texto[v].rstrip("\n") + "\n"
    s += "\n-- ═══ histórico ═══\ninsert into supabase_migrations.schema_migrations (version, name, statements) values\n"
    s += ",\n".join(f"  ('{v}', '{nome(por_versao[v])}', array['{MARCA}'])" for v in ENTRAM) + ";\n"
    s += "\n" + CONFERE + historico(ENTRAM, len(ENTRAM), "depois") + exigir(1, "depois")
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


def trechos_do_vigia():
    """(o que saía, o que entrou), lidos do texto da migração."""
    s = texto[TROCA_VIGIA]
    return s.split("$antes$")[1], s.split("$novo$")[1]


def exigir_trecho_do_vigia():
    """Na volta o vigia não é conferido inteiro: outra migração pode ter mexido em outro item dele. Basta o trecho do pacote."""
    return (f"  if (select length(f) - length(replace(f, t, '')) <> length(t)\n"
            f"        from (select pg_get_functiondef('{VIGIA}()'::regprocedure) as f, $novo${trechos_do_vigia()[1]}$novo$::text as t) x) then\n"
            f"    raise exception 'recusado (antes): {VIGIA} não tem, uma vez só, o trecho que o pacote pôs';\n  end if;\n")


def repor_vigia():
    """O trecho do vigia, como era antes. A guarda já conferiu que o do pacote está lá."""
    antes_, novo = trechos_do_vigia()
    return (f"\n-- ═══ {VIGIA}: o item das falhas de execução, como antes ═══\ndo $vigia$\ndeclare\n"
            f"  c_antes constant text := $antes${antes_}$antes$;\n  c_novo  constant text := $novo${novo}$novo$;\n"
            f"begin\n  execute replace(pg_get_functiondef('{VIGIA}()'::regprocedure), c_novo, c_antes);\nend $vigia$;\n")


def voltar():
    s = ("-- VOLTAR o pacote. Uma transação só.\n" + GERADO
         + "-- Recusa, antes da primeira mudança: entrada ligada; versão mínima ou recurso ligado; função, comentário, permissão ou\n"
         + "-- tabela do pacote com mudança que não é dele; CNPJ com letras; documento informado por alguém na própria conta.\n")
    s += CABECA + GUARDA + historico(APAGAMENTO, 0, "antes", "do apagamento da casa com CPF")
    s += historico(ENTRAM, len(ENTRAM), "antes") + exigir(1, "antes", fora=(VIGIA,)) + exigir_trecho_do_vigia() + ANTES_DE_VOLTAR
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
    s += repor_vigia()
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
          f"   and statements = array['{MARCA}'];\n" + CONFERE + historico(ENTRAM, 0, "depois"))
    return s + exigir(0, "depois", fora=(VIGIA,)) + "end $confere$;\ncommit;\n"


def conferir():
    r = resumos()
    linhas = ",\n".join(f"    ('{n}', '{r[n][0]}', '{r[n][1]}')" for n in OBJETOS)
    atual = "\n".join(f"      when '{n}' then {no_banco(n)}" for n in OBJETOS)
    return f"""-- CONFERIR antes e depois. Só leitura: contagens e resumos, nenhum dado de pessoa.
{GERADO}begin read only;
set local search_path = '';
with f(nome, antes, depois) as (values
{linhas}
), atual as (
  select f.*, case f.nome
{atual}
    end as agora
    from f
), julgada as (
  select nome, case agora when depois then 'depois' when antes then 'antes' else 'DIFERENTE' end as situacao from atual
)
select 1, 'historico do pacote', count(*) || ' de {len(ENTRAM)}' from supabase_migrations.schema_migrations where version in ({lista_sql(ENTRAM)})
union all
select 2, 'objetos do pacote', count(*) filter (where situacao = 'antes') || ' antes, '
       || count(*) filter (where situacao = 'depois') || ' depois, ' || count(*) filter (where situacao = 'DIFERENTE') || ' DIFERENTES'
  from julgada
union all
select 3, 'objeto DIFERENTE', nome from julgada where situacao = 'DIFERENTE'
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


if "--consulta" in sys.argv:
    sys.stdout.write(consulta())
    sys.exit(0)
gerados = {PASTA / "conferir.sql": conferir(), PASTA / "aplicar.sql": aplicar(), PASTA / "voltar.sql": voltar()}
# A validação simulada é só do ensaio: se aparecer num arquivo do pacote, para aqui.
for n in [*gerados, PASTA / "desligar.sql", PASTA / "religar.sql"]:
    if "SIMULADA-DO-ENSAIO" in gerados.get(n, "") + (n.read_text() if n.exists() else ""):
        sys.exit(f"{n}: leva a validação simulada do ensaio")
if "--conferir" in sys.argv:
    difere = [str(n) for n, c in gerados.items() if not n.exists() or n.read_text() != c]
    sys.exit(f"diferem do gerado: {difere}" if difere else 0)
for n, c in gerados.items():
    n.parent.mkdir(parents=True, exist_ok=True)
    n.write_text(c)
print("trocadas:", *[n for n in tocadas if n in antes[0]], "| novas:", *[n for n in tocadas if n not in antes[0]])
