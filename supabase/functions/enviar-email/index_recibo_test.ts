// O recibo da denúncia de quem tem conta, do segundo do dia em diante, tem limite diário. O resto sai como sempre.
//
//   deno test --allow-all supabase/functions/enviar-email/

import "./test_setup.ts";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";

import { DadosDoEmail, PedidoDaFila, processarEnvioEmail, SqlClient } from "./index.ts";

const OCORRENCIA = "3f2a1b9c-1111-4000-8000-000000000001";
const CASOS = "casos@frila.test";
const AUTORA = "ana@frila.test";

interface Cenario {
  tipo?: string;
  dados?: Partial<DadosDoEmail>;
  podeSair?: boolean | "falha";
  registro?: "falha";
  equipe?: "falha";
}

async function rodar(c: Cenario) {
  const passos: string[] = [];
  const falhar = () => Promise.reject(new Error("banco fora"));
  const dados: DadosDoEmail = {
    ocorrencia_id: OCORRENCIA,
    tipo: c.tipo ?? "denuncia",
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
  const pedido: PedidoDaFila = { msg_id: 1, read_ct: 1, mensagem: { tipo: c.tipo ?? "denuncia", ocorrencia_id: OCORRENCIA } };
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
    deixarParaOJunto: () => Promise.resolve(false),
    listaDoJunto: () => Promise.resolve([]),
    juntoEnviado: () => Promise.resolve(),
    anotarReciboForaDoLimite: () => {
      passos.push("corte");
      return c.registro === "falha" ? falhar() : Promise.resolve();
    },
    registrarFalhaOperacional: (codigo) => {
      passos.push(`rastro:${codigo}`);
      return Promise.resolve();
    },
    concluir: () => {
      passos.push("concluir");
      return Promise.resolve();
    },
    reciboPodeSair: () => {
      passos.push("perguntar");
      return c.podeSair === "falha" ? falhar() : Promise.resolve(c.podeSair ?? true);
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
        passos.push(email.para === CASOS ? "enviar:equipe" : "enviar:autor");
        const recusa = email.para === CASOS && c.equipe === "falha";
        return Promise.resolve(recusa ? { ok: false, codigo: "recusa_temporaria", transitorio: true } : { ok: true });
      },
    },
  );
  return { passos, relatorio: (await res.json()).relatorio };
}

Deno.test("recibo: com lugar, sai como antes", async () => {
  const r = await rodar({});
  assertEquals(r.passos, ["enviar:equipe", "registrar:equipe", "perguntar", "enviar:autor", "registrar:autor", "concluir"]);
});

Deno.test("recibo: passou do limite, não sai; o pedido se conclui e fica a anotação sem dado pessoal", async () => {
  const r = await rodar({ podeSair: false });
  assertEquals(r.passos, ["enviar:equipe", "registrar:equipe", "perguntar", "corte", "concluir"]);
  assertEquals(r.relatorio[0].status, "enviado");
  const s = await rodar({ podeSair: false, dados: { equipe_pendente: false } });
  assertEquals(s.relatorio[0], { msg_id: 1, status: "arquivado", detalhe: "recibo_fora_do_limite" });
});

Deno.test("recibo: com a equipe por mandar, só a recusa de verdade é anotada; o corte, quando o resto se resolve", async () => {
  const r = await rodar({ podeSair: false, equipe: "falha" });
  assertEquals(r.passos, ["enviar:equipe", "perguntar", "anotar:recusa_temporaria"]);
  assertEquals(r.relatorio[0].status, "pendente");
});

Deno.test("recibo: a anotação que falha não segura o pedido", async () => {
  const r = await rodar({ podeSair: false, registro: "falha" });
  assert(r.passos.includes("concluir"));
});

Deno.test("recibo: resposta já pronta é decisão e sai sem perguntar", async () => {
  const r = await rodar({ podeSair: false, dados: { resposta_pronta: "motivo sintético" } });
  assert(r.passos.includes("enviar:autor") && !r.passos.includes("perguntar"));
});

Deno.test("recibo: o de contestação e o de revisão saem sem perguntar", async () => {
  for (const tipo of ["contestacao", "revisao_despacho"]) {
    const r = await rodar({ tipo, podeSair: false });
    assert(r.passos.includes("enviar:autor") && !r.passos.includes("perguntar"), tipo);
  }
});

Deno.test("recibo: na dúvida, sai", async () => {
  const r = await rodar({ podeSair: "falha" });
  assert(r.passos.includes("enviar:autor"));
});
