#!/usr/bin/env bash
# Testa a conferência de Auth remoto contra as fixtures offline.
#
# Cobre os quatro cenários previstos:
#   1. bom: configuração correta e completa (exit 0)
#   2. site_url_localhost: presença de localhost (exit 1)
#   3. modelo_com_link: template contendo ConfirmationURL (exit 1)
#   4. smtp_desligado: smtp_host vazio (exit 1)
#   5. limite de e-mails por hora diferente do esperado ou ausente (exit 1)
#   6. captcha ligado contra a decisão (exit 1); com AUTH_CAPTCHA_ESPERADO=turnstile, o
#      turnstile passa e o hcaptcha reprova
#
# Uso:
#   ./scripts/teste-conferir-auth-remoto.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

falhas=0
casos=0

conferir() { # conferir <descrição> <saída esperada> <frase esperada> <comando...>
  local desc="$1" esperado="$2" frase="$3"; shift 3
  local saida codigo
  saida=$("$@" 2>&1); codigo=$?
  casos=$((casos+1))
  if [ "$codigo" = "$esperado" ] && grep -qF -- "$frase" <<< "$saida"; then
    echo "  ✓ $desc"
  else
    echo "  ✗ $desc: saiu $codigo (esperado $esperado)"
    printf '%s\n' "$saida" | sed 's/^/      /'
    falhas=$((falhas+1))
  fi
}

echo "▸ Teste da conferência de Auth remoto"

conferir "sem argumentos exibe uso no Bash do macOS" 1 "Uso:" \
  /bin/bash ./scripts/conferir-auth-remoto.sh
conferir "somente --social exibe uso no Bash do macOS" 1 "Uso:" \
  /bin/bash ./scripts/conferir-auth-remoto.sh --social


conferir "cenário bom: configuração completa e válida passa com exit 0" \
  0 "Configuração de Auth remoto válida." \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_bom.json

conferir "cenário site_url_localhost: reprova localhost e aponta runbook com exit 1" \
  1 "site_url: contém 'localhost' ou '127.0.0.1'" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_site_url_localhost.json

conferir "cenário modelo_com_link: reprova ConfirmationURL e aponta runbook com exit 1" \
  1 "contém 'ConfirmationURL'" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_modelo_com_link.json

conferir "cenário smtp_desligado: reprova smtp_host vazio e aponta runbook com exit 1" \
  1 "smtp_host: vazio ou não configurado" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_smtp_desligado.json

conferir "limite de e-mails por hora diferente do esperado reprova com exit 1" \
  1 "rate_limit_email_sent: 2 por hora (esperado 30)" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_limite_email_diferente.json

conferir "limite de e-mails por hora ausente reprova com exit 1" \
  1 "rate_limit_email_sent: ausente ou não inteiro" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_limite_email_ausente.json

conferir "AUTH_LIMITE_EMAILS_HORA muda o esperado (2 passa)" \
  0 "rate_limit_email_sent: 2 por hora (o esperado)" \
  env AUTH_LIMITE_EMAILS_HORA=2 ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_limite_email_diferente.json

conferir "captcha ligado contra a decisão reprova com exit 1" \
  1 "captcha: security_captcha_enabled = True (esperado desligado)" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_captcha_ligado.json

conferir "com AUTH_CAPTCHA_ESPERADO=turnstile, o turnstile ligado passa" \
  0 "captcha: ligado com turnstile (o esperado)" \
  env AUTH_CAPTCHA_ESPERADO=turnstile ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_captcha_turnstile.json

conferir "com AUTH_CAPTCHA_ESPERADO=turnstile, o hcaptcha reprova" \
  1 "esperado turnstile" \
  env AUTH_CAPTCHA_ESPERADO=turnstile ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_captcha_ligado.json

conferir "com AUTH_CAPTCHA_ESPERADO=turnstile, o captcha desligado reprova" \
  1 "esperado turnstile" \
  env AUTH_CAPTCHA_ESPERADO=turnstile ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_bom.json

conferir "confirmação de e-mail ligada passa" \
  0 "confirmação de e-mail: ligada (o esperado)" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_bom.json

conferir "confirmação de e-mail desligada reprova com exit 1" \
  1 "confirmação de e-mail: desligada (mailer_autoconfirm = True)" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_confirmacao_de_email_desligada.json

conferir "sem o campo da confirmação de e-mail, reprova com exit 1" \
  1 "confirmação de e-mail: mailer_autoconfirm ausente ou não booleano" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_confirmacao_de_email_ausente.json

conferir "prazo do acesso (jwt_exp = 3600 s) passa" \
  0 "prazo do acesso (jwt_exp): 3600 s (<= 3600 s)" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_bom.json

conferir "prazo do acesso (jwt_exp) ausente reprova com exit 1" \
  1 "prazo do acesso (jwt_exp): ausente ou inválido" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_jwt_exp_ausente.json

conferir "prazo do acesso (jwt_exp) acima do teto reprova com exit 1" \
  1 "prazo do acesso (jwt_exp): 7200 s (máximo 3600 s)" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_jwt_exp_alto.json

conferir "AUTH_JWT_EXP_MAX permite ajustar o teto (7200 passa)" \
  0 "prazo do acesso (jwt_exp): 7200 s (<= 7200 s)" \
  env AUTH_JWT_EXP_MAX=7200 ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_jwt_exp_alto.json

conferir "o domínio do remetente sai, o endereço inteiro não" \
  0 "domínio do remetente: 'frilabr.com'" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_bom.json

# Confere também que aponta para o runbook em caso de reprovação
conferir "aponta para supabase/operacao/configurar-smtp-auth.md na falha" \
  1 "supabase/operacao/configurar-smtp-auth.md" \
  ./scripts/conferir-auth-remoto.sh --fixture scripts/fixtures/auth_smtp_desligado.json

# Somente fixtures temporárias: nenhuma consulta à Management API.
casos=$((casos+1))
if ! python3 - <<'PY_SOCIAL'
import json
import pathlib
import subprocess
import tempfile

base = json.loads(pathlib.Path("scripts/fixtures/auth_bom.json").read_text())
campos = ("hook_custom_access_token_enabled", "mailer_notifications_identity_linked_enabled",
          "external_apple_enabled", "external_google_enabled")
urls = ("https://frila-web-dev.frilabr.workers.dev/app/entrar/google/retorno",
        "https://frila-web-dev.frilabr.workers.dev/app/entrar/apple/retorno",
        "frila-auth://auth/callback", "https://frilabr.com/app/auth/callback")
marcador = "SEGREDO_SINTETICO_NAO_IMPRIMIR"
with tempfile.TemporaryDirectory(prefix="frila-auth-social-") as pasta:
    fixture = pathlib.Path(pasta) / "auth.json"
    def rodar(data, social=True):
        fixture.write_text(json.dumps(data))
        args = ["./scripts/conferir-auth-remoto.sh", "--fixture", str(fixture)]
        if social:
            args.append("--social")
        p = subprocess.run(args, capture_output=True, text=True)
        assert marcador not in p.stdout + p.stderr
        return p.returncode, p.stdout
    data = dict(base, **{c: True for c in campos},
                uri_allow_list=",".join([*urls, *(u + "?tx=*" for u in urls), "https://" + marcador]),
                external_apple_secret=marcador, external_google_client_id=marcador)
    codigo, saida = rodar(data)
    assert codigo == 0
    for c in campos:
        assert f"{c}: ligado" in saida
    assert saida.count("base=presente; tx=presente") == 4
    assert "Login social:" not in rodar(data, social=False)[1]
    for valor, estado in ((False, "desligado"), (None, "ausente ou inválido"),
                          (marcador, "ausente ou inválido")):
        codigo, saida = rodar(dict(data, **{c: valor for c in campos}, uri_allow_list=None))
        assert codigo == 0
        for c in campos:
            assert f"{c}: {estado}" in saida
        assert "uri_allow_list: ausente ou inválida" in saida
    codigo, saida = rodar(dict(data, uri_allow_list=["https://falso.test/" + urls[-1], urls[2]]))
    assert codigo == 0 and "callback iOS: base=presente; tx=ausente" in saida
    assert "callback Android Release: base=ausente; tx=ausente" in saida
    # Campos sociais ligados/desligados/ausentes não mudam o veredito do portão antigo.
    for arquivo in pathlib.Path("scripts/fixtures").glob("auth_*.json"):
        fixture_data = json.loads(arquivo.read_text())
        a, _ = rodar(fixture_data, social=False)
        b, _ = rodar(fixture_data)
        assert a == b, arquivo
print("  ✓ social: flags, ausência, allowlist exata, não vazamento e portão preservado")
PY_SOCIAL
then
  falhas=$((falhas+1))
fi

if [ "$falhas" -gt 0 ]; then
  echo "Total de falhas: $falhas de $casos casos." >&2
  exit 1
fi

echo "Todos os $casos casos passaram."
exit 0
