// O limite diário dos e-mails de aviso, do lado da função: o que sai sempre, o que precisa de lugar e o que espera.
//
//   deno test --allow-all supabase/functions/enviar-email/

import "./test_setup.ts";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";

import { DadosDoEmail, Lugar, PedidoDaFila, processarEnvioEmail, SqlClient } from "./index.ts";
import { Email, ResultadoEnvio } from "./provedor.ts";

const OCORRENCIA = "3f2a1b9c-1111-4000-8000-000000000001";
const CASOS = "casos@frila.test";
const EQUIPE = "equipe@frila.test";
const AUTORA = "ana@frila.test";

interface Cenario {
  pedidos: PedidoDaFila[];
  dados?: Partial<DadosDoEmail>;
  saiSempre?: boolean | "falha";
  lugar?: Lugar | Lugar[] | "falha" | "sem_a_funcao";
  contar?: "falha" | "sem_a_funcao" | "presa";
  envio?: ResultadoEnvio;
}

async function rodar(c: Cenario) {
  const enviados: Email[] = [];
  const passos: string[] = [];
  const falhar = () => Promise.reject(new Error("banco fora: texto que não pode aparecer"));
  const semAFuncao = () => Promise.reject(Object.assign(new Error("não existe"), { code: "42883" }));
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
  let vez = 0;
  const sql: SqlClient = {
    lerFilaEmail: () => Promise.resolve(c.pedidos),
    emailDoAvisoSocial: () => Promise.resolve("titular@frila.test"),
    registrarAvisoSocialEnviado: () => Promise.resolve(),
    dadosDaDecisao: () =>
      Promise.resolve({ modelo: "retirado", para: AUTORA, conteudo: "foto_perfil", regra: "ofensa", motivo: "motivo sintético" }),
    registrarDecisaoEnviada: () => {
      passos.push("registrar:decisao");
      return Promise.resolve();
    },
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
    concluir: (id) => {
      passos.push(`concluir:${id}`);
      return Promise.resolve();
    },
    reciboSaiSempre: () => c.saiSempre === "falha" ? falhar() : Promise.resolve(c.saiSempre ?? false),
    reservarEmail: (_id, destino, classe) => {
      passos.push(`reservar:${destino}:${classe}`);
      if (c.lugar === "falha") return falhar();
      if (c.lugar === "sem_a_funcao") return semAFuncao();
      return Promise.resolve(Array.isArray(c.lugar) ? c.lugar[vez++] : c.lugar ?? "envia");
    },
    devolverLugar: (_id, destino) => {
      passos.push(`devolver:${destino}`);
      return Promise.resolve();
    },
    contarEmail: (classe) => {
      passos.push(`contar:${classe}`);
      if (c.contar === "sem_a_funcao") return semAFuncao();
      if (c.contar === "presa") return new Promise<void>(() => {});
      return c.contar === "falha" ? falhar() : Promise.resolve();
    },
    adiarEmail: (id) => {
      passos.push(`adiar:${id}`);
      return Promise.resolve();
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
      prazoDaContagemMs: 50,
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
const denuncia = (id = 1) => pedido({ tipo: "denuncia", ocorrencia_id: OCORRENCIA }, id);
const alerta = (id = 1) => pedido({ tipo: "alerta", codigo: "fila_despacho_parada", valor: 7 }, id);
const decisao = () => pedido({ tipo: "decisao_denuncia", ocorrencia_id: OCORRENCIA });
const social = (id = 1) => pedido({ tipo: "identidade_social_vinculada", usuario_id: OCORRENCIA, provedor: "apple" }, id);

// ── Sai sempre: registra a entrega, e só depois conta ─────────────────────────

Deno.test("limite: o alerta do servidor sai sem pedir lugar, é registrado e depois contado", async () => {
  const r = await rodar({ pedidos: [alerta()], lugar: "sem_lugar" });
  assertEquals(r.passos, ["enviar:alerta", "concluir:1", "contar:critico"]);
});

Deno.test("limite: a decisão registra a entrega antes de contar", async () => {
  const r = await rodar({ pedidos: [decisao()], lugar: "sem_lugar" });
  assertEquals(r.passos, ["enviar:pessoa", "registrar:decisao", "concluir:1", "contar:prazo"]);
});

Deno.test("limite: contagem presa não atrasa nem deixa sem registro o que vem depois", async () => {
  const inicio = Date.now();
  const r = await rodar({ pedidos: [alerta(1), alerta(2), alerta(3)], contar: "presa" });
  assertEquals(r.passos.filter((p) => p.startsWith("concluir")), ["concluir:1", "concluir:2", "concluir:3"]);
  assert(Date.now() - inicio < 1000, "a resposta esperou a contagem presa");
});

Deno.test("limite: a falha da contagem deixa o rastro só com o código, e o envio vale", async () => {
  const r = await rodar({ pedidos: [alerta()], contar: "falha" });
  assertEquals(r.passos, ["enviar:alerta", "concluir:1", "contar:critico", "rastro:falha_contar_email"]);
  assertEquals(r.relatorio[0].status, "enviado");
});

Deno.test("limite: sem a função de contar no banco, o alerta sai sem rastro de falha", async () => {
  const r = await rodar({ pedidos: [alerta()], contar: "sem_a_funcao" });
  assertEquals(r.passos, ["enviar:alerta", "concluir:1", "contar:critico"]);
});

Deno.test("limite: o alerta que o provedor recusa não é contado", async () => {
  const r = await rodar({ pedidos: [alerta()], envio: { ok: false, codigo: "smtp_450", transitorio: true } });
  assert(!r.passos.includes("contar:critico"));
});

// ── Recibo e aviso comum ──────────────────────────────────────────────────────

Deno.test("limite: a equipe recebe como antes; o recibo pede lugar para o autor", async () => {
  const r = await rodar({ pedidos: [denuncia()], lugar: "envia" });
  assertEquals(r.passos, [
    "enviar:equipe",
    "registrar:equipe",
    "contar:prazo",
    "reservar:autor:recibo",
    "enviar:pessoa",
    "registrar:autor",
    "concluir:1",
  ]);
});

Deno.test("limite: resposta já pronta é decisão: sai sem pedir lugar, seja qual for a anterior", async () => {
  const r = await rodar({
    pedidos: [denuncia()],
    dados: { equipe_pendente: false, resposta_pronta: "motivo sintético" },
    lugar: "sem_lugar",
  });
  assertEquals(r.para, [AUTORA]);
  assert(!r.passos.some((p) => p.startsWith("reservar")));
});

Deno.test("limite: o recibo que sai sempre não pede lugar", async () => {
  const r = await rodar({ pedidos: [denuncia()], saiSempre: true, lugar: "sem_lugar" });
  assertEquals(r.para, [CASOS, AUTORA]);
  assert(!r.passos.some((p) => p.startsWith("reservar")));
});

Deno.test("limite: sem saber se o recibo sai sempre, sai", async () => {
  const r = await rodar({ pedidos: [denuncia()], saiSempre: "falha", lugar: "sem_lugar" });
  assertEquals(r.para, [CASOS, AUTORA]);
});

Deno.test("limite: recibo sem lugar espera na fila, e quem vem atrás segue", async () => {
  const r = await rodar({ pedidos: [denuncia(1), social(2)], lugar: ["sem_lugar", "envia"] });
  assert(r.passos.includes("adiar:1"));
  assert(!r.passos.includes("concluir:1"));
  assert(r.passos.includes("concluir:2"));
  assertEquals(r.relatorio[0].status, "adiado");
});

Deno.test("limite: aviso comum sem lugar espera na fila", async () => {
  const r = await rodar({ pedidos: [social()], lugar: "sem_lugar" });
  assertEquals(r.enviados.length, 0);
  assertEquals(r.passos, ["reservar:titular:comum", "adiar:1"]);
});

Deno.test("limite: outra leitura do mesmo pedido ainda mandando: não manda e não fecha", async () => {
  const r = await rodar({ pedidos: [social()], lugar: "ocupado" });
  assertEquals(r.enviados.length, 0);
  assertEquals(r.passos, ["reservar:titular:comum"]);
  assertEquals(r.relatorio[0].status, "pendente");
});

Deno.test("limite: a tentativa que não sai devolve o lugar", async () => {
  const envio = { ok: false, codigo: "smtp_450", transitorio: true };
  const r = await rodar({ pedidos: [social()], envio });
  assert(r.passos.includes("devolver:titular"));
  const s = await rodar({ pedidos: [denuncia()], dados: { equipe_pendente: false }, envio });
  assert(s.passos.includes("devolver:autor"));
});

Deno.test("limite: sem conseguir pedir lugar, o recibo não sai e não é arquivado", async () => {
  const r = await rodar({ pedidos: [denuncia()], lugar: "falha" });
  assertEquals(r.para, [CASOS]);
  assert(!r.passos.includes("concluir:1") && !r.passos.includes("adiar:1"));
  assertEquals(r.relatorio[0].status, "pendente");
});

Deno.test("limite: publicada antes da migração, sai como antes", async () => {
  const r = await rodar({ pedidos: [social()], lugar: "sem_a_funcao" });
  assertEquals(r.enviados.length, 1);
});

Deno.test("limite: recibo vencido não sai, e o pedido se fecha", async () => {
  const r = await rodar({ pedidos: [denuncia()], lugar: "vencido" });
  assertEquals(r.para, [CASOS]);
  assert(r.passos.includes("concluir:1"));
});
