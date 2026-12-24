#!/usr/bin/env python3
"""Entrada pela Apple e pelo Google de ponta a ponta, sem Apple nem Google: o GoTrue de verdade contra um provedor
falso, só no banco local. Prova que nome e foto não ficam (migração 20261220110000).

Como funciona: sobe um segundo GoTrue, com a mesma imagem e o mesmo ambiente do Auth local, apontando a saída HTTPS
para um proxy deste script, que responde como accounts.google.com, oauth2.googleapis.com e appleid.apple.com com uma
autoridade certificadora descartável. Nada sai da máquina e nenhuma conta de ninguém é usada.

O que passa pelo GoTrue: cadastro por senha, entrada pela web (PKCE, com o nome que a Apple manda no formulário),
entrada nativa por id_token, segunda entrada e ligação a uma conta que já existia. Depois: falha forçada na limpeza,
o teste do contrário (sem os gatilhos, o nome tem de aparecer) e a limpeza do que já existia.

Uso: supabase start && supabase db reset && ./scripts/entrada-social-sem-nome.py
Saída 0: tudo certo. 1: alguma prova falhou. 2: não mediu.
"""
import base64
import hashlib
import http.client
import json
import os
import pathlib
import secrets
import socketserver
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler

RAIZ = pathlib.Path(__file__).resolve().parent.parent
MIGRACAO = RAIZ / "supabase/migrations/20261220110000_login_social_sem_nome_nem_foto.sql"
DB = "supabase_db_frila-backend"
AUTH = "supabase_auth_frila-backend"
CLONE = "frila-gotrue-provedor-falso"
PORTA_AUTH = 54999
PORTA_PROXY = 54998
VOLTA = "http://127.0.0.1:3000/retorno"
DOMINIO = "entrada-falsa.test"
CLIENTE = {"google": "cliente-falso.apps.googleusercontent.com", "apple": "br.com.frila.falso"}
EMISSOR = {"google": "https://accounts.google.com", "apple": "https://appleid.apple.com"}
HOSTS = ["accounts.google.com", "oauth2.googleapis.com", "www.googleapis.com", "appleid.apple.com"]
NOME_FOTO = {
    "name", "full_name", "given_name", "family_name", "middle_name", "first_name", "last_name", "nickname",
    "preferred_username", "user_name", "username", "display_name", "slug", "profile", "website", "picture",
    "avatar_url", "avatar", "photo", "photo_url",
}
PERMITIDAS = {"sub", "iss", "provider_id", "email", "email_verified", "phone_verified", "custom_claims"}
MARCA_NOME = "Nomefalso"

falhas = []
pessoas = {}


def ok(cond, texto):
    print(f"  {'✓' if cond else '✗'} {texto}")
    if not cond:
        falhas.append(texto)


def rodar(*cmd, entrada=None):
    r = subprocess.run(cmd, input=entrada, capture_output=True, text=True)
    if r.returncode:
        # Sem o comando inteiro: o ambiente do Auth leva a senha do banco local.
        raise RuntimeError(f"falhou: {cmd[0]} {cmd[1]} …: {r.stderr.strip()[-600:]}")
    return r.stdout


def sql(consulta, usuario="postgres"):
    return rodar("docker", "exec", "-i", "-e", "PGPASSWORD=postgres", DB, "psql", "-U", usuario, "-d", "postgres",
                 "-X", "-q", "-At", "-v", "ON_ERROR_STOP=1", entrada=consulta).strip()


def b64(dados):
    return base64.urlsafe_b64encode(dados).rstrip(b"=").decode()


def corpo_do_jwt(token):
    parte = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(parte + "=" * (-len(parte) % 4)))


# ── O provedor falso ─────────────────────────────────────────────────────────
class Provedor:
    def __init__(self, pasta):
        self.pasta = pasta
        ca_k, ca_c = pasta / "ca.key", pasta / "ca.pem"
        rodar("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", str(ca_k), "-out", str(ca_c),
              "-days", "2", "-subj", "/CN=Frila CA descartavel")
        chave, pedido, self.cert = pasta / "srv.key", pasta / "srv.csr", pasta / "srv.pem"
        ext = pasta / "ext.cnf"
        ext.write_text("subjectAltName=" + ",".join("DNS:" + h for h in HOSTS) + "\nextendedKeyUsage=serverAuth\n")
        rodar("openssl", "req", "-newkey", "rsa:2048", "-nodes", "-keyout", str(chave), "-out", str(pedido),
              "-subj", "/CN=accounts.google.com")
        rodar("openssl", "x509", "-req", "-in", str(pedido), "-CA", str(ca_c), "-CAkey", str(ca_k),
              "-CAcreateserial", "-out", str(self.cert), "-days", "2", "-extfile", str(ext))
        self.ca, self.chave_tls = ca_c, chave
        self.chave_jwt = pasta / "jwt.key"
        rodar("openssl", "genrsa", "-out", str(self.chave_jwt), "2048")
        modulo = rodar("openssl", "rsa", "-in", str(self.chave_jwt), "-noout", "-modulus").strip().split("=")[1]
        self.jwks = {"keys": [{"kty": "RSA", "kid": "falsa", "alg": "RS256", "use": "sig",
                              "n": b64(bytes.fromhex(modulo)), "e": "AQAB"}]}
        self.codigos = {}

    def assinar(self, claims):
        cabeca = b64(json.dumps({"alg": "RS256", "kid": "falsa"}).encode())
        texto = f"{cabeca}.{b64(json.dumps(claims).encode())}"
        r = subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(self.chave_jwt)], input=texto.encode(),
                           capture_output=True, check=True)
        return f"{texto}.{b64(r.stdout)}"

    def id_token(self, provedor, pessoa, nonce=None):
        agora = int(time.time())
        c = {"iss": EMISSOR[provedor], "aud": CLIENTE[provedor], "sub": pessoa["sub"][provedor],
             "iat": agora, "exp": agora + 600, "email": pessoa["email"], "email_verified": True}
        if nonce:
            c["nonce"] = hashlib.sha256(nonce.encode()).hexdigest()
        if provedor == "google":
            c.update(name=f"{MARCA_NOME} Sobrenome", given_name=MARCA_NOME, family_name="Sobrenome",
                     picture="https://lh3.example/foto-falsa.jpg", locale="pt-BR", hd=DOMINIO)
        else:
            c.update(is_private_email=True, auth_time=agora)
        return self.assinar(c)

    def responder(self, host, metodo, caminho, formulario):
        base = EMISSOR["apple"] if host == "appleid.apple.com" else EMISSOR["google"]
        if caminho.startswith("/.well-known/openid-configuration"):
            return {"issuer": base, "authorization_endpoint": base + "/auth/authorize",
                    "token_endpoint": base + "/auth/token", "jwks_uri": base + "/auth/keys",
                    "userinfo_endpoint": base + "/userinfo", "response_types_supported": ["code"],
                    "subject_types_supported": ["public"], "id_token_signing_alg_values_supported": ["RS256"]}
        if caminho.startswith("/auth/keys"):
            return self.jwks
        if caminho.startswith("/auth/token") and metodo == "POST":
            provedor, pessoa = self.codigos.pop(formulario["code"][0])
            # A chave de acesso é inventada: é o que o GoTrue guarda em flow_state até a troca do código.
            return {"access_token": "chave-inventada", "token_type": "Bearer", "expires_in": 600,
                    "id_token": self.id_token(provedor, pessoa)}
        return None

    def servir(self):
        provedor = self
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(str(self.cert), str(self.chave_tls))

        class Pedido(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            host_alvo = ""

            def log_message(self, *args):
                pass

            def do_CONNECT(self):
                self.host_alvo = self.path.split(":")[0]
                if self.host_alvo not in HOSTS:
                    self.send_error(403)
                    return
                self.send_response(200, "Connection Established")
                self.end_headers()
                self.connection = tls.wrap_socket(self.connection, server_side=True)
                self.rfile = self.connection.makefile("rb")
                self.wfile = self.connection.makefile("wb")
                self.close_connection = False

            def atender(self):
                tam = int(self.headers.get("Content-Length") or 0)
                formulario = urllib.parse.parse_qs(self.rfile.read(tam).decode())
                corpo = provedor.responder(self.host_alvo, self.command, self.path, formulario)
                dados = json.dumps(corpo).encode()
                self.send_response(200 if corpo is not None else 404)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(dados)))
                self.end_headers()
                self.wfile.write(dados)

            do_GET = do_POST = atender

        class Servidor(socketserver.ThreadingTCPServer):
            daemon_threads = True
            allow_reuse_address = True

        self.servidor = Servidor(("127.0.0.1", PORTA_PROXY), Pedido)
        threading.Thread(target=self.servidor.serve_forever, daemon=True).start()


# ── O GoTrue clonado ─────────────────────────────────────────────────────────
def subir_auth(provedor, pasta):
    info = json.loads(rodar("docker", "inspect", AUTH))[0]
    env = dict(v.split("=", 1) for v in info["Config"]["Env"] if "=" in v and "\n" not in v)
    proxy = f"http://host.docker.internal:{PORTA_PROXY}"
    env.update({
        "HTTPS_PROXY": proxy, "https_proxy": proxy, "NO_PROXY": "127.0.0.1,localhost", "SSL_CERT_FILE": "/ca.pem",
        "GOTRUE_URI_ALLOW_LIST": VOLTA,
        "GOTRUE_RATE_LIMIT_TOKEN_REFRESH": "1000", "GOTRUE_RATE_LIMIT_EMAIL_SENT": "1000",
    })
    env.pop("PATH", None)
    for p, nome in (("google", "GOOGLE"), ("apple", "APPLE")):
        env.update({f"GOTRUE_EXTERNAL_{nome}_ENABLED": "true", f"GOTRUE_EXTERNAL_{nome}_CLIENT_ID": CLIENTE[p],
                    f"GOTRUE_EXTERNAL_{nome}_SECRET": "segredo-inventado",
                    f"GOTRUE_EXTERNAL_{nome}_REDIRECT_URI": f"http://127.0.0.1:{PORTA_AUTH}/callback"})
    arquivo = pasta / "auth.env"
    arquivo.touch(mode=0o600)
    arquivo.write_text("".join(f"{k}={v}\n" for k, v in env.items()))
    rede = next(iter(info["NetworkSettings"]["Networks"]))
    subprocess.run(["docker", "rm", "-f", CLONE], capture_output=True)
    rodar("docker", "create", "--name", CLONE, "--network", rede, "--env-file", str(arquivo),
          "-p", f"127.0.0.1:{PORTA_AUTH}:{env.get('GOTRUE_API_PORT', '9999')}", info["Config"]["Image"], "auth")
    arquivo.unlink()
    provedor.ca.chmod(0o644)
    rodar("docker", "cp", str(provedor.ca), f"{CLONE}:/ca.pem")
    rodar("docker", "start", CLONE)
    for _ in range(60):
        try:
            if http_("GET", "/health")[0] == 200:
                return
        except OSError:
            pass
        time.sleep(0.5)
    raise RuntimeError("o GoTrue clonado não subiu")


def http_(metodo, caminho, corpo=None, token=None, formulario=None):
    c = http.client.HTTPConnection("127.0.0.1", PORTA_AUTH, timeout=20)
    cab, dados = {}, None
    if corpo is not None:
        cab["Content-Type"], dados = "application/json", json.dumps(corpo)
    if formulario is not None:
        cab["Content-Type"], dados = "application/x-www-form-urlencoded", urllib.parse.urlencode(formulario)
    if token:
        cab["Authorization"] = f"Bearer {token}"
    c.request(metodo, caminho, dados, cab)
    r = c.getresponse()
    texto = r.read().decode()
    c.close()
    return r.status, r.getheader("Location"), json.loads(texto) if texto.startswith(("{", "[")) else texto


# ── Os fluxos ────────────────────────────────────────────────────────────────
def nova_pessoa(apelido):
    p = {"email": f"{apelido}@{DOMINIO}", "sub": {x: f"{x}-{apelido}-{secrets.token_hex(4)}" for x in CLIENTE}}
    pessoas[apelido] = p
    return p


def exigir_200(resposta, onde):
    status, _, corpo = resposta
    if status != 200:
        erro = corpo.get("error_code") or corpo.get("error") if isinstance(corpo, dict) else str(corpo)[:120]
        raise RuntimeError(f"{onde}: HTTP {status} ({erro})")
    return corpo


def entrar_pela_web(provedor, nome, pessoa, com_nome_apple=False):
    """Como a web do Frila: authorize com PKCE, volta do provedor no /callback e troca do código."""
    verificador = b64(secrets.token_bytes(32))
    desafio = b64(hashlib.sha256(verificador.encode()).digest())
    q = urllib.parse.urlencode({"provider": nome, "redirect_to": VOLTA, "code_challenge": desafio,
                                "code_challenge_method": "s256"})
    status, destino, _ = http_("GET", f"/authorize?{q}")
    assert status == 302, f"authorize devolveu {status}"
    estado = urllib.parse.parse_qs(urllib.parse.urlparse(destino).query)["state"][0]
    codigo = secrets.token_hex(8)
    provedor.codigos[codigo] = (nome, pessoa)
    if nome == "apple":
        form = {"code": codigo, "state": estado}
        if com_nome_apple:
            form["user"] = json.dumps({"name": {"firstName": MARCA_NOME, "lastName": "Sobrenome"},
                                       "email": pessoa["email"]})
        status, destino, corpo = http_("POST", "/callback", formulario=form)
    else:
        status, destino, corpo = http_("GET", "/callback?" + urllib.parse.urlencode({"code": codigo, "state": estado}))
    for _ in range(3):  # o GoTrue pode reencaminhar o POST para GET no próprio /callback
        if destino and not destino.startswith(VOLTA):
            u = urllib.parse.urlparse(destino)
            status, destino, corpo = http_("GET", f"{u.path}?{u.query}")
    assert destino and destino.startswith(VOLTA), f"callback devolveu {status}: {str(corpo)[:200]}"
    volta = urllib.parse.parse_qs(urllib.parse.urlparse(destino).query)
    assert "code" in volta, f"callback sem código: {volta.get('error_description')}"
    return exigir_200(http_("POST", "/token?grant_type=pkce",
                            {"auth_code": volta["code"][0], "code_verifier": verificador}), "troca PKCE")


def entrar_nativo(provedor, nome, pessoa):
    """Como o iPhone e o Android: id_token direto no /token."""
    nonce = secrets.token_hex(16)
    return exigir_200(http_("POST", "/token?grant_type=id_token",
                            {"provider": nome, "id_token": provedor.id_token(nome, pessoa, nonce), "nonce": nonce}),
                      "id_token")


def renovar(sessao):
    return exigir_200(http_("POST", "/token?grant_type=refresh_token",
                            {"refresh_token": sessao["refresh_token"]}), "refresh")


def token_leva(sessao):
    return sorted(set(corpo_do_jwt(sessao["access_token"]).get("user_metadata") or {}) & NOME_FOTO)


def gravado(email):
    """O que ficou no banco para a conta: só nomes de chave e contagens."""
    return json.loads(sql(f"""
      select json_build_object(
        'usuario', u.id,
        'chaves_conta', coalesce((select json_agg(k) from jsonb_object_keys(coalesce(u.raw_user_meta_data, '{{}}')) k), '[]'),
        'custom_conta', coalesce((select json_agg(k) from jsonb_object_keys(coalesce(u.raw_user_meta_data -> 'custom_claims', '{{}}')) k), '[]'),
        'ligacoes', coalesce((select json_agg(json_build_object('provedor', i.provider,
                        'chaves', (select json_agg(k) from jsonb_object_keys(i.identity_data) k),
                        'custom', (select json_agg(k) from jsonb_object_keys(coalesce(i.identity_data -> 'custom_claims', '{{}}')) k),
                        'oculto', i.identity_data #> '{{custom_claims,is_private_email}}') order by i.provider)
                      from auth.identities i where i.user_id = u.id), '[]'),
        'auditoria', (select count(*) from auth.audit_log_entries a where a.payload ->> 'actor_id' = u.id::text),
        'auditoria_com_nome', (select count(*) from auth.audit_log_entries a
                                where a.payload ->> 'actor_id' = u.id::text and a.payload::jsonb ? 'actor_name'),
        'marca_em_algum_lugar', (coalesce(u.raw_user_meta_data::text, '') ~ '{MARCA_NOME}|foto-falsa'
              or exists (select 1 from auth.identities i where i.user_id = u.id and i.identity_data::text ~ '{MARCA_NOME}|foto-falsa')
              or exists (select 1 from auth.audit_log_entries a where a.payload::text ~ '{MARCA_NOME}|foto-falsa'
                            and a.payload ->> 'actor_id' = u.id::text)))
      from auth.users u where u.email = '{email}'"""))


def conferir_limpo(email, quando):
    g = gravado(email)
    sociais = [i for i in g["ligacoes"] if i["provedor"] != "email"]
    ok(not (set(g["chaves_conta"]) & NOME_FOTO) and set(g["custom_conta"]) <= {"is_private_email"}
       and not g["marca_em_algum_lugar"],
       f"{quando}: conta sem chave de nome ou foto (chaves: {', '.join(sorted(g['chaves_conta']))})")
    ok(bool(sociais) and all(set(i["chaves"]) <= PERMITIDAS and set(i["custom"] or []) <= {"is_private_email"}
                             for i in sociais),
       f"{quando}: ligação só com o permitido ({'; '.join(i['provedor'] + ': ' + ', '.join(sorted(i['chaves'])) for i in sociais)})")
    ok(g["auditoria"] > 0 and g["auditoria_com_nome"] == 0,
       f"{quando}: {g['auditoria']} registros de auditoria, nenhum com actor_name")
    return g


def conta_por_senha(apelido):
    p = nova_pessoa(apelido)
    p["senha"] = secrets.token_urlsafe(18)
    exigir_200(http_("POST", "/signup", {"email": p["email"], "password": p["senha"],
                                         "data": {"preferencia_de_teste": "fica"}}), "signup")
    return p


def entrar_por_senha(p):
    return exigir_200(http_("POST", "/token?grant_type=password",
                            {"email": p["email"], "password": p["senha"]}), "senha")


def restaurar(definicoes):
    """Devolve as funções e os gatilhos ao que a migração deixou."""
    texto = MIGRACAO.read_text()
    for d in definicoes:
        sql(d + ";")
    criar = [c.strip() for c in texto.split(";") if c.strip().startswith("create trigger")]
    faltam = sql("select 3 - count(*) from pg_trigger where tgname = 'frila_sem_nome_nem_foto'")
    if faltam != "0":
        sql("".join(f"drop trigger if exists frila_sem_nome_nem_foto on auth.{t};\n"
                    for t in ("identities", "users", "audit_log_entries")) + ";\n".join(criar) + ";")


def principal(provedor):
    print("▸ 1. Conta por senha: nada muda")
    so_senha = conta_por_senha("so-senha")
    antes = sql(f"select raw_user_meta_data from auth.users where email = '{so_senha['email']}'")
    s = entrar_por_senha(so_senha)
    depois = sql(f"select raw_user_meta_data from auth.users where email = '{so_senha['email']}'")
    ok(antes == depois and "preferencia_de_teste" in antes and s["user"]["user_metadata"]["preferencia_de_teste"] == "fica",
       "entrada por senha: 200 e metadados iguais antes e depois")

    print("▸ 2. Google pela web, duas entradas seguidas")
    g = nova_pessoa("google-web")
    s = entrar_pela_web(provedor, "google", g)
    ok(token_leva(s) == [], f"1ª entrada: primeiro token sem nome nem foto {token_leva(s)}")
    conferir_limpo(g["email"], "1ª entrada")
    s = entrar_pela_web(provedor, "google", g)
    ok(token_leva(s) == [] and token_leva(renovar(s)) == [], "2ª entrada: token e renovação sem nome nem foto")
    conferir_limpo(g["email"], "2ª entrada")

    print("▸ 3. Apple pela web, permitindo o nome")
    a = nova_pessoa("apple-web")
    s = entrar_pela_web(provedor, "apple", a, com_nome_apple=True)
    ok(token_leva(s) == [], f"primeiro token sem nome {token_leva(s)}")
    r = conferir_limpo(a["email"], "Apple web")
    ok([i["oculto"] for i in r["ligacoes"]] == [True], "a ligação guarda que o e-mail é oculto")

    print("▸ 4. Nativo (id_token), o caminho do iPhone e do Android")
    primeiro = {}
    for nome in ("google", "apple"):
        p = nova_pessoa(f"{nome}-nativo")
        s = entrar_nativo(provedor, nome, p)
        primeiro[nome] = token_leva(s)
        conferir_limpo(p["email"], f"{nome} nativo")
        ok(token_leva(renovar(s)) == [], f"{nome} nativo: depois da renovação o token sai sem nome nem foto")
    print(f"  · medido: no nativo, o primeiro token (antes da renovação) leva {primeiro}")

    print("▸ 5. Ligação a uma conta que já existia por senha")
    j = conta_por_senha("ja-existia")
    uid = gravado(j["email"])["usuario"]
    s = entrar_pela_web(provedor, "google", j)
    r = conferir_limpo(j["email"], "ligação Google")
    ok(r["usuario"] == uid and [i["provedor"] for i in r["ligacoes"]] == ["email", "google"],
       "mesma conta, agora com as ligações email e google")
    s = entrar_nativo(provedor, "apple", j)
    conferir_limpo(j["email"], "ligação Apple")
    s = entrar_por_senha(j)
    ok(s["user"]["id"] == uid and token_leva(s) == []
       and s["user"]["user_metadata"]["preferencia_de_teste"] == "fica", "a senha continua entrando na mesma conta")

    # Medido aqui, com a limpeza de pé: o que o banco não alcança.
    registro = subprocess.run(["docker", "logs", CLONE], capture_output=True, text=True)
    linhas = [x for x in (registro.stdout + registro.stderr).splitlines() if MARCA_NOME in x]
    print(f"  · medido: {len(linhas)} linhas do log do GoTrue trazem o nome (o banco não alcança o log)")

    definicoes = [sql(f"select pg_get_functiondef('privado.{f}(jsonb)'::regprocedure)")
                  for f in ("ligacao_sem_nome_nem_foto", "metadados_sem_nome_nem_foto")]
    try:
        print("▸ 6. A limpeza quebra: ninguém deixa de entrar")
        for f in ("ligacao_sem_nome_nem_foto", "metadados_sem_nome_nem_foto"):
            sql(f"""create or replace function privado.{f}(p_dados jsonb) returns jsonb language plpgsql
                    immutable set search_path = '' as $$ begin raise exception 'quebrada de proposito'; end $$;""")
        q = nova_pessoa("limpeza-quebrada")
        entrar_pela_web(provedor, "google", q)
        entrar_nativo(provedor, "apple", q)
        entrar_por_senha(so_senha)
        ok(True, "com a limpeza quebrada: Google, Apple e senha entraram (200)")
        ok(gravado(q["email"])["marca_em_algum_lugar"], "e o dado ficou como o provedor mandou (a falha é real)")
        restaurar(definicoes)

        print("▸ 7. O contrário: sem os gatilhos, o nome tem de aparecer")
        sql("".join(f"drop trigger frila_sem_nome_nem_foto on auth.{t};\n"
                    for t in ("identities", "users", "audit_log_entries")))
        c = nova_pessoa("sem-correcao")
        s = entrar_pela_web(provedor, "google", c)
        r = gravado(c["email"])
        ok(bool(set(r["chaves_conta"]) & NOME_FOTO) and bool(set(r["ligacoes"][0]["chaves"]) & NOME_FOTO)
           and r["marca_em_algum_lugar"] and token_leva(s) != [],
           f"sem a correção: conta, ligação e token levam {token_leva(s)}")
        entrar_pela_web(provedor, "google", c)
        ok(gravado(c["email"])["auditoria_com_nome"] > 0, "sem a correção: a auditoria do Auth leva o nome")
        m = nova_pessoa("sem-correcao-apple")
        entrar_pela_web(provedor, "apple", m, com_nome_apple=True)
        r = gravado(m["email"])
        ok({"name", "full_name"} <= set(r["chaves_conta"]) and r["marca_em_algum_lugar"],
           "sem a correção: o nome da Apple web chega à conta (o passo 3 mede algo)")

        print("▸ 8. A limpeza do que já existia (o fim da migração)")
        marca_antes = sql(f"select max(updated_at) from auth.users where email = '{c['email']}'")
        sql(MIGRACAO.read_text().split("-- ── O que já existe")[1].split("\n", 1)[1])
        conferir_limpo(c["email"], "conta antiga")
        conferir_limpo(m["email"], "conta antiga da Apple")
        ok(sql(f"select max(updated_at) from auth.users where email = '{c['email']}'") == marca_antes,
           "updated_at não mudou")
    finally:
        restaurar(definicoes)
    ok(sql("select count(*) from pg_trigger where tgname = 'frila_sem_nome_nem_foto'") == "3",
       "os três gatilhos ficaram de volta")


def limpar():
    subprocess.run(["docker", "rm", "-f", CLONE], capture_output=True)
    sql(f"""delete from auth.audit_log_entries where payload::text like '%@{DOMINIO}%';
            delete from auth.flow_state f using auth.users u where f.user_id = u.id and u.email like '%@{DOMINIO}';
            delete from auth.users where email like '%@{DOMINIO}';""")


def main():
    try:
        rodar("docker", "exec", DB, "true")
        if sql("select count(*) from pg_trigger where tgname = 'frila_sem_nome_nem_foto'") != "3":
            raise RuntimeError("o banco local não tem os três gatilhos: rode supabase db reset")
    except RuntimeError as e:
        print(f"✗ não medi: {e}", file=sys.stderr)
        return 2
    with tempfile.TemporaryDirectory() as tmp:
        pasta = pathlib.Path(tmp)
        provedor = Provedor(pasta)
        provedor.servir()
        try:
            limpar()
            subir_auth(provedor, pasta)
            print("▸ GoTrue: " + json.loads(rodar("docker", "inspect", AUTH))[0]["Config"]["Image"])
            principal(provedor)
        except (RuntimeError, AssertionError, KeyError) as e:
            registro = subprocess.run(["docker", "logs", "--tail", "15", CLONE], capture_output=True, text=True)
            print(f"✗ não medi: {e}\n{registro.stderr[-3000:]}{registro.stdout[-3000:]}", file=sys.stderr)
            return 2
        finally:
            limpar()
            provedor.servidor.shutdown()
    print(f"✗ {len(falhas)} prova(s) falharam" if falhas else "✓ nome e foto não ficam, e ninguém deixa de entrar")
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
