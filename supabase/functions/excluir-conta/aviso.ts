// O aviso à equipe quando a exclusão da conta não se conclui porque nem a cópia nem a pendência da guarda da apuração se
// gravaram (migração 20261224255000, erro ZG001).
//
// Vai direto pelo SMTP que a enviar-email já usa, sem passar pela fila: o problema pode ser o próprio banco. Leva só o código da
// conta e o tipo da peça. Vai para a caixa dos casos, e não para a dos alertas técnicos, porque liga uma conta a uma apuração.

import { rotuloDoAmbiente } from "../enviar-email/modelos.ts";
import { criarEnvioSmtp, Enviar, lerConfiguracaoSmtp, validarDestinatario } from "../enviar-email/provedor.ts";

const CAIXA_DE_SUPORTE = "suporte@frilabr.com";

/**
 * A peça da guarda que barrou a exclusão, se a falha foi essa; nulo em qualquer outra. `verificada` diz se a consulta de
 * caso/ordem rodou (true) ou falhou e a peça foi tratada como ligada por precaução (false, "ligação não verificada").
 */
export function pecaSemGuarda(erro: unknown): { peca: string; verificada: boolean } | null {
  const { code, detail, hint } = (erro ?? {}) as { code?: unknown; detail?: unknown; hint?: unknown };
  if (code !== "ZG001") return null;
  const peca = typeof detail === "string" && /^[a-z]{1,20}$/.test(detail) ? detail : "desconhecida";
  return { peca, verificada: hint !== "ligacao_nao_verificada" };
}

// A mesma regra da `caixaDosCasos`, que não dá para importar: o arquivo dela exige o segredo do agendador ao carregar.
function caixaDosCasos(): string {
  const caixa = Deno.env.get("EMAIL_CASOS")?.trim() ?? "";
  return validarDestinatario(caixa) && /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(caixa) ? caixa : CAIXA_DE_SUPORTE;
}

/** Nunca lança. Sem conseguir avisar, o pedido continua em `privado.pedidos_de_exclusao_pendentes()`. */
export async function avisarExclusaoParada(
  conta: string,
  peca: string,
  verificada: boolean,
  injetado?: Enviar,
  contar?: (classe: "critico") => Promise<void>,
): Promise<void> {
  let codigo: string | undefined;
  try {
    const smtp = injetado ? null : lerConfiguracaoSmtp();
    const enviar = injetado ?? (smtp && criarEnvioSmtp(smtp));
    if (!enviar) {
      codigo = "sem_configuracao";
    } else {
      const ambiente = rotuloDoAmbiente();
      const email = {
        para: caixaDosCasos(),
        assunto: `[Frila${ambiente ? ` ${ambiente}` : ""}] Exclusão de conta não concluída`,
        texto: [
          "Uma exclusão de conta não se concluiu, e nada foi apagado: nem a cópia nem a pendência da guarda da apuração se gravaram.",
          "A pessoa pode tentar de novo. Se não conseguir em 24 horas, a equipe conclui.",
          "",
          `Conta: ${conta}`,
          `Tipo da peça: ${peca}`,
          ...(verificada ? [] : ["Ligação não verificada: a consulta de caso ou ordem falhou, e a peça foi tratada como ligada."]),
          "",
          "O que fazer: supabase/operacao/concluir-exclusao-que-nao-se-concluiu.md",
          "Não responda à pessoa sobre o motivo.",
        ].join("\n"),
      };
      let r = await enviar(email);
      if (!r.ok && r.transitorio) r = await enviar(email);
      if (!r.ok) codigo = r.codigo ?? "erro_nao_classificado";
      // O aviso à equipe sai sempre, e a contagem vem depois: um defeito nela não o cala.
      else {
        try {
          await contar?.("critico");
        } catch (erro) {
          if ((erro as { code?: string })?.code !== "42883") console.error("excluir-conta: o aviso à equipe saiu e não foi contado");
        }
      }
    }
  } catch {
    codigo = "erro_inesperado";
  }
  // Sem a conta nem a peça: o log não diz de quem é a apuração.
  if (codigo) console.error(`excluir-conta: o aviso à equipe não saiu (${codigo})`);
}
