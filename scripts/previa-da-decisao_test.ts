import { assert, assertStringIncludes, assertThrows } from "jsr:@std/assert@1.0.19";
import { previa } from "./previa-da-decisao.ts";

const PROTOCOLO = "3f2a1b9c-1111-4000-8000-000000000001";

Deno.test("prévia: mostra o e-mail de cada lado como ele sai", () => {
  const texto = previa({
    emails: [
      { lado: "quem_publicou", modelo: "retirado", para: "", conteudo: "foto_perfil", regra: "conteudo_intimo", motivo: "A foto mostra nudez" },
      { lado: "quem_denunciou", modelo: "denuncia_retirado", para: "", protocolo: PROTOCOLO, motivo: "A foto mostra nudez" },
    ],
  });
  assertStringIncludes(texto, "── A QUEM PUBLICOU\nAssunto: Decisão sobre um conteúdo seu no Frila\n\nOlá!");
  assertStringIncludes(texto, "retirou do ar a sua foto de perfil. Motivo: A foto mostra nudez.");
  assertStringIncludes(texto, "── A QUEM DENUNCIOU\nAssunto: Decisão sobre o protocolo 3F2A1B9C\n\nOlá!");
});

Deno.test("prévia: diz quando um lado não recebe, quando é cedo, e para se faltar texto", () => {
  assertStringIncludes(previa({ emails: [{ lado: "quem_denunciou", modelo: "denuncia_fora", para: "", protocolo: PROTOCOLO }] }), "A QUEM PUBLICOU: nenhum e-mail");
  assert(previa({ emails: [{ lado: "quem_publicou", modelo: "", para: "", aguardar: true }] }).includes("Espere um minuto"));
  assertStringIncludes(previa({ emails: [] }), "A QUEM DENUNCIOU: nenhum e-mail");
  const maFe = previa({ emails: [{ lado: "quem_denunciou", modelo: "ma_fe", para: "", protocolo: PROTOCOLO, motivo: "O relato descreve um fato que não aconteceu" }] });
  assertStringIncludes(maFe, "A QUEM PUBLICOU: nenhum e-mail");
  assertStringIncludes(maFe, "── A QUEM DENUNCIOU\nAssunto: Decisão da equipe sobre o protocolo 3F2A1B9C\n\nOlá!");
  assertThrows(() => previa({ emails: [{ lado: "quem_publicou", modelo: "retirado", para: "", conteudo: "foto_perfil", regra: null }] }), Error, "não confirme");
});

Deno.test("prévia: o que ganha código de texto aparece para quem decide", () => {
  const saida = previa({ emails: [], codigo_de_texto: { marcados: ["apresentacao"], curtos: [] } });
  if (!saida.includes("CÓDIGO DO TEXTO") || !saida.includes("apresentacao")) throw new Error(saida);
  if (previa({ emails: [] }).includes("CÓDIGO DO TEXTO")) throw new Error("sem texto não há seção");
});

Deno.test("prévia: os turnos da vaga aparecem antes dos e-mails, e sem turno não há seção", () => {
  const saida = previa({ emails: [], turnos_da_vaga: { cancelados: 3, a_comecar: 0, em_andamento: 1, o_que_fazer: "Fale com os dois lados." } });
  assert(saida.startsWith("── TURNOS DA VAGA (só para a equipe)\nVão ser cancelados: 3. Continuam confirmados: 0. Em andamento: 1.\nFale com os dois lados.\n\n── "), saida);
  assert(!previa({ emails: [] }).includes("TURNOS DA VAGA"));
});
