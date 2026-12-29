// Os e-mails da decisão de reanálise desfeita: o texto aprovado, com as trocas quando resta outro bloqueio.
//
//   deno test --allow-all supabase/functions/enviar-email/

import "./test_setup.ts";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";

import { DadosDaDecisao, decisaoSobreConteudo } from "./modelos.ts";

const MOTIVO = "O texto está dentro das regras";
const PROTOCOLO = "3f2a1b9c-1111-4000-8000-000000000001";
const PUBLICOU: DadosDaDecisao = { modelo: "desfeita_publicou", para: "ana@frila.test", conteudo: "texto_perfil", motivo: MOTIVO };
const DENUNCIOU: DadosDaDecisao = { modelo: "desfeita_denunciou", para: "bia@frila.test", protocolo: PROTOCOLO, motivo: MOTIVO };
const corpo = (d: DadosDaDecisao) => decisaoSobreConteudo(d)!.texto.split("\n")[0];

Deno.test("desfeita: a quem publicou, o texto aprovado", () => {
  const m = decisaoSobreConteudo(PUBLICOU)!;
  assertEquals(m.assunto, "Decisão sobre um conteúdo seu no Frila");
  assertEquals(corpo(PUBLICOU), "Olá! Este e-mail é da equipe do Frila e trata de um conteúdo seu no aplicativo. Revimos a decisão sobre um texto do seu perfil e concluímos que não houve violação das Regras da Comunidade. Motivo: O texto está dentro das regras. Esta decisão substitui a anterior. O conteúdo não volta a aparecer sozinho, porque já tinha sido apagado ou trocado, mas deixou de estar bloqueado e pode ser enviado de novo. O que está no ar agora não muda com esta decisão. Você não precisa fazer nada.");
});

Deno.test("desfeita: com outro bloqueio, ou em motivo de cancelamento, não promete envio de novo", () => {
  for (const d of [{ ...PUBLICOU, outro_bloqueio: true }, { ...PUBLICOU, conteudo: "motivo_cancelamento" }]) {
    const c = corpo(d);
    assert(c.includes("O conteúdo não volta a aparecer, porque já tinha sido apagado ou trocado.") && !c.includes("pode ser enviado de novo"), c);
  }
});

Deno.test("desfeita: cada conteúdo é dito sem citar denúncia nem nome", () => {
  for (const [conteudo, sobre] of [["foto_perfil", "uma foto de perfil sua"], ["texto_vaga", "um texto da sua vaga"], ["recado_chamada", "um texto seu no Frila"]]) {
    const c = corpo({ ...PUBLICOU, conteudo });
    assert(c.includes(`sobre ${sobre} e`) && !/den[uú]nc|contesta/i.test(c), c);
  }
});

Deno.test("desfeita: a quem denunciou, o texto aprovado com o protocolo", () => {
  const m = decisaoSobreConteudo(DENUNCIOU)!;
  assertEquals(m.assunto, "Decisão sobre o protocolo 3F2A1B9C");
  assertEquals(corpo(DENUNCIOU), "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre a denúncia de protocolo 3F2A1B9C. Resultado: o conteúdo não violou as Regras da Comunidade. Motivo: O texto está dentro das regras. Esta decisão substitui a anterior. O conteúdo já não estava no Frila, e esta decisão não o coloca de volta, mas ele deixou de estar bloqueado. Isso não quer dizer que você agiu de má-fé. Se você tem um fato novo, que ainda não contou à equipe, responda a este e-mail em até 5 dias úteis.");
});

Deno.test("desfeita: com outro bloqueio, quem denunciou não lê que foi desbloqueado", () => {
  const c = corpo({ ...DENUNCIOU, outro_bloqueio: true });
  assert(!c.includes("bloqueado") && c.includes("não o coloca de volta. Isso não quer dizer"), c);
});

Deno.test("desfeita: sem motivo, protocolo ou conteúdo conhecido não sai e-mail", () => {
  for (const d of [{ ...PUBLICOU, motivo: undefined }, { ...PUBLICOU, conteudo: "outro" }, { ...DENUNCIOU, protocolo: undefined }]) {
    assertEquals(decisaoSobreConteudo(d), null);
  }
});

const DEVOLVIDA: DadosDaDecisao = { ...PUBLICOU, modelo: "devolvida_publicou" };
const DEVOLVIDA_DENUNCIOU: DadosDaDecisao = { ...DENUNCIOU, modelo: "devolvida_denunciou" };

Deno.test("devolvida: a quem publicou, o texto aprovado", () => {
  assertEquals(decisaoSobreConteudo(DEVOLVIDA)!.assunto, "Decisão sobre um conteúdo seu no Frila");
  assertEquals(corpo(DEVOLVIDA), "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre um texto do seu perfil e concluímos que não houve violação das Regras da Comunidade. Motivo: O texto está dentro das regras. Esta decisão substitui a anterior, e o conteúdo voltou a aparecer no Frila. Você não precisa fazer nada.");
});

Deno.test("devolvida: com turno cancelado, diz que ele não volta; o nome é dito como o seu nome", () => {
  const c = corpo({ ...DEVOLVIDA, conteudo: "texto_vaga", turnos_cancelados: true });
  assert(c.includes("voltou a aparecer no Frila. Os turnos cancelados não voltam sozinhos. Você não precisa fazer nada."), c);
  assert(corpo({ ...DEVOLVIDA, conteudo: "nome" }).includes("sobre o seu nome e"));
});

Deno.test("devolvida: a quem denunciou, o texto aprovado com o protocolo", () => {
  assertEquals(decisaoSobreConteudo(DEVOLVIDA_DENUNCIOU)!.assunto, "Decisão sobre o protocolo 3F2A1B9C");
  assertEquals(corpo(DEVOLVIDA_DENUNCIOU), "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre a denúncia de protocolo 3F2A1B9C. Resultado: o conteúdo não violou as Regras da Comunidade e voltou a aparecer no Frila. Motivo: O texto está dentro das regras. Esta decisão substitui a anterior. Isso não quer dizer que você agiu de má-fé. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.");
});

Deno.test("devolvida: em violência contra a mulher, quem denunciou recebe o 190 e o 180", () => {
  const c = corpo({ ...DEVOLVIDA_DENUNCIOU, violencia_mulher: true });
  assert(c.endsWith("respondendo a este e-mail. Se você estiver em risco, ligue 190. Para orientação, ligue 180."), c);
  assert(!corpo(DEVOLVIDA_DENUNCIOU).includes("190"));
});

const PARTE: DadosDaDecisao = { ...PUBLICOU, modelo: "devolvida_parte_publicou" };
const PARTE_DENUNCIOU: DadosDaDecisao = { ...DENUNCIOU, modelo: "devolvida_parte_denunciou" };

Deno.test("parte: a quem publicou, o texto aprovado", () => {
  assertEquals(decisaoSobreConteudo(PARTE)!.assunto, "Decisão sobre um conteúdo seu no Frila");
  assertEquals(corpo(PARTE), "Olá! Este e-mail é da equipe do Frila e trata de um conteúdo seu no aplicativo. Revimos a decisão sobre um texto do seu perfil e concluímos que não houve violação das Regras da Comunidade. Motivo: O texto está dentro das regras. Esta decisão substitui a anterior. Uma parte do conteúdo voltou a aparecer no Frila. O restante não volta sozinho, porque já tinha sido apagado ou trocado, mas deixou de estar bloqueado e pode ser enviado de novo. O que você tiver publicado no lugar não muda com esta decisão. Você não precisa fazer nada.");
});

Deno.test("parte: com outro bloqueio, ou em motivo de cancelamento, não promete envio de novo; turno cancelado entra antes do fim", () => {
  for (const d of [{ ...PARTE, outro_bloqueio: true }, { ...PARTE, conteudo: "motivo_cancelamento" }]) {
    const c = corpo(d);
    assert(c.includes("voltou a aparecer no Frila. O restante não volta a aparecer com esta decisão. O que você tiver publicado") && !c.includes("enviado de novo"), c);
  }
  const c = corpo({ ...PARTE, turnos_cancelados: true });
  assert(c.includes("não muda com esta decisão. Os turnos cancelados não voltam sozinhos. Você não precisa fazer nada."), c);
});

Deno.test("parte: a quem denunciou, o texto aprovado, sem dizer o que houve com o resto", () => {
  assertEquals(decisaoSobreConteudo(PARTE_DENUNCIOU)!.assunto, "Decisão sobre o protocolo 3F2A1B9C");
  assertEquals(corpo(PARTE_DENUNCIOU), "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre a denúncia de protocolo 3F2A1B9C. Resultado: o conteúdo não violou as Regras da Comunidade, e uma parte dele voltou a aparecer no Frila. Motivo: O texto está dentro das regras. Esta decisão substitui a anterior. Isso não quer dizer que você agiu de má-fé. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.");
  const c = corpo({ ...PARTE_DENUNCIOU, violencia_mulher: true });
  assert(c.endsWith("respondendo a este e-mail. Se você estiver em risco, ligue 190. Para orientação, ligue 180."), c);
});
