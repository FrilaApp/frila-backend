// O limite diário dos avisos, do lado da função: o que sai sempre, o que precisa de lugar, o que espera e o que se junta.
//
//   deno test --allow-all supabase/functions/enviar-email/

import "./test_setup.ts";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";

import { DadosDoEmail, LimiteDaDenuncia, Lugar, PedidoDaFila, processarEnvioEmail, SqlClient } from "./index.ts";
import { alertaParaEquipe } from "./modelos.ts";
import { Email, ResultadoEnvio } from "./provedor.ts";

const OCORRENCIA = "3f2a1b9c-1111-4000-8000-000000000001";
const CASOS = "casos@frila.test";
const EQUIPE = "equipe@frila.test";
const AUTORA = "ana@frila.test";

const SEM_LIMITE: LimiteDaDenuncia = { urgente: false, repetida: false, acima: false, ja_respondida: false };

interface Cenario {
  pedidos: PedidoDaFila[];
  dados?: Partial<DadosDoEmail>;
  limite?: Partial<LimiteDaDenuncia> | "falha";
  lugar?: Lugar | "falha" | "sem_a_funcao";
  contar?: "falha" | "sem_a_funcao";
  juntar?: "falha";
  envio?: ResultadoEnvio;
}

async function rodar(c: Cenario) {
  const enviados: Email[] = [];
  const passos: string[] = [];
  const falhar = () => Promise.reject(new Error("banco fora: texto que não pode aparecer"));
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
  const sql: SqlClient = {
    lerFilaEmail: () => Promise.resolve(c.pedidos),
    emailDoAvisoSocial: () => Promise.resolve("titular@frila.test"),
    registrarAvisoSocialEnviado: () => Promise.resolve(),
    dadosDaDecisao: () =>
      Promise.resolve({ modelo: "retirado", para: AUTORA, conteudo: "foto_perfil", regra: "ofensa", motivo: "motivo sintético" }),
    registrarDecisaoEnviada: () => Promise.resolve(),
    confirmarDecisoes: () => Promise.resolve(),
    dadosDoEmail: () => Promise.resolve(dados),
    registrarEnviado: (_o, destino) => {
      passos.push(`registrar:${destino}`);
      return Promise.resolve();
    },
    registrarFalha: () => Promise.resolve(1),
    registrarFalhaOperacional: (codigo) => {
      passos.push(`rastro:${codigo}`);
      return Promise.resolve();
    },
    concluir: () => {
      passos.push("concluir");
      return Promise.resolve();
    },
    limiteDaDenuncia: () => c.limite === "falha" ? falhar() : Promise.resolve({ ...SEM_LIMITE, ...c.limite }),
    reservarEmail: (_id, classe) => {
      passos.push(`reservar:${classe}`);
      if (c.lugar === "falha") return falhar();
      if (c.lugar === "sem_a_funcao") return Promise.reject(Object.assign(new Error("não existe"), { code: "42883" }));
      return Promise.resolve(c.lugar ?? "envia");
    },
    contarEmail: (classe) => {
      passos.push(`contar:${classe}`);
      if (c.contar === "sem_a_funcao") return Promise.reject(Object.assign(new Error("não existe"), { code: "42883" }));
      return c.contar === "falha" ? falhar() : Promise.resolve();
    },
    adiarEmail: () => {
      passos.push("adiar");
      return Promise.resolve();
    },
    juntarDenuncia: () => {
      passos.push("juntar");
      return c.juntar === "falha" ? falhar() : Promise.resolve();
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
      caixaDaEquipe: EQUIPE,
      caixaDosCasos: CASOS,
      sqlClient: sql,
      enviar: (email) => {
        enviados.push(email);
        passos.push(email.para === CASOS ? "enviar:equipe" : email.para === EQUIPE ? "enviar:alerta" : "enviar:pessoa");
        return Promise.resolve(c.envio ?? { ok: true });
      },
    },
  );
  const corpo = await res.json();
  return { enviados, passos, para: enviados.map((e) => e.para), relatorio: corpo.relatorio };
}

const pedido = (mensagem: Record<string, unknown>, msg_id = 1): PedidoDaFila => ({ msg_id, read_ct: 1, mensagem });
const denuncia = () => pedido({ tipo: "denuncia", ocorrencia_id: OCORRENCIA });
const alerta = () => pedido({ tipo: "alerta", codigo: "fila_despacho_parada", valor: 7 });
const decisao = () => pedido({ tipo: "decisao_denuncia", ocorrencia_id: OCORRENCIA });
const social = () => pedido({ tipo: "identidade_social_vinculada", usuario_id: OCORRENCIA, provedor: "apple" });

// ── Sai sempre, e é contado depois ────────────────────────────────────────────

Deno.test("limite: o alerta do servidor sai sem pedir lugar e é contado depois", async () => {
  const r = await rodar({ pedidos: [alerta()], lugar: "sem_lugar" });
  assertEquals(r.passos, ["enviar:alerta", "contar:critico", "concluir"]);
});

Deno.test("limite: a falha da contagem não cala o alerta, e fica o rastro só com o código", async () => {
  const r = await rodar({ pedidos: [alerta()], contar: "falha" });
  assertEquals(r.passos, ["enviar:alerta", "contar:critico", "rastro:falha_contar_email", "concluir"]);
  assertEquals(r.relatorio[0].status, "enviado");
});

Deno.test("limite: a decisão tem prazo, sai mesmo sem lugar e com a contagem quebrada", async () => {
  const r = await rodar({ pedidos: [decisao()], lugar: "sem_lugar", contar: "falha" });
  assert(r.passos.includes("enviar:pessoa"));
  assert(!r.passos.some((p) => p.startsWith("reservar:")));
});

Deno.test("limite: o alerta que o provedor recusa não é contado", async () => {
  const r = await rodar({ pedidos: [alerta()], envio: { ok: false, codigo: "smtp_450", transitorio: true } });
  assert(!r.passos.includes("contar:critico"));
});

// ── Precisa de lugar ──────────────────────────────────────────────────────────

Deno.test("limite: o recibo pede lugar antes de sair; a equipe sai antes e não pede", async () => {
  const r = await rodar({ pedidos: [denuncia()] });
  assertEquals(r.passos, [
    "enviar:equipe",
    "contar:prazo",
    "registrar:equipe",
    "reservar:recibo",
    "enviar:pessoa",
    "registrar:autor",
    "concluir",
  ]);
});

Deno.test("limite: recibo sem lugar espera na fila do dia seguinte, e o da equipe já saiu", async () => {
  const r = await rodar({ pedidos: [denuncia()], lugar: "sem_lugar" });
  assertEquals(r.para, [CASOS]);
  assert(r.passos.includes("adiar"));
  assert(!r.passos.includes("concluir"));
  assertEquals(r.relatorio[0].status, "adiado");
});

Deno.test("limite: sem conseguir pedir lugar, o recibo não sai e não é arquivado", async () => {
  const r = await rodar({ pedidos: [denuncia()], lugar: "falha" });
  assertEquals(r.para, [CASOS]);
  assert(!r.passos.includes("concluir"));
  assert(!r.passos.includes("adiar"));
  assertEquals(r.relatorio[0].status, "pendente");
});

Deno.test("limite: aviso comum sem conseguir pedir lugar também não sai", async () => {
  const r = await rodar({ pedidos: [social()], lugar: "falha" });
  assertEquals(r.enviados.length, 0);
  assert(!r.passos.includes("concluir"));
});

Deno.test("limite: aviso comum sem lugar espera o dia seguinte", async () => {
  const r = await rodar({ pedidos: [social()], lugar: "sem_lugar" });
  assertEquals(r.enviados.length, 0);
  assertEquals(r.passos, ["reservar:comum", "adiar"]);
});

Deno.test("limite: publicada antes da migração, sai como antes", async () => {
  const r = await rodar({ pedidos: [social()], lugar: "sem_a_funcao" });
  assertEquals(r.enviados.length, 1);
});

Deno.test("limite: sem a função de contar no banco, o alerta sai sem deixar rastro de falha", async () => {
  const r = await rodar({ pedidos: [alerta()], contar: "sem_a_funcao" });
  assertEquals(r.passos, ["enviar:alerta", "contar:critico", "concluir"]);
});

Deno.test("limite: recibo vencido não sai, e o pedido se fecha", async () => {
  const r = await rodar({ pedidos: [denuncia()], lugar: "vencido" });
  assertEquals(r.para, [CASOS]);
  assert(r.passos.includes("concluir"));
});

// ── Denúncia de conta que passou do limite ────────────────────────────────────

Deno.test("limite: denúncia acima do limite entra no e-mail junto e não leva recibo", async () => {
  const r = await rodar({ pedidos: [denuncia()], limite: { acima: true } });
  assertEquals(r.enviados.length, 0);
  assertEquals(r.passos, ["juntar", "concluir"]);
});

Deno.test("limite: o primeiro caso urgente do conteúdo sai sozinho e na hora, mesmo acima do limite", async () => {
  const r = await rodar({ pedidos: [denuncia()], limite: { acima: true, urgente: true }, lugar: "sem_lugar" });
  assertEquals(r.para, [CASOS]);
  assert(r.passos.includes("contar:critico"));
  assert(!r.passos.includes("juntar"));
});

Deno.test("limite: repetição urgente do mesmo conteúdo, acima do limite, vai no junto", async () => {
  const r = await rodar({ pedidos: [denuncia()], limite: { acima: true, urgente: true, repetida: true } });
  assertEquals(r.enviados.length, 0);
  assertEquals(r.passos, ["juntar", "concluir"]);
});

Deno.test("limite: urgente dentro do limite sai sozinho, ainda que repetido", async () => {
  const r = await rodar({ pedidos: [denuncia()], limite: { urgente: true, repetida: true } });
  assert(r.para.includes(CASOS));
});

Deno.test("limite: se o junto falha, a equipe recebe o e-mail sozinho", async () => {
  const r = await rodar({ pedidos: [denuncia()], limite: { acima: true }, juntar: "falha" });
  assertEquals(r.para, [CASOS]);
});

Deno.test("limite: sem saber do limite, a equipe recebe como urgente e o autor pede lugar", async () => {
  const r = await rodar({ pedidos: [denuncia()], limite: "falha" });
  assert(r.passos.includes("contar:critico"));
  assert(r.passos.includes("reservar:recibo"));
  assertEquals(r.para, [CASOS, AUTORA]);
});

Deno.test("limite: resposta já pronta é decisão: sai sem pedir lugar, mesmo acima do limite", async () => {
  const r = await rodar({
    pedidos: [denuncia()],
    dados: { equipe_pendente: false, resposta_pronta: "motivo sintético" },
    limite: { acima: true },
    lugar: "sem_lugar",
  });
  assertEquals(r.para, [AUTORA]);
  assertEquals(r.passos.filter((p) => p.startsWith("contar:")), ["contar:prazo"]);
});

Deno.test("limite: a mesma resposta já mandada hoje à conta não sai de novo como decisão", async () => {
  const r = await rodar({
    pedidos: [denuncia()],
    dados: { equipe_pendente: false, resposta_pronta: "motivo sintético" },
    limite: { acima: true, ja_respondida: true },
  });
  assertEquals(r.enviados.length, 0);
});

// ── O texto do e-mail junto ───────────────────────────────────────────────────

Deno.test("limite: o e-mail junto traz quantas, o primeiro prazo e os protocolos", () => {
  const m = alertaParaEquipe("denuncias_juntas", 2, null, {
    quantas: 2,
    prazo: "29/12 14:00",
    protocolos: ["3f2a1b9c", "7e1d0a22"],
  });
  assert(m.texto.includes("Denúncias que passaram do limite de e-mails do dia: 2."));
  assert(m.texto.includes("Primeiro prazo: 29/12 14:00."));
  assert(m.texto.includes("3F2A1B9C") && m.texto.includes("7E1D0A22"));
});
