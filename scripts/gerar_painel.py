"""Monta a página semanal de números de uso a partir do JSON do scripts/gerar-painel.sql.

Uso: gerar_painel.py <json> <de onde vieram os dados>. HTML na saída padrão; conferência em stderr.
Sai com erro, sem página, se os totais das visões não baterem com a contagem feita direto nas tabelas.
"""
import json
import sys
from datetime import date
from html import escape

# A mesma data de corte do supabase/operacao/contas-de-teste/regra.sql.
CORTE = date(2026, 11, 4)

EVENTOS = {
    "app_aberto": "Abriu o app",
    "cadastro_concluido": "Terminou o cadastro",
    "permissao_push_negada": "Recusou os avisos",
    "vaga_vista": "Viu uma vaga na lista",
    "vaga_detalhe_aberto": "Abriu o detalhe da vaga",
    "candidatura_enviada": "Enviou candidatura",
    "candidatura_retirada": "Retirou candidatura",
    "checkin_tentado": "Tentou o check-in",
    "checkin_concluido": "Fez o check-in",
    "checkout_concluido": "Fez o check-out",
    "avaliacao_enviada": "Enviou avaliação",
    "contato_aberto": "Abriu o contato",
    "acao_enfileirada_offline": "Fez uma ação sem rede",
    "atualizacao_obrigatoria_exibida": "Viu o pedido de atualizar o app",
}


def conferir(d):
    """Devolve (o que foi contado, total da visão, total contado à mão)."""
    g, v, m = d["geral"], d["visoes"], d["mao"]
    return [
        ("Vagas publicadas e chamadas diretas", g["vagas_publicadas"], m["vagas_publicadas"]),
        ("As mesmas, somando os dias", v["dia_vagas"], m["vagas_publicadas"]),
        ("As mesmas, uma linha por vaga", v["vaga_linhas"], m["vagas_publicadas"]),
        ("As mesmas, somando as casas", v["casa_vagas"], v["casa_vagas_de_casa_real"]),
        ("Candidaturas", g["candidaturas"], m["candidaturas"]),
        ("Turnos combinados", g["confirmacoes"], m["confirmacoes"]),
        ("Turnos combinados, uma linha por turno", v["confirmacoes_linhas"], m["confirmacoes"]),
        ("Check-ins com presença comprovada", g["checkins"], m["checkins"]),
        ("Turnos feitos com presença comprovada", v["turnos_feitos"], m["turnos_feitos"]),
        ("Avaliações", g["avaliacoes"], m["avaliacoes"]),
        ("Passos de uso no app e na web", v["eventos"], m["eventos"]),
    ]


def dia(iso, ano=False):
    return date.fromisoformat(iso).strftime("%d/%m/%Y" if ano else "%d/%m")


def tabela(cabecalho, linhas, vazio="Nada a mostrar nesta semana."):
    if not linhas:
        return f'<p class="vazio">{escape(vazio)}</p>'
    th = "".join(f'<th scope="col">{escape(c)}</th>' for c in cabecalho)
    tr = "".join(
        f'<tr><th scope="row">{escape(str(linha[0]))}</th>'
        + "".join(f"<td>{escape('—' if c is None else str(c))}</td>" for c in linha[1:])
        + "</tr>"
        for linha in linhas
    )
    return f'<div class="rolagem"><table><thead><tr>{th}</tr></thead><tbody>{tr}</tbody></table></div>'


def barras(linhas, base):
    """Linhas (nome, número, texto do número) com uma barra proporcional à base."""
    saida = []
    for nome, numero, texto in linhas:
        largura = 100 * numero / base if base else 0
        saida.append(
            f'<div class="barra"><span class="nome">{escape(nome)}</span>'
            f'<span class="trilho"><span class="cheio" style="width:{largura:.1f}%"></span></span>'
            f'<span class="num">{escape(texto)}</span></div>'
        )
    return "".join(saida)


def bloco(titulo, texto, corpo, parte=None):
    marca = f' <span class="parte">{escape(parte)}</span>' if parte else ""
    return f"<section><h2>{escape(titulo)}{marca}</h2><p>{escape(texto)}</p>{corpo}</section>"


def cartao(numero, rotulo):
    return f'<div class="cartao"><b>{escape(str(numero))}</b><span>{escape(rotulo)}</span></div>'


def avisos(d):
    m, saida = d["marcas"], []
    if m["pela_regra"]:
        saida.append(
            f'<div class="aviso"><b>{m["pela_regra"]} conta(s) de teste ficam fora desta página pela regra.</b> '
            f'As visões do banco ainda as contam, com {m["vagas_nas_visoes"]} vaga(s) e '
            f'{m["turnos_nas_visoes"]} turno(s) combinado(s).</div>'
        )
    if not m["lista_informada"]:
        saida.append(
            '<div class="aviso"><b>A lista de contas do time não foi informada.</b> '
            "Pode haver conta do time contada como gente de verdade.</div>"
        )
    return "".join(saida)


def pagina(d, fonte, conferencia):
    p1, p2, p3, p4, p5 = d["p1"], d["p2"], d["p3"], d["p4"], d["p5"]
    p6, p7, resp, marcas, total = d["p6"], d["p7"], d["p7_respostas"], d["marcas"], d["desde_o_comeco"]
    semana = f'{dia(d["semana_de"])} a {dia(d["semana_ate"], True)}'
    perfis = (("Profissionais", "profissional"), ("Contratantes", "contratante"))
    modos = (("Urgência", "urgencia"), ("Seleção", "selecao"))
    origens = (("Vaga publicada", "publicacao"), ("Chamada direta", "chamada_direta"))
    # A regra tira toda conta criada antes do corte: as semanas dali parecem mais fracas do que foram.
    nota_do_corte = (
        f'<p class="nota">Contas criadas antes de {CORTE.strftime("%d/%m/%Y")} ficam fora pela regra das contas de '
        "teste. Por isso as semanas até essa data aparecem vazias ou incompletas.</p>"
        if any(date.fromisoformat(c["segunda"]) < CORTE for c in d["chegada"]) else ""
    )
    funcoes = [[f["funcao"], f["prontos"]] for f in d["p2_funcoes"]]
    maior = max([c["profissionais"] for c in d["chegada"]] + [1])

    secoes = [
        bloco(
            "1. Quem chegou, usou e voltou",
            "Contas ativas. Usou: mandou algum passo de uso além de terminar o cadastro, publicou, chamou ou se "
            "candidatou. Voltou: usou e já tinha conta antes da semana. Quem só abriu a web pode não aparecer, porque "
            "ela ainda não registra a entrada. Excluíram a conta: não conta quem criou e excluiu em até 15 minutos, que "
            "pode ser prova do time.",
            tabela(
                ["", "Contas ativas até domingo", "Chegaram", "Usaram", "Voltaram", "Excluíram a conta"],
                [[n, *(p1[k][c] for c in ("ativas", "chegaram", "usaram", "voltaram", "excluiram"))] for n, k in perfis],
            )
            + "<h3>Profissionais novos por semana (contas ainda ativas)</h3>"
            + barras([(f'a partir de {dia(c["segunda"])}', c["profissionais"], str(c["profissionais"]))
                      for c in d["chegada"]], maior)
            + nota_do_corte,
            "em parte",
        ),
        bloco(
            "2. Profissionais prontos para receber vaga",
            "Retrato de agora, não da semana. Pronto: tem ponto de referência, pelo menos uma função e pelo menos um "
            "horário livre. Sem isso, o servidor não oferece vaga.",
            barras(
                [(n, p2[k], f'{p2[k]} de {p2["profissionais"]}') for n, k in (
                    ("Prontos", "prontos"),
                    ("Prontos e com aparelho para avisos", "prontos_com_aparelho"),
                    ("Preencheram o perfil profissional", "com_perfil"),
                    ("Têm ponto de referência", "com_ponto"),
                    ("Têm função", "com_funcao"),
                    ("Têm horário livre", "com_horario"),
                    ("Aceitam chamada direta", "aceitam_chamadas"),
                )],
                p2["profissionais"],
            )
            + "<h3>Prontos por função</h3><p>Só aparecem funções com 5 pessoas ou mais. Uma pessoa pode ter várias.</p>"
            + tabela(["Função", "Prontos"], funcoes[:8], "Nenhuma função chegou a 5 profissionais prontos.")
            + (f"<details><summary>Ver as outras {len(funcoes) - 8} funções</summary>"
               f'{tabela(["Função", "Prontos"], funcoes[8:])}</details>' if len(funcoes) > 8 else ""),
        ),
        bloco(
            "3. Onde o profissional para, de abrir o app até se candidatar",
            "Pessoas, não aberturas. Só entra vaga de verdade: sem ela, só a primeira linha pode ter número. "
            "A web não registra a entrada nem a vaga que apareceu na lista.",
            tabela(["Passo", "Pessoas"], [
                ["Abriram o app", p3["abriram"]], ["Viram uma vaga", p3["viram_vaga"]],
                ["Abriram o detalhe", p3["abriram_detalhe"]], ["Se candidataram", p3["candidataram"]]]),
            "em parte",
        ),
        bloco(
            "4. Vagas preenchidas e em quanto tempo",
            "Só vagas publicadas para todos. O tempo vai da publicação até a primeira confirmação. "
            "Na seleção, a casa demora porque escolhe.",
            tabela(
                ["Modo", "Vagas", "Sem candidato", "Com alguém confirmado", "Posições pedidas", "Posições preenchidas",
                 "Horas até confirmar (mediana)"],
                [[n, *(p4[k][c] for c in ("vagas", "sem_candidato", "com_confirmado", "posicoes", "preenchidas", "horas"))]
                 for n, k in modos]),
        ),
        bloco(
            "5. Da chamada direta ao turno",
            "A casa pode chamar até 3 pessoas para o mesmo trabalho. Falta o número de buscas, que o servidor não guarda.",
            tabela(["Etapa", "Total"], [
                ["Chamadas feitas", p5["chamadas"]], ["Viraram combinado", p5["combinadas"]],
                ["Recusadas", p5["recusadas"]], ["Sem resposta no prazo", p5["sem_resposta"]],
                ["Viraram turno feito", p5["feitas"]], ["Trabalhos oferecidos", p5["trabalhos"]],
                ["Trabalhos com aceite", p5["trabalhos_com_aceite"]]]),
            "em parte",
        ),
        bloco(
            "6. Turnos combinados que aconteceram",
            "Turnos que terminariam nesta semana.",
            tabela(
                ["Caminho", "Combinados", "Feitos com presença comprovada", "Feitos sem comprovação", "Faltas",
                 "Cancelados sem falta"],
                [[n, *(p6[k][c] for c in ("combinados", "feitos", "sem_comprovacao", "faltas", "cancelados"))]
                 for n, k in origens]),
        ),
        bloco(
            "7. Casas que pedem gente e casas que voltam",
            "Voltou: teve turno feito nas 4 semanas anteriores e pediu gente de novo nesta.",
            tabela(["", "Casas"], [
                ["Cadastradas", p7["casas"]], ["Já pediram alguma vez", p7["ja_pediram"]],
                ["Pediram na semana", p7["pediram_na_semana"]],
                ["Tiveram turno nas 4 semanas anteriores", p7["tiveram_turno"]],
                ["Dessas, voltaram a pedir", p7["voltaram"]]])
            + "<h3>Respostas da semana</h3>"
            + tabela(["Pergunta", "Respostas", "Disseram sim"], [
                ["Casa: chamaria de novo?", resp["casa_total"], resp["casa_sim"]],
                ["Profissional: trabalharia de novo?", resp["prof_total"], resp["prof_sim"]]]),
        ),
        bloco(
            "8. Quanto do uso é web e quanto é app",
            "Ainda não dá para responder: o registro de uso não guarda de onde a pessoa veio.",
            "", "sem dado",
        ),
        bloco(
            "Passos de uso na semana",
            "O que o app e a web registraram. Uma pessoa pode repetir o passo várias vezes.",
            tabela(["Passo", "Pessoas", "Vezes"],
                   [[EVENTOS.get(e["evento"], e["evento"]), e["pessoas"], e["vezes"]] for e in d["passos"]],
                   "Nenhum passo registrado nesta semana."),
        ),
        bloco(
            "Desde o começo",
            "Tudo o que já aconteceu entre gente de verdade.",
            tabela(["Etapa", "Total"], [
                ["Vagas publicadas e chamadas diretas", total["vagas_e_chamadas"]], ["Candidaturas", total["candidaturas"]],
                ["Turnos combinados", total["combinados"]],
                ["Turnos feitos com presença comprovada", total["feitos"]]]),
        ),
        bloco(
            "Conferência",
            "Inclui contas de teste. Os números de cima não passam por esta conferência. Ela compara cada total das "
            "visões do banco com a contagem feita direto nas tabelas: se um par não batesse, a página não seria gerada.",
            tabela(["O que", "Visão", "Contagem à parte"], conferencia)
            + f'<p class="nota">Fora dos números de cima: {marcas["demonstracao"]} conta(s) de demonstração, '
            f'{marcas["equipe"]} na lista da equipe e {marcas["pela_regra"]} pela regra.</p>',
        ),
    ]
    return f"""<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Frila · Números da semana {escape(semana)}</title>
<style>{CSS}</style>
</head>
<body>
<main>
<header>
<p class="marca">Frila · Números de uso</p>
<h1>Semana de {escape(semana)}</h1>
<p>Dados lidos do {escape(fonte)} em <b>{escape(d["lido_em"])}</b> (horário de Brasília). Só para o time.</p>
</header>
{avisos(d)}
<div class="cartoes">
{cartao(d["profissionais"], "profissionais de verdade, com conta ativa")}
{cartao(p2["prontos"], "deles prontos para receber vaga")}
{cartao(d["casas"], "casas de verdade")}
{cartao(sum(p6[k]["feitos"] for _, k in origens), "turnos feitos na semana, com presença comprovada")}
</div>
{"".join(secoes)}
</main>
</body>
</html>"""


CSS = """
:root{--fundo:#fcfcfb;--caixa:#fff;--linha:#e4e2dd;--texto:#1f1e1b;--fraco:#5f5d57;--barra:#f46700;--trilho:#f1efea;
--aviso:#fff4e0;--aviso-linha:#c98500;color-scheme:light dark}
@media (prefers-color-scheme:dark){:root{--fundo:#1a1a19;--caixa:#242422;--linha:#3b3a37;--texto:#f3f2ee;--fraco:#b5b2a9;
--trilho:#33322f;--aviso:#3a2d12;--aviso-linha:#e0a32e}}
*{box-sizing:border-box}
body{margin:0;background:var(--fundo);color:var(--texto);font:16px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{max-width:920px;margin:0 auto;padding:32px 20px 64px}
h1{font-size:1.9rem;line-height:1.2;margin:0 0 8px}
h2{font-size:1.15rem;margin:0 0 4px}
h3{font-size:.95rem;margin:20px 0 8px}
p{margin:0 0 12px;color:var(--fraco);max-width:70ch}
p b{color:var(--texto)}
.marca{font-weight:600;color:var(--texto);border-left:4px solid var(--barra);padding-left:10px}
.aviso{background:var(--aviso);border:1px solid var(--aviso-linha);border-radius:8px;padding:12px 16px;margin:12px 0}
.cartoes{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:12px;margin:20px 0}
.cartao,section{background:var(--caixa);border:1px solid var(--linha);border-radius:10px}
.cartao{padding:16px}
.cartao b{display:block;font-size:2.1rem;line-height:1.1}
.cartao span{color:var(--fraco);font-size:.9rem}
section{padding:20px;margin-bottom:16px}
.parte{font-size:.75rem;font-weight:600;border:1px solid var(--linha);border-radius:99px;padding:2px 8px;color:var(--fraco);
vertical-align:middle;white-space:nowrap}
.rolagem{overflow-x:auto}
table{width:100%;border-collapse:collapse;font-size:.92rem}
th,td{padding:8px 10px;border-bottom:1px solid var(--linha);text-align:right;font-variant-numeric:tabular-nums}
th:first-child{text-align:left}
thead th{color:var(--fraco);font-weight:600;vertical-align:bottom}
tbody th{font-weight:400}
tbody tr:last-child>*{border-bottom:0}
.barra{display:grid;grid-template-columns:minmax(120px,17rem) 1fr 4.5rem;gap:12px;align-items:center;padding:4px 0;font-size:.92rem}
.trilho{background:var(--trilho);border-radius:0 4px 4px 0;height:12px}
.cheio{display:block;height:100%;background:var(--barra);border-radius:0 4px 4px 0}
.num{text-align:right;font-variant-numeric:tabular-nums}
details{margin-top:12px}
summary{cursor:pointer;color:var(--fraco);font-size:.92rem}
@media (max-width:560px){.barra{grid-template-columns:8.5rem 1fr 4rem}}
.vazio{font-style:italic}
.nota{margin:12px 0 0;font-size:.9rem}
"""


def main():
    d = json.loads(sys.argv[1])
    conferencia = conferir(d)
    erradas = [c for c in conferencia if int(c[1]) != int(c[2])]
    for nome, visao, mao in conferencia:
        sinal = "✓" if int(visao) == int(mao) else "✗"
        print(f"  {sinal} {nome}: visão {visao}, contagem à parte {mao}", file=sys.stderr)
    if erradas:
        sys.exit("✗ As visões não batem com a contagem direta nas tabelas. Página não gerada.")
    print(f"  Contas de teste fora pela regra: {d['marcas']['pela_regra']}", file=sys.stderr)
    print(pagina(d, sys.argv[2], conferencia))


if __name__ == "__main__":
    main()
