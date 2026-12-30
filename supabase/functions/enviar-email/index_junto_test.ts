// E-mails à equipe juntados por conta: a denúncia que espera não manda o e-mail individual; o junto leva protocolo, tipo e prazo.
//
//   deno test --allow-all supabase/functions/enviar-email/

import "./test_setup.ts";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";

import { DadosDoEmail, ItemDoJunto, PedidoDaFila, processarEnvioEmail, SqlClient } from "./index.ts";
import { Email } from "./provedor.ts";
import { alertaParaEquipe } from "./modelos.ts";

const OCORRENCIA = "3f2a1b9c-1111-4000-8000-000000000001";
const CONTA = "3f2a1b9c-2222-4000-8000-000000000002";
const CASOS = "casos@frila.test";
const AUTORA = "ana@frila.test";

interface Cenario {
  mensagem?: Record<string, unknown>;
  leituras?: number;
  dados?: Partial<DadosDoEmail>;
  espera?: boolean | "falha";
  lista?: ItemDoJunto[];
  envio?: "recusa" | "recusa_definitiva";
  banco?: "lista" | "marca";
}

async function rodar(c: Cenario) {
  const passos: string[] = [];
  const emails: Email[] = [];
  const dados: DadosDoEmail = {
    ocorrencia_id: OCORRENCIA,
    tipo: "denuncia",
    motivo: "outro",
    criada_em: "2026-12-28T14:00:00+00:00",
    prazo_resposta_ate: "2027-01-05",
    alvo_tipo: "estabelecimento",
    equipe_pendente: true,
    autor_pendente: true,
    autor_email: AUTORA,
    tentativas: 0,
    ...c.dados,
  };
  const pedido: PedidoDaFila = {
    msg_id: 1,
    read_ct: c.leituras ?? 1,
    mensagem: c.mensagem ?? { tipo: "denuncia", ocorrencia_id: OCORRENCIA },
  };
  const sql: SqlClient = {
    lerFilaEmail: () => Promise.resolve([pedido]),
    emailDoAvisoSocial: () => Promise.resolve(null),
    registrarAvisoSocialEnviado: () => Promise.resolve(),
    confirmarAvisoDeApagamento: () => Promise.resolve(),
    dadosDaDecisao: () => Promise.resolve(null),
    registrarDecisaoEnviada: () => Promise.resolve(),
    confirmarDecisoes: () => Promise.resolve(),
    dadosDoEmail: () => Promise.resolve(dados),
    registrarEnviado: (_o, destino) => {
      passos.push(`registrar:${destino}`);
      return Promise.resolve();
    },
    registrarFalha: (_o, codigo) => {
      passos.push(`anotar:${codigo}`);
      return Promise.resolve(1);
    },
    registrarFalhaOperacional: (codigo) => {
      passos.push(`rastro:${codigo}`);
      return Promise.resolve();
    },
    concluir: () => {
      passos.push("concluir");
      return Promise.resolve();
    },
    reciboPodeSair: () => Promise.resolve(true),
    anotarReciboForaDoLimite: () => Promise.resolve(),
    deixarParaOJunto: () => {
      passos.push("esperar?");
      return c.espera === "falha" ? Promise.reject(new Error("banco fora")) : Promise.resolve(c.espera ?? false);
    },
    listaDoJunto: (conta) => {
      passos.push(`lista:${conta}`);
      return c.banco === "lista" ? Promise.reject(new Error("banco fora")) : Promise.resolve(c.lista ?? []);
    },
    juntoEnviado: (ids) => {
      passos.push(`marcar:${ids.join(",")}`);
      return c.banco === "marca" ? Promise.reject(new Error("banco fora")) : Promise.resolve();
    },
  };
  const res = await processarEnvioEmail(
    new Request("http://localhost/enviar-email", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-agendador-secret": "segredo-de-teste" },
      body: "{}",
    }),
    {
      agendadorSecret: "segredo-de-teste",
      caixaDosCasos: CASOS,
      sqlClient: sql,
      enviar: (email) => {
        emails.push(email);
        passos.push(email.para === CASOS ? "enviar:equipe" : "enviar:autor");
        if (c.envio && email.para === CASOS) {
          return Promise.resolve({ ok: false, codigo: "recusa_temporaria", transitorio: c.envio === "recusa" });
        }
        return Promise.resolve({ ok: true });
      },
    },
  );
  return { passos, emails, relatorio: (await res.json()).relatorio };
}

const JUNTO = { mensagem: { tipo: "denuncias_juntas", conta_id: CONTA } };
const LISTA: ItemDoJunto[] = [
  { ocorrencia_id: "aaaaaaaa-1111-4000-8000-000000000001", motivo: "assedio", prazo_ate: "2026-12-29T14:00:00+00:00" },
  { ocorrencia_id: "bbbbbbbb-1111-4000-8000-000000000002", motivo: "outro", prazo_ate: "2027-01-06T02:59:59+00:00" },
];

Deno.test("junto: a que sai na hora vai como antes", async () => {
  const r = await rodar({});
  assertEquals(r.passos, ["esperar?", "enviar:equipe", "registrar:equipe", "enviar:autor", "registrar:autor", "concluir"]);
});

Deno.test("junto: a que espera não manda o e-mail à equipe, e o recibo de quem denuncia sai como sempre", async () => {
  const r = await rodar({ espera: true });
  assertEquals(r.passos, ["esperar?", "enviar:autor", "registrar:autor", "concluir"]);
  const s = await rodar({ espera: true, dados: { autor_pendente: false } });
  assertEquals(s.passos, ["esperar?", "concluir"]);
  assertEquals(s.relatorio[0], { msg_id: 1, status: "arquivado", detalhe: "no_junto" });
});

Deno.test("junto: na dúvida, o e-mail sai na hora", async () => {
  const r = await rodar({ espera: "falha" });
  assert(r.passos.includes("enviar:equipe"));
});

Deno.test("junto: só a denúncia com a equipe por mandar pergunta", async () => {
  for (const dados of [{ equipe_pendente: false }, { tipo: "contestacao" }]) {
    const r = await rodar({ espera: true, dados });
    assert(!r.passos.includes("esperar?"), JSON.stringify(dados));
  }
});

Deno.test("junto: um e-mail só, com protocolo, tipo e prazo; as listadas são marcadas depois de o envio ser aceito", async () => {
  const r = await rodar({ ...JUNTO, lista: LISTA });
  assertEquals(r.passos, [
    `lista:${CONTA}`,
    "enviar:equipe",
    `marcar:${LISTA.map((i) => i.ocorrencia_id).join(",")}`,
    "concluir",
  ]);
  const [email] = r.emails;
  assertEquals(email.assunto, "[Frila] 2 denúncias na fila · a primeira vence 29/12/2026 às 11:00");
  assert(email.texto.includes("- AAAAAAAA · Assédio · responder até 29/12/2026 às 11:00"), email.texto);
  assert(email.texto.includes("- BBBBBBBB · Outro · responder até 05/01/2027 às 23:59"), email.texto);
  assert(!email.texto.includes(AUTORA) && !email.texto.includes(CONTA) && !email.texto.includes(LISTA[0].ocorrencia_id));
});

Deno.test("junto: envio que falha não marca nada; na recusa passageira o pedido fica na fila", async () => {
  const r = await rodar({ ...JUNTO, lista: LISTA, envio: "recusa" });
  assertEquals(r.passos, [`lista:${CONTA}`, "enviar:equipe"]);
  assertEquals(r.relatorio[0].status, "pendente");
});

Deno.test("junto: na última leitura ou na recusa definitiva, arquiva o pedido, deixa rastro e não marca nada", async () => {
  for (const c of [{ envio: "recusa" as const, leituras: 5 }, { envio: "recusa_definitiva" as const }]) {
    const r = await rodar({ ...JUNTO, lista: LISTA, ...c });
    assertEquals(r.passos, [`lista:${CONTA}`, "enviar:equipe", "rastro:recusa_temporaria", "concluir"]);
    assertEquals(r.relatorio[0].status, "arquivado");
  }
});

Deno.test("junto: sem nada pendente, ou sem conta no pedido, não manda e-mail", async () => {
  const vazio = await rodar({ ...JUNTO, lista: [] });
  assertEquals(vazio.passos, [`lista:${CONTA}`, "concluir"]);
  const torto = await rodar({ mensagem: { tipo: "denuncias_juntas" } });
  assertEquals(torto.passos, ["concluir"]);
});

Deno.test("junto: banco fora não derruba o lote; o pedido fica na fila e, na última leitura, é arquivado sem marcar", async () => {
  for (const banco of ["lista", "marca"] as const) {
    const r = await rodar({ ...JUNTO, lista: LISTA, banco });
    assertEquals(r.relatorio[0].status, "pendente", banco);
    assert(!r.passos.includes("concluir"), banco);
    const ultima = await rodar({ ...JUNTO, lista: LISTA, banco, leituras: 5 });
    assertEquals(ultima.relatorio[0].status, "arquivado", banco);
    assert(ultima.passos.includes("concluir"), banco);
  }
});

Deno.test("junto: o prazo do assunto é o mais próximo, venha na ordem que vier", async () => {
  const r = await rodar({ ...JUNTO, lista: [LISTA[1], LISTA[0]] });
  assert(r.emails[0].assunto.endsWith("a primeira vence 29/12/2026 às 11:00"), r.emails[0].assunto);
});

Deno.test("junto: o caso separado depois de pendente leva a marca de roteiro próprio", async () => {
  const r = await rodar({ ...JUNTO, lista: [{ ...LISTA[0], separada: true }, LISTA[1]] });
  const linhas = r.emails[0].texto.split("\n");
  const i = linhas.findIndex((l) => l.startsWith("- AAAAAAAA"));
  assertEquals(linhas[i + 1], "  Este caso segue o roteiro próprio. Chame agora o Jurídico e um dos sócios.");
  assertEquals(r.emails[0].texto.match(/roteiro próprio/g)?.length, 1);
});

Deno.test("junto: o alerta do junto parado diz onde olhar", () => {
  const m = alertaParaEquipe("email_junto_parado", 3);
  assert(m.texto.includes("O e-mail que junta denúncias não está saindo. Elas estão na fila da equipe: olhe por lá."), m.texto);
});
