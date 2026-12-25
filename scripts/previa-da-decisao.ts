// Mostra a quem decide os e-mails de uma decisão, com os mesmos modelos da Edge Function enviar-email. Não envia nada.
//
// Lê da entrada a resposta de privado.operacao_decidir_denuncia ou de privado.operacao_reconhecer_ma_fe. Com `regras`, escreve a lista das regras que ela aceita, uma por linha:
// a chave, um espaço e a frase. Quem chama é scripts/moderar.sh.
import { DadosDaDecisao, decisaoSobreConteudo, REGRAS_DA_COMUNIDADE } from "../supabase/functions/enviar-email/modelos.ts";

type Email = DadosDaDecisao & { lado: string; aguardar?: boolean };

export function previa(resposta: { emails?: Email[]; codigo_de_texto?: unknown }): string {
  const emails = resposta.emails ?? [];
  for (const lado of ["quem_denunciou", "quem_publicou"]) if (!emails.some((e) => e.lado === lado)) emails.unshift({ lado, modelo: "nenhum", para: "" });
  return emails.map((e) => {
    const quem = e.lado === "quem_publicou" ? "A QUEM PUBLICOU" : "A QUEM DENUNCIOU";
    if (e.modelo === "nenhum") return `── ${quem}: nenhum e-mail`;
    if (e.aguardar) return `── ${quem}: o primeiro aviso ainda está saindo. Espere um minuto e rode de novo.`;
    const m = decisaoSobreConteudo(e);
    if (!m) throw new Error(`Sem texto para ${e.modelo}: não confirme.`);
    return `── ${quem}\nAssunto: ${m.assunto}\n\n${m.texto}`;
  }).join("\n\n") + (resposta.codigo_de_texto ? `\n\n── CÓDIGO DO TEXTO (só para a equipe)\n${JSON.stringify(resposta.codigo_de_texto, null, 2)}` : "");
}

export const regras = () => Object.entries(REGRAS_DA_COMUNIDADE).map(([chave, frase]) => `${chave} ${frase}`).join("\n");

if (import.meta.main) {
  console.log(Deno.args[0] === "regras" ? regras() : previa(JSON.parse(await new Response(Deno.stdin.readable).text())));
}
