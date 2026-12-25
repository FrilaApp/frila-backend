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
# Dado, e não catálogo: o retrato não vê o cofre.
ANTES_DE_VOLTAR = """  if exists (select 1 from vault.secrets where name = 'documento_pepper') then
    raise exception 'recusado (antes): a entrada por documento está ligada; rode desligar.sql antes';
  end if;
"""
GUARDA = "do $guarda$\ndeclare caminho text := current_setting('search_path');\nbegin\n"
CONFERE = "do $confere$\ndeclare caminho text := current_setting('search_path');\nbegin\n"


def lista_sql(vs):
    return ",".join(f"'{v}'" for v in vs)


def historico(vs, quantas, quando, oque="deste pacote"):
    return (f"  if (select count(*) from supabase_migrations.schema_migrations where version in ({lista_sql(vs)})) <> {quantas} then\n"
            f"    raise exception 'recusado ({quando}): o histórico não tem {quantas} das {len(vs)} migrações {oque}';\n  end if;\n")


# ── O retrato ────────────────────────────────────────────────────────────────
# Um resumo por grupo do catálogo inteiro de public e privado, mais as linhas de configuração que o pacote cria ou toca. O
# aplicar imprime, o conferir também, e a volta exige o valor guardado: qualquer coisa que tenha entrado depois a faz recusar.
# Vale com search_path vazio e com o fuso e o formato de data fixos, para duas leituras do mesmo banco darem o mesmo texto.
FIXAR = (("search_path", ""), ("TimeZone", "UTC"), ("DateStyle", "ISO, MDY"), ("IntervalStyle", "postgres"),
         ("quote_all_identifiers", "off"), ("standard_conforming_strings", "on"))
GRUPOS = ["tabelas", "colunas", "sequencias", "restricoes", "indices", "gatilhos", "funcoes", "politicas", "tipos",
          "donos", "permissoes", "comentarios", "configuracao"]


def _permissoes(coluna):
    return f"coalesce((select string_agg(a, ',' order by a) from unnest({coluna}::text[]) a), 'padrao')"


def retrato():
    """Expressão SQL que devolve 'grupo:resumo;...'."""
    return f"""(with esquema as (select oid, nspname, nspowner, nspacl from pg_namespace where nspname in ('public', 'privado')),
    de_extensao as (select classid, objid from pg_depend where deptype = 'e'),
    rel as (select c.* from pg_class c join esquema e on e.oid = c.relnamespace
             where not exists (select 1 from de_extensao x where x.classid = 'pg_class'::regclass and x.objid = c.oid)),
    fn as (select f.* from pg_proc f join esquema e on e.oid = f.pronamespace
            where not exists (select 1 from de_extensao x where x.classid = 'pg_proc'::regclass and x.objid = f.oid)),
    tipo as (select t.* from pg_type t join esquema e on e.oid = t.typnamespace
              where t.typtype in ('e', 'd', 'r') or (t.typtype = 'c' and t.typrelid in (select oid from rel where relkind = 'c'))),
    linha (grupo, t) as (
      select 'tabelas', concat_ws('|', r.oid::regclass, r.relkind, r.relpersistence, r.relrowsecurity, r.relforcerowsecurity, r.reloptions,
             case when r.relkind in ('v', 'm') then pg_get_viewdef(r.oid) end) from rel r where r.relkind not in ('i', 'I')
      union all
      select 'colunas', concat_ws('|', r.oid::regclass, a.attname, format_type(a.atttypid, a.atttypmod), a.attnotnull, a.attidentity, a.attgenerated,
             a.attcollation, pg_get_expr(d.adbin, d.adrelid))
        from rel r join pg_attribute a on a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped
        left join pg_attrdef d on d.adrelid = r.oid and d.adnum = a.attnum where r.relkind not in ('i', 'I')
      union all
      select 'sequencias', concat_ws('|', r.oid::regclass, q.seqstart, q.seqincrement, q.seqmin, q.seqmax, q.seqcache, q.seqcycle)
        from rel r join pg_sequence q on q.seqrelid = r.oid
      union all
      select 'restricoes', concat_ws('|', c.conrelid::regclass, c.contypid::regtype, c.conname, pg_get_constraintdef(c.oid), c.convalidated)
        from pg_constraint c join esquema e on e.oid = c.connamespace
      union all
      select 'indices', concat_ws('|', pg_get_indexdef(i.indexrelid), i.indisvalid) from pg_index i join rel r on r.oid = i.indrelid
      union all
      select 'gatilhos', concat_ws('|', pg_get_triggerdef(g.oid), g.tgenabled) from pg_trigger g join rel r on r.oid = g.tgrelid
       where not g.tgisinternal
      union all
      select 'funcoes', case when f.prokind = 'a' then f.oid::regprocedure::text else pg_get_functiondef(f.oid) end from fn f
      union all
      select 'politicas', concat_ws('|', o.polrelid::regclass, o.polname, o.polcmd, o.polpermissive, o.polroles::regrole[],
             pg_get_expr(o.polqual, o.polrelid), pg_get_expr(o.polwithcheck, o.polrelid)) from pg_policy o join rel r on r.oid = o.polrelid
      union all
      select 'tipos', concat_ws('|', t.oid::regtype, t.typtype, format_type(t.typbasetype, t.typtypmod), t.typnotnull, t.typdefault,
             (select string_agg(enumlabel, ',' order by enumsortorder) from pg_enum where enumtypid = t.oid)) from tipo t
      union all
      select 'donos', concat_ws('|', e.nspname, pg_get_userbyid(e.nspowner)) from esquema e
      union all
      select 'donos', concat_ws('|', r.oid::regclass, pg_get_userbyid(r.relowner)) from rel r
      union all
      select 'donos', concat_ws('|', f.oid::regprocedure, pg_get_userbyid(f.proowner)) from fn f
      union all
      select 'donos', concat_ws('|', t.oid::regtype, pg_get_userbyid(t.typowner)) from tipo t
      union all
      select 'permissoes', concat_ws('|', e.nspname, {_permissoes('e.nspacl')}) from esquema e
      union all
      select 'permissoes', concat_ws('|', r.oid::regclass, {_permissoes('r.relacl')}) from rel r
      union all
      select 'permissoes', concat_ws('|', r.oid::regclass, a.attname, {_permissoes('a.attacl')})
        from rel r join pg_attribute a on a.attrelid = r.oid where a.attacl is not null and not a.attisdropped
      union all
      select 'permissoes', concat_ws('|', f.oid::regprocedure, {_permissoes('f.proacl')}) from fn f
      union all
      select 'permissoes', concat_ws('|', t.oid::regtype, {_permissoes('t.typacl')}) from tipo t
      union all
      select 'permissoes', concat_ws('|', pg_get_userbyid(d.defaclrole), d.defaclnamespace::regnamespace, d.defaclobjtype, {_permissoes('d.defaclacl')})
        from pg_default_acl d join esquema e on e.oid = d.defaclnamespace
      union all
      select 'comentarios', concat_ws('|', pg_describe_object(d.classoid, d.objoid, d.objsubid), d.description) from pg_description d
       where (d.classoid = 'pg_namespace'::regclass and d.objoid in (select oid from esquema))
          or (d.classoid = 'pg_class'::regclass and d.objoid in (select oid from rel))
          or (d.classoid = 'pg_proc'::regclass and d.objoid in (select oid from fn))
          or (d.classoid = 'pg_type'::regclass and d.objoid in (select oid from tipo))
          or (d.classoid = 'pg_constraint'::regclass and d.objoid in (select c.oid from pg_constraint c join esquema e on e.oid = c.connamespace))
          or (d.classoid = 'pg_trigger'::regclass and d.objoid in (select g.oid from pg_trigger g join rel r on r.oid = g.tgrelid))
          or (d.classoid = 'pg_policy'::regclass and d.objoid in (select o.oid from pg_policy o join rel r on r.oid = o.polrelid))
      union all
      select 'configuracao', to_jsonb(x)::text from privado.config_auth x
      union all
      select 'configuracao', to_jsonb(x)::text from privado.recurso x where x.chave = 'documento_profissional_obrigatorio'
      union all
      select 'configuracao', to_jsonb(x)::text from privado.recurso_versao_minima x where x.recurso = 'documento_profissional_obrigatorio'
    )
    select string_agg(g.grupo || ':' || g.resumo, ';' order by g.grupo)
      from (select n.grupo, md5(coalesce(string_agg(l.t, E'\\n' order by l.t collate "C"), '')) as resumo
              from unnest(array[{', '.join(repr(x) for x in GRUPOS)}]) n(grupo) left join linha l on l.grupo = n.grupo
             group by n.grupo) g)"""


def fixar_local():
    return "".join(f"set local {k} = '{v}';\n" for k, v in FIXAR)


def imprimir_retrato():
    return (fixar_local() + "select 'RETRATO (guarde; a volta o exige): ' || " + retrato() + " as retrato;\n")


# ── Quem depende do que a volta derruba ───────────────────────────────────────
# O retrato não vê estatística estendida, regra nem objeto de outro esquema; o pg_depend vê, de qualquer esquema e tipo. Só o que
# o próprio pacote cria pode depender do que sai; o resto faz a volta recusar, com o nome. As partes internas de um objeto (o tipo
# da linha, a tabela de textos longos) saem junto com ele e não contam.
DERRUBA_GATILHOS = [("public.membro_estabelecimento", "documento_conta_sync_membro"),
                    ("public.estabelecimento", "documento_conta_sync_estabelecimento"),
                    ("public.usuario", "documento_conta_limpa_anonimizada")]
DERRUBA_FUNCOES = ["public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text)", "privado.meus_dados(uuid)"]
DERRUBA_TABELAS = ["privado.identificador_documento", "privado.documento_reindexamento"]
DERRUBA_COLUNAS = [("privado.config_auth", "cooldown_reenvio_otp_segundos")]
# O que o pacote cria e depende disso, como o pg_describe_object escreve. O ensaio prova a lista: se faltar um, a volta limpa recusa.
DEPENDEM_DO_PACOTE = [
    "constraint config_auth_cooldown_reenvio_otp_segundos_check on table privado.config_auth",
    "constraint documento_reindexamento_pkey on table privado.documento_reindexamento",
    "constraint documento_reindexamento_singleton_check on table privado.documento_reindexamento",
    "constraint identificador_documento_estabelecimento_id_fkey on table privado.identificador_documento",
    "constraint identificador_documento_origem_coerente on table privado.identificador_documento",
    "constraint identificador_documento_usuario_id_fkey on table privado.identificador_documento",
    "default value for column atualizado_em of table privado.documento_reindexamento",
    "default value for column cooldown_reenvio_otp_segundos of table privado.config_auth",
    "default value for column criado_em of table privado.identificador_documento",
    "default value for column pendente of table privado.documento_reindexamento",
    "default value for column singleton of table privado.documento_reindexamento",
    "index privado.identificador_documento_casa_por_membro",
    "index privado.identificador_documento_conta_por_perfil",
    "index privado.identificador_documento_conta_por_usuario",
    "index privado.identificador_documento_lookup",
    "trigger documento_conta_limpa_anonimizada on table public.usuario",
    "trigger documento_conta_sync_estabelecimento on table public.estabelecimento",
    "trigger documento_conta_sync_membro on table public.membro_estabelecimento",
]


def novas_funcoes():
    return [n for n in tocadas if n not in antes[0]]


def dependentes():
    """SELECT dos objetos de fora do pacote que dependem do que a volta derruba (um por linha). Exige search_path vazio."""
    funcoes_ = ", ".join(f"'{f}'::regprocedure::oid" for f in DERRUBA_FUNCOES)
    nomes = ", ".join(f"'{n}'" for n in novas_funcoes())
    tabelas = ", ".join(f"'{t}'::regclass::oid" for t in DERRUBA_TABELAS)
    colunas = " or ".join(f"(a.attrelid = '{t}'::regclass and a.attname = '{c}')" for t, c in DERRUBA_COLUNAS)
    gatilhos = " or ".join(f"(g.tgrelid = '{t}'::regclass and g.tgname = '{n}')" for t, n in DERRUBA_GATILHOS)
    do_pacote = ",\n           ".join(f"'{x}'" for x in DEPENDEM_DO_PACOTE) or "''"
    return f"""select distinct pg_describe_object(d.classid, d.objid, d.objsubid) as objeto
    from (select 'pg_class'::regclass as classe, c.oid as objeto, 0 as sub from pg_class c where c.oid in ({tabelas})
          union all
          select 'pg_type'::regclass, t.id, 0 from pg_class c join pg_type y on y.oid = c.reltype,
                 lateral (values (y.oid), (y.typarray)) t (id) where c.oid in ({tabelas})
          union all
          select 'pg_class'::regclass, a.attrelid, a.attnum from pg_attribute a where {colunas}
          union all
          select 'pg_proc'::regclass, f.oid, 0 from pg_proc f
           where f.oid in ({funcoes_}) or f.pronamespace::regnamespace::text || '.' || f.proname in ({nomes})
          union all
          select 'pg_trigger'::regclass, g.oid, 0 from pg_trigger g where {gatilhos}) alvo
    join pg_depend d on d.refclassid = alvo.classe and d.refobjid = alvo.objeto and (alvo.sub = 0 or d.refobjsubid = alvo.sub)
   where d.deptype <> 'i'
     and pg_describe_object(d.classid, d.objid, d.objsubid) <> all (array[
           {do_pacote}])"""


def exigir_retrato():
    """Na volta, antes da primeira mudança: o banco está como no retrato guardado. Diz em que grupo está a diferença."""
    fixa = "".join(f"  perform set_config('{k}', '{v}', true);\n" for k, v in FIXAR)
    return f"""  lock table privado.config_auth, privado.identificador_documento, privado.documento_reindexamento, privado.recurso,
             privado.recurso_versao_minima, public.estabelecimento, public.membro_estabelecimento, public.usuario in access exclusive mode;
  if coalesce(current_setting('frila.retrato', true), '') = '' then
    raise exception 'recusado (antes): falta o retrato guardado depois de aplicar; passe com -v retrato=...';
  end if;
{fixa}  v_retrato := {retrato()};
  if v_retrato <> current_setting('frila.retrato') then
    select string_agg(split_part(a, ':', 1), ', ') into v_grupos from unnest(string_to_array(v_retrato, ';')) a
     where a <> all (string_to_array(current_setting('frila.retrato'), ';'));
    raise exception 'recusado (antes): o banco mudou desde o retrato, em: %. Desfaça a mudança antes, ou use desligar.sql', v_grupos;
  end if;
  select string_agg(x.objeto, '; ' order by x.objeto) into v_grupos from (
  {dependentes()}) x;
  if v_grupos is not null then
    raise exception 'recusado (antes): há objeto de fora do pacote que depende do que a volta derruba: %. Desfaça antes, ou use desligar.sql', v_grupos;
  end if;
  perform set_config('search_path', caminho, true);
"""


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
    return s + "end $confere$;\n" + imprimir_retrato() + "commit;\n"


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
    novas = novas_funcoes()
    return ("\ndo $novas$\ndeclare r record;\nbegin\n  for r in select p.oid::regprocedure as assinatura from pg_proc p\n"
            "            where (p.pronamespace::regnamespace::text || '.' || p.proname) in ("
            + ", ".join(f"'{n}'" for n in novas)
            + ")\n  loop\n    execute 'drop function ' || r.assinatura;\n  end loop;\nend $novas$;\n")


def trechos_do_vigia():
    """(o que saía, o que entrou), lidos do texto da migração."""
    s = texto[TROCA_VIGIA]
    return s.split("$antes$")[1], s.split("$novo$")[1]


def repor_vigia():
    """O trecho do vigia, como era antes. O retrato já conferiu que o vigia está como o pacote deixou."""
    antes_, novo = trechos_do_vigia()
    return (f"\n-- ═══ {VIGIA}: o item das falhas de execução, como antes ═══\ndo $vigia$\ndeclare\n"
            f"  c_antes constant text := $antes${antes_}$antes$;\n  c_novo  constant text := $novo${novo}$novo$;\n"
            f"begin\n  execute replace(pg_get_functiondef('{VIGIA}()'::regprocedure), c_novo, c_antes);\nend $vigia$;\n")


def voltar():
    s = ("-- VOLTAR o pacote. Uma transação só.\n" + GERADO
         + "-- Exige o retrato guardado depois de aplicar (-v retrato=...), e recusa, antes da primeira mudança: se o banco mudou desde\n"
         + "-- ele; entrada ligada; CNPJ com letras; documento informado por alguém na própria conta.\n"
         + "\\if :{?retrato}\n\\else\n\\set retrato ''\n\\endif\n")
    s += CABECA + "select set_config('frila.retrato', :'retrato', true) as retrato_recebido \\gset\n"
    s += GUARDA.replace("begin\n", "  v_retrato text;\n  v_grupos text;\nbegin\n")
    s += historico(APAGAMENTO, 0, "antes", "do apagamento da casa com CPF")
    s += historico(ENTRAM, len(ENTRAM), "antes") + exigir_retrato() + ANTES_DE_VOLTAR
    s += """  if exists (select 1 from public.estabelecimento where documento !~ '^([0-9]{11}|[0-9]{14})$') then
    raise exception 'recusado: já há CNPJ com letras cadastrado; a restrição antiga não o aceita';
  end if;
  if exists (select 1 from privado.identificador_documento where origem = 'conta') then
    raise exception 'recusado: já há documento informado em conta; apagar é decisão à parte (ver ROTEIRO.md)';
  end if;
end $guarda$;

"""
    s += "".join(f"drop trigger {n} on {t};\n" for t, n in DERRUBA_GATILHOS)
    s += "".join(f"drop function {f};\n" for f in DERRUBA_FUNCOES)
    s += "alter function privado.meus_dados_sem_documento(uuid) rename to meus_dados;\n"
    s += repor(fora=("privado.meus_dados",))
    s += repor_vigia()
    s += """revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) from public, anon;
grant  execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) to authenticated;
"""
    s += tirar_novas()
    s += "\n" + "".join(f"drop table {t};\n" for t in DERRUBA_TABELAS)
    s += """delete from privado.recurso_versao_minima where recurso = 'documento_profissional_obrigatorio';
delete from privado.recurso where chave = 'documento_profissional_obrigatorio';
alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso
  check (recurso in ('foto_de_perfil', 'chamada_direta', 'perfil_rico', 'checkin_por_codigo', 'busca_profissionais'));
"""
    s += "".join(f"alter table {t} drop column {c};\n" for t, c in DERRUBA_COLUNAS)
    s += """alter table public.estabelecimento drop constraint estabelecimento_documento_check;
alter table public.estabelecimento add constraint estabelecimento_documento_check
  check (documento ~ '^([0-9]{11}|[0-9]{14})$');
"""
    s += (f"\ndelete from supabase_migrations.schema_migrations where version in ({lista_sql(ENTRAM)})\n"
          f"   and statements = array['{MARCA}'];\n" + CONFERE + historico(ENTRAM, 0, "depois"))
    return s + exigir(0, "depois") + "end $confere$;\ncommit;\n"


def conferir():
    r = resumos()
    linhas = ",\n".join(f"    ('{n}', '{r[n][0]}', '{r[n][1]}')" for n in OBJETOS)
    atual = "\n".join(f"      when '{n}' then {no_banco(n)}" for n in OBJETOS)
    return f"""-- CONFERIR antes e depois. Só leitura: contagens e resumos, nenhum dado de pessoa.
{GERADO}begin read only;
{fixar_local()}select 0, 'retrato', {retrato()};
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
