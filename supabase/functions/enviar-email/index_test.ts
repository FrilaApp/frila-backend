// Testes da Edge Function enviar-email (cartão 7yq1flLG).
//
// O provedor e o banco entram injetados. O que estes testes medem é o comportamento que
// nenhum dos dois portões de SQL alcança: o que vai dentro do e-mail, quem o recebe, e o
// que acontece quando o provedor recusa.
//
//   deno test --allow-all supabase/functions/enviar-email/

import "./test_setup.ts";
import {
  assert,
  assertEquals,
  assertStringIncludes,
} from "jsr:@std/assert@1.0.19";

import {
  caixaDaEquipe,
  caixaDosCasos,
  caixaResponderPara,
  criarSqlClient,
  DadosDoEmail,
  Dependencias,
  LIMITE_PADRAO_EMAIL,
  PedidoDaFila,
  processarEnvioEmail,
  SqlClient,
  TETO_DE_LEITURAS,
  VT_PADRAO_EMAIL,
} from "./index.ts";
import {
  Email,
  classificarErro,
  criarEnvioSmtp,
  lerConfiguracaoSmtp,
  ResultadoEnvio,
  validarDestinatario,
  validarTextoCabecalhoSmtp,
} from "./provedor.ts";
import {
  alertaParaEquipe,
  avisoSemIdentificacao,
  DadosDaDecisao,
  decisaoSobreConteudo,
  ROTULO_DE_AMBIENTE_INVALIDO,
  rotuloDoAmbiente,
  categoria,
  contestacaoParaAutor,
  contestacaoParaEquipe,
  DadosDaOcorrencia,
  denunciaParaAutor,
  denunciaParaEquipe,
  formatarData,
  modeloDe,
  protocoloCurto,
  REGRAS_DA_COMUNIDADE,
  revisaoDespachoParaAutor,
  revisaoDespachoParaEquipe,
} from "./modelos.ts";

const SEGREDO = "segredo-de-teste";
const EQUIPE = "equipe@frila.test";
const CASOS = "casos@frila.test";
const RESPONDER = "resposta@frila.test";
const SUPORTE = "suporte@frilabr.com";
const OCORRENCIA = "3f2a1b9c-1111-4000-8000-000000000001";
const ABERTURA_PROTOCOLO =
  "Olá! Este e-mail é da equipe do Frila e trata do protocolo 3F2A1B9C. Se puder, leia os detalhes abaixo em um lugar reservado.";
const ABERTURA_PUBLICOU = "Olá! Este e-mail é da equipe do Frila e trata de um conteúdo seu no aplicativo. Os detalhes estão logo abaixo.";

// O relato nunca é devolvido por `privado.dados_do_email`; a constante existe para os
// testes procurarem por ela em cada corpo enviado.
const RELATO = "O gerente gritou comigo na frente dos clientes e me mandou embora.";

function dados(sobrepor: Partial<DadosDoEmail> = {}): DadosDoEmail {
  return {
    ocorrencia_id: OCORRENCIA,
    tipo: "denuncia",
    motivo: "assedio",
    criada_em: "2026-09-29T14:00:00+00:00",
    prazo_resposta_ate: "2026-10-06",
    alvo_tipo: "estabelecimento",
    equipe_pendente: true,
    autor_pendente: true,
    autor_email: "ana@frila.test",
    tentativas: 0,
    ...sobrepor,
  };
}

interface Espiao {
  sql: SqlClient;
  enviados: Email[];
  registrados: Array<{ ocorrencia: string; destino: string; prazo: string | null }>;
  falhas: Array<{ ocorrencia: string; codigo: string }>;
  // bB0tV5R8: o que foi gravado em `privado.falha_execucao` e a ordem em relação ao arquivamento.
  falhasOperacionais: string[];
  ordem: string[];
  arquivados: number[];
}

function espiao(
  pedidos: PedidoDaFila[],
  d: DadosDoEmail | null = dados(),
): Espiao {
  const enviados: Email[] = [];
  const registrados: Espiao["registrados"] = [];
  const falhas: Espiao["falhas"] = [];
  const arquivados: number[] = [];
  const falhasOperacionais: string[] = [];
  const ordem: string[] = [];

  const sql: SqlClient = {
    reciboPodeSair: () => Promise.resolve(true),
    anotarReciboForaDoLimite: () => Promise.resolve(),
    deixarParaOJunto: () => Promise.resolve(false),
    listaDoJunto: () => Promise.resolve([]),
    juntoEnviado: () => Promise.resolve(),
    lerFilaEmail: () => Promise.resolve(pedidos),
    emailDoAvisoSocial: () => Promise.resolve(null),
    registrarAvisoSocialEnviado: () => Promise.resolve(),
    dadosDaDecisao: () => Promise.resolve(null),
    registrarDecisaoEnviada: () => Promise.resolve(),
    confirmarDecisoes: () => Promise.resolve(),
    confirmarAvisoDeApagamento: (codigo) => {
      ordem.push(`confirmar:${codigo}`);
      return Promise.resolve();
    },
    dadosDoEmail: () => Promise.resolve(d),
    registrarEnviado: (ocorrencia, destino, prazo) => {
      registrados.push({ ocorrencia, destino, prazo });
      return Promise.resolve();
    },
    registrarFalha: (ocorrencia, codigo) => {
      falhas.push({ ocorrencia, codigo });
      return Promise.resolve(falhas.length);
    },
    registrarFalhaOperacional: (codigo) => {
      falhasOperacionais.push(codigo);
      ordem.push(`falha_operacional:${codigo}`);
      return Promise.resolve();
    },
    concluir: (msgId) => {
      arquivados.push(msgId);
      ordem.push(`concluir:${msgId}`);
      return Promise.resolve();
    },
  };

  return { sql, enviados, registrados, falhas, falhasOperacionais, ordem, arquivados };
}

function pedido(sobrepor: Partial<PedidoDaFila> = {}): PedidoDaFila {
  return {
    msg_id: 1,
    read_ct: 1,
    mensagem: { tipo: "denuncia", ocorrencia_id: OCORRENCIA },
    ...sobrepor,
  };
}

function requisicao(corpo: unknown = {}): Request {
  return new Request("http://localhost/enviar-email", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO,
    },
    body: JSON.stringify(corpo),
  });
}

function chamar(
  e: Espiao,
  enviar: (email: Email) => Promise<ResultadoEnvio>,
  extras: Partial<Dependencias> = { caixaDaEquipe: EQUIPE, caixaDosCasos: CASOS },
): Promise<Response> {
  return processarEnvioEmail(requisicao(), {
    agendadorSecret: SEGREDO,
    ...extras,
    sqlClient: e.sql,
    enviar: (email) => {
      e.enviados.push(email);
      return enviar(email);
    },
  });
}

const sucesso = () => Promise.resolve<ResultadoEnvio>({ ok: true });

// ── Critério 1: a denúncia chega à caixa da equipe com protocolo e prazo ──────

Deno.test("7yq1flLG 1: a denúncia vai para a caixa da equipe com protocolo e prazo", async () => {
  const e = espiao([pedido()]);
  const res = await chamar(e, sucesso);
  assertEquals(res.status, 200);

  const paraEquipe = e.enviados.find((m) => m.para === CASOS);
  assert(paraEquipe, "nenhum e-mail foi para a caixa da equipe");
  assertStringIncludes(paraEquipe.texto, OCORRENCIA);
  assertStringIncludes(paraEquipe.texto, "Prazo: até 24 horas da abertura");
  assertStringIncludes(paraEquipe.assunto, "3F2A1B9C");
  assertStringIncludes(paraEquipe.assunto, "até 24 horas");
  assert(!(paraEquipe.assunto + paraEquipe.texto).includes("06/10/2026"), "a data de 5 dias úteis não sai no e-mail da equipe");
});

// ── Critério 2: quem denunciou recebe o protocolo ─────────────────────────────

Deno.test("7yq1flLG 2: quem abriu a denúncia recebe o protocolo por e-mail", async () => {
  const e = espiao([pedido()]);
  await chamar(e, sucesso, { caixaDaEquipe: EQUIPE, caixaDosCasos: CASOS, caixaResponderPara: RESPONDER });

  const paraAutor = e.enviados.find((m) => m.para === "ana@frila.test");
  assert(paraAutor, "o autor não recebeu e-mail");
  assertStringIncludes(paraAutor.texto, OCORRENCIA);
  assert(!paraAutor.texto.includes("06/10/2026"), "o e-mail de quem denuncia não traz data de resposta");
  // A Equipe Frila só responde por e-mail: a resposta tem de cair na caixa de
  // atendimento (EMAIL_RESPONDER_PARA), e nunca no destino interno (EMAIL_EQUIPE e EMAIL_CASOS).
  assertEquals(paraAutor.responderPara, RESPONDER);

  assertEquals(e.registrados.map((r) => r.destino).sort(), ["autor", "equipe"]);
  assertEquals(e.arquivados, [1], "o pedido só é arquivado com os dois e-mails enviados");
});

// ── Critério 3: o corpo não passa pelo banco, e o relato não passa pelo e-mail ─

Deno.test("7yq1flLG 3: o relato não entra em nenhum corpo de e-mail (RN15)", async () => {
  const e = espiao([pedido()]);
  await chamar(e, sucesso);

  assert(e.enviados.length > 0, "nada foi enviado");
  for (const m of e.enviados) {
    assert(
      !m.texto.includes(RELATO) && !m.assunto.includes(RELATO),
      `o relato apareceu no e-mail para ${m.para}`,
    );
  }
  // O e-mail da equipe também não leva o endereço de quem denunciou.
  const paraEquipe = e.enviados.find((m) => m.para === CASOS)!;
  assert(
    !paraEquipe.texto.includes("ana@frila.test"),
    "o e-mail da equipe vazou o endereço de quem denunciou",
  );
});

Deno.test("7yq1flLG 3: o que é gravado no banco é instante e prazo, nunca o corpo", async () => {
  const e = espiao([pedido()]);
  await chamar(e, sucesso);

  for (const r of e.registrados) {
    assertEquals(r.ocorrencia, OCORRENCIA);
    assertEquals(r.prazo, "2026-10-06");
    // A assinatura de `registrar_email_enviado` não tem por onde receber um corpo: o
    // que o cliente manda é exatamente ocorrência, destino e prazo.
    assertEquals(Object.keys(r).sort(), ["destino", "ocorrencia", "prazo"]);
  }
});

// ── Critério 4: a falha do provedor é reenviada ───────────────────────────────

Deno.test("7yq1flLG 4: falha transitória não arquiva o pedido — ele volta à fila", async () => {
  const e = espiao([pedido({ read_ct: 1 })]);
  const res = await chamar(e, () =>
    Promise.resolve({ ok: false, codigo: "smtp_451", transitorio: true }));

  const corpo = await res.json();
  assertEquals(corpo.relatorio[0].status, "pendente");
  assertEquals(e.arquivados, [], "o pedido foi arquivado e a denúncia se perdeu");
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "smtp_451" }]);
  assertEquals(e.registrados, [], "nada foi registrado como enviado");
});

Deno.test("7yq1flLG 4: a retentativa manda só o que faltou", async () => {
  // Segunda leitura do mesmo pedido: a equipe já recebeu na primeira.
  const e = espiao(
    [pedido({ read_ct: 2 })],
    dados({ equipe_pendente: false, autor_pendente: true }),
  );
  await chamar(e, sucesso);

  assertEquals(e.enviados.length, 1, "o e-mail da equipe foi mandado duas vezes");
  assertEquals(e.enviados[0].para, "ana@frila.test");
  assertEquals(e.registrados.map((r) => r.destino), ["autor"]);
  assertEquals(e.arquivados, [1]);
});

Deno.test("7yq1flLG 4: o teto de leituras arquiva o pedido em vez de insistir para sempre", async () => {
  const e = espiao([pedido({ read_ct: TETO_DE_LEITURAS })]);
  const res = await chamar(e, () =>
    Promise.resolve({ ok: false, codigo: "smtp_451", transitorio: true }));

  const corpo = await res.json();
  assertEquals(corpo.relatorio[0].status, "arquivado");
  assertEquals(corpo.relatorio[0].detalhe, "teto_de_leituras_excedido");
  assertEquals(e.arquivados, [1]);
});

Deno.test("7yq1flLG 4: erro definitivo do provedor arquiva sem gastar as cinco leituras", async () => {
  const e = espiao([pedido({ read_ct: 1 })]);
  const res = await chamar(e, () =>
    Promise.resolve({ ok: false, codigo: "smtp_550", transitorio: false }));

  const corpo = await res.json();
  assertEquals(corpo.relatorio[0].status, "arquivado");
  assertEquals(corpo.relatorio[0].detalhe, "smtp_550");
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "smtp_550" }]);
});

Deno.test("7yq1flLG 4: a equipe recebeu e o autor falhou — só o autor é retentado", async () => {
  const e = espiao([pedido({ read_ct: 1 })]);
  await chamar(e, (m) =>
    m.para === CASOS
      ? Promise.resolve({ ok: true })
      : Promise.resolve({ ok: false, codigo: "smtp_451", transitorio: true }));

  assertEquals(e.registrados.map((r) => r.destino), ["equipe"]);
  assertEquals(e.arquivados, [], "o pedido precisa voltar para mandar o protocolo");
});

// ── Critério 5: os modelos ────────────────────────────────────────────────────

Deno.test("7yq1flLG 5: os textos saem dos modelos, e não do consumidor", async () => {
  const e = espiao([pedido()]);
  await chamar(e, sucesso);

  const d = dados();
  const equipe = denunciaParaEquipe(d);
  const autor = denunciaParaAutor(d);

  const enviadoEquipe = e.enviados.find((m) => m.para === CASOS)!;
  const enviadoAutor = e.enviados.find((m) => m.para === "ana@frila.test")!;

  assertEquals(enviadoEquipe.assunto, equipe.assunto);
  assertEquals(enviadoEquipe.texto, equipe.texto);
  assertEquals(enviadoAutor.assunto, autor.assunto);
  assertEquals(enviadoAutor.texto, autor.texto);
});

Deno.test("modelos: o e-mail interno diz a vaga, ou que não há, e o e-mail de quem denunciou não muda", () => {
  const vaga = { id: "c0000000-0000-4000-8000-000000000040", funcao: "garçom", inicio_em: "2026-10-02T21:00:00+00:00", casa: "Casa\nSintética" };
  const comVaga = denunciaParaEquipe(dados({ vaga }));
  assertStringIncludes(comVaga.texto, "Vaga: garçom · 02/10/2026 às 18:00 · casa Casa Sintética\n");
  assertStringIncludes(comVaga.texto, `Id da vaga: ${vaga.id}`);
  assert(!comVaga.assunto.includes("Casa"), "a casa não vai no assunto");
  const semVaga = denunciaParaEquipe(dados({ casa_id: "c0000000-0000-4000-8000-000000000030" }));
  assertStringIncludes(semVaga.texto, "Não ligada a uma vaga.\nVagas da casa: ./scripts/moderar.sh <banco> vagas c0000000-0000-4000-8000-000000000030");
  // Contra um profissional o banco não manda nem vaga nem casa.
  assert(!/Vaga|vaga/.test(denunciaParaEquipe(dados({ alvo_tipo: "profissional" })).texto));
  assertEquals(denunciaParaAutor(dados({ vaga })).texto, denunciaParaAutor(dados()).texto);
});

Deno.test("modelos: a categoria da denúncia vem do enum, e motivo fora dele não é interpolado", () => {
  assertEquals(categoria("assedio"), "Assédio");
  assertEquals(categoria("risco_seguranca"), "Risco à segurança");
  // `contestacao` e `suporte` gravam texto livre em `motivo`: ele não vira assunto.
  assertEquals(categoria("o gerente disse que eu não servia"), "Não classificado");
});

Deno.test("modelos: o protocolo curto é o prefixo do id, e o corpo leva o id inteiro", () => {
  assertEquals(protocoloCurto(OCORRENCIA), "3F2A1B9C");
  assertStringIncludes(denunciaParaAutor(dados()).texto, OCORRENCIA);
});

Deno.test("modelos: a data do prazo é lida como data, e não como instante em UTC", () => {
  // `new Date('2026-10-06').toLocaleDateString('pt-BR')` devolve 05/10 em UTC−3: o
  // prazo comunicado sairia um dia mais curto do que o que o banco calculou.
  assertEquals(formatarData("2026-10-06"), "06/10/2026");
  assertEquals(formatarData("2026-09-29T14:00:00+00:00"), "29/09/2026");
});

Deno.test("modelos: a contestação tem modelo próprio nos dois destinos (RF24)", () => {
  const d = dados({ tipo: "contestacao", motivo: "suspensão indevida" });
  const equipe = modeloDe("contestacao", "equipe", d)!;
  const autor = modeloDe("contestacao", "autor", d)!;
  assertStringIncludes(equipe.assunto, "Contestação");
  assertStringIncludes(autor.assunto, "contestação");
  assertStringIncludes(equipe.texto, OCORRENCIA);
  // O texto da contestação é de quem escreveu: não sai por e-mail.
  assert(!equipe.texto.includes("suspensão indevida"));
});

Deno.test("modelos: a revisao_despacho tem modelo próprio nos dois destinos (RF27, LGPD art. 20)", () => {
  const d = dados({ tipo: "revisao_despacho", motivo: "revisao_despacho" });
  const equipe = modeloDe("revisao_despacho", "equipe", d)!;
  const autor = modeloDe("revisao_despacho", "autor", d)!;
  assert(equipe, "modelo de revisao_despacho para equipe não deve ser nulo");
  assert(autor, "modelo de revisao_despacho para autor não deve ser nulo");
  assertStringIncludes(equipe.assunto, "revisão de despacho");
  assertStringIncludes(equipe.assunto, "3F2A1B9C");
  assertStringIncludes(equipe.assunto, "06/10/2026");
  assertStringIncludes(equipe.texto, OCORRENCIA);
  assertStringIncludes(equipe.texto, "5 dias úteis");
  assertStringIncludes(equipe.texto, "LGPD art. 20");
  assertStringIncludes(autor.assunto, "3F2A1B9C");
  assertStringIncludes(autor.assunto, "revisão foi recebido");
  assertStringIncludes(autor.texto, OCORRENCIA);
  assertStringIncludes(autor.texto, "5 dias úteis");
  assertStringIncludes(autor.texto, "06/10/2026");
  // O relato não vai por e-mail (RN15)
  assert(!equipe.texto.includes(RELATO));
  assert(!autor.texto.includes(RELATO));
});

Deno.test("eaWhDeym: pedido de revisao_despacho na fila envia e-mail à equipe e ao autor e registra envio", async () => {
  const e = espiao(
    [pedido({ mensagem: { tipo: "revisao_despacho", ocorrencia_id: OCORRENCIA } })],
    dados({ tipo: "revisao_despacho" }),
  );
  const res = await chamar(e, sucesso);
  assertEquals(res.status, 200);

  const paraEquipe = e.enviados.find((m) => m.para === CASOS);
  const paraAutor = e.enviados.find((m) => m.para === "ana@frila.test");
  assert(paraEquipe, "equipe deve receber e-mail de revisao_despacho");
  assert(paraAutor, "autor deve receber e-mail de revisao_despacho");
  assertStringIncludes(paraEquipe.assunto, "3F2A1B9C");
  assertStringIncludes(paraAutor.assunto, "3F2A1B9C");
  assertStringIncludes(paraEquipe.texto, "5 dias úteis");
  assertStringIncludes(paraAutor.texto, "5 dias úteis");
  assertEquals(e.registrados.map((r) => r.destino).sort(), ["autor", "equipe"]);
  assertEquals(e.arquivados, [1]);
});

Deno.test("modelos: tipo sem modelo devolve null, e o consumidor não inventa e-mail", () => {
  assertEquals(modeloDe("suporte", "equipe", dados()), null);
});

Deno.test("7yq1flLG: tipo sem modelo é arquivado com o código visível na ocorrência", async () => {
  const e = espiao([pedido({ mensagem: { tipo: "suporte", ocorrencia_id: OCORRENCIA } })]);
  const res = await chamar(e, sucesso);
  const corpo = await res.json();

  assertEquals(corpo.relatorio[0].detalhe, "tipo_desconhecido");
  assertEquals(e.enviados, [], "um tipo sem modelo não pode gerar e-mail");
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "tipo_desconhecido" }]);
});

// ── O alerta do monitoramento (o motivo de a fila sair primeiro) ──────────────

Deno.test("alerta: vai só para a equipe, com código e valor, sem texto livre", async () => {
  const e = espiao([
    pedido({ mensagem: { tipo: "alerta", codigo: "fila_despacho_parada", valor: 42 } }),
  ]);
  await chamar(e, sucesso);

  assertEquals(e.enviados.length, 1);
  assertEquals(e.enviados[0].para, EQUIPE);
  assertEquals(e.enviados[0].assunto, alertaParaEquipe("fila_despacho_parada", 42).assunto);
  assertStringIncludes(e.enviados[0].texto, "42");
  assertEquals(e.arquivados, [1]);
});

// ── O ambiente no alerta (B-113): o Prod não muda, o resto se identifica ──────

Deno.test("ambiente: sem AMBIENTE_FRILA (Prod) o assunto e o texto são os de sempre", () => {
  const m = alertaParaEquipe("moderacao_vencida", 2, rotuloDoAmbiente(""));
  assertEquals(m.assunto, "[Frila] Alerta: moderacao_vencida");
  assertEquals(m.assunto, alertaParaEquipe("moderacao_vencida", 2).assunto);
  assertEquals(m.texto.includes("Ambiente:"), false);
  assertEquals(rotuloDoAmbiente("   "), null);
  assertEquals(rotuloDoAmbiente("prod"), null);
  assertEquals(rotuloDoAmbiente("PROD"), null);
});

Deno.test("ambiente: DEV entra no assunto e no corpo, só o código e o valor seguem", () => {
  const m = alertaParaEquipe("moderacao_vencida", 2, rotuloDoAmbiente("dev"));
  assertEquals(m.assunto, "[Frila DEV] Alerta: moderacao_vencida");
  assertStringIncludes(m.texto, "Ambiente: DEV");
  assertStringIncludes(m.texto, "Valor: 2");
});

Deno.test("ambiente: valor com espaço, quebra de linha ou comprimento demais não vira cabeçalho", () => {
  for (const ruim of ["dev\r\nBcc: x@y.z", "de v", "a".repeat(21), "dev;", "dév"]) {
    const rotulo = rotuloDoAmbiente(ruim);
    assertEquals(rotulo, ROTULO_DE_AMBIENTE_INVALIDO, `valor ${JSON.stringify(ruim)}`);
    const m = alertaParaEquipe("erro_5xx", 1, rotulo);
    assertEquals(m.assunto, `[Frila ${ROTULO_DE_AMBIENTE_INVALIDO}] Alerta: erro_5xx`);
  }
});

Deno.test("alerta: a função lê AMBIENTE_FRILA do ambiente e rotula o e-mail que sai", async () => {
  const antes = Deno.env.get("AMBIENTE_FRILA");
  try {
    Deno.env.set("AMBIENTE_FRILA", "DEV");
    const comRotulo = espiao([
      pedido({ mensagem: { tipo: "alerta", codigo: "moderacao_vencida", valor: 2 } }),
    ]);
    await chamar(comRotulo, sucesso);
    assertEquals(comRotulo.enviados.length, 1);
    assertEquals(comRotulo.enviados[0].assunto, "[Frila DEV] Alerta: moderacao_vencida");
    assertStringIncludes(comRotulo.enviados[0].texto, "Ambiente: DEV");

    Deno.env.delete("AMBIENTE_FRILA");
    const semRotulo = espiao([
      pedido({ mensagem: { tipo: "alerta", codigo: "moderacao_vencida", valor: 2 } }),
    ]);
    await chamar(semRotulo, sucesso);
    assertEquals(semRotulo.enviados[0].assunto, "[Frila] Alerta: moderacao_vencida");
  } finally {
    if (antes === undefined) Deno.env.delete("AMBIENTE_FRILA");
    else Deno.env.set("AMBIENTE_FRILA", antes);
  }
});

Deno.test("alerta: código fora de snake_case é recusado sem enviar nada (RN15)", async () => {
  const e = espiao([
    pedido({ mensagem: { tipo: "alerta", codigo: "ana@frila.test caiu" } }),
  ]);
  const res = await chamar(e, sucesso);
  const corpo = await res.json();

  assertEquals(corpo.relatorio[0].detalhe, "codigo_invalido");
  assertEquals(e.enviados, []);
});

// ── A ocorrência que sumiu, e o pedido sem id ────────────────────────────────

Deno.test("pedido sem ocorrência no banco é arquivado em vez de tentar para sempre", async () => {
  const e = espiao([pedido()], null);
  const res = await chamar(e, sucesso);
  const corpo = await res.json();

  assertEquals(corpo.relatorio[0].detalhe, "ocorrencia_inexistente");
  assertEquals(e.enviados, []);
  assertEquals(e.arquivados, [1]);
});

Deno.test("conta anonimizada não recebe protocolo, e a equipe recebe assim mesmo (RF25)", async () => {
  const e = espiao(
    [pedido()],
    dados({ autor_pendente: false, autor_email: null }),
  );
  await chamar(e, sucesso);

  assertEquals(e.enviados.map((m) => m.para), [CASOS]);
  assertEquals(e.registrados.map((r) => r.destino), ["equipe"]);
  assertEquals(e.arquivados, [1]);
});

// ── A porta ───────────────────────────────────────────────────────────────────

Deno.test("porta: sem o segredo do agendador responde 401 e não lê a fila", async () => {
  const e = espiao([pedido()]);
  const req = new Request("http://localhost/enviar-email", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: "{}",
  });
  const res = await processarEnvioEmail(req, {
    agendadorSecret: SEGREDO,
    sqlClient: e.sql,
    enviar: sucesso,
  });
  assertEquals(res.status, 401);
  assertEquals(e.enviados, []);
});

Deno.test("porta: GET responde 405", async () => {
  const res = await processarEnvioEmail(
    new Request("http://localhost/enviar-email", { method: "GET" }),
    { agendadorSecret: SEGREDO, enviar: sucesso },
  );
  assertEquals(res.status, 405);
});

Deno.test("porta: sem provedor configurado responde 500 e deixa a fila intacta", async () => {
  const anterior = Deno.env.get("SMTP_HOST");
  Deno.env.delete("SMTP_HOST");
  try {
    const e = espiao([pedido()]);
    const res = await processarEnvioEmail(requisicao(), {
      agendadorSecret: SEGREDO,
      sqlClient: e.sql,
    });
    assertEquals(res.status, 500);
    assertEquals((await res.json()).erro, "provedor_de_email_nao_configurado");
    assertEquals(e.arquivados, []);
  } finally {
    if (anterior) Deno.env.set("SMTP_HOST", anterior);
  }
});

Deno.test("porta: fila vazia responde 200 sem enviar nada", async () => {
  const e = espiao([]);
  const res = await chamar(e, sucesso);
  assertEquals(res.status, 200);
  assertEquals((await res.json()).processados, 0);
});

// ── A classificação do erro do provedor ──────────────────────────────────────

Deno.test("provedor: 4xx é transitório, 5xx não é, e nenhum dos dois guarda a mensagem", () => {
  const a = classificarErro(new Error("451 4.3.0 Try again later"));
  assertEquals(a, { codigo: "smtp_451", transitorio: true });

  const b = classificarErro(new Error("550 5.1.1 <ana@frila.test>: user unknown"));
  assertEquals(b, { codigo: "smtp_550", transitorio: false });
  // O código que vai ao banco não tem como conter o endereço: só dígitos e `smtp_`.
  assert(/^[a-z0-9_]{1,60}$/.test(b.codigo));

  assertEquals(classificarErro(new Error("ECONNREFUSED")).transitorio, true);
  assertEquals(
    classificarErro(new Error("535 authentication failed")).codigo,
    "falha_de_autenticacao",
  );
  assertEquals(classificarErro("qualquer coisa"), {
    codigo: "erro_nao_classificado",
    transitorio: true,
  });
});

Deno.test("provedor: todo código classificado cabe no CHECK de ocorrencia.email_ultimo_erro", () => {
  const amostras: unknown[] = [
    new Error("451 4.3.0 Try again later"),
    new Error("550 5.1.1 <ana@frila.test>: user unknown"),
    new Error("ECONNREFUSED"),
    new Error("authentication failed for user ana@frila.test"),
    new Error("algo completamente inesperado com acento à ü"),
    "",
    null,
  ];
  for (const a of amostras) {
    const { codigo } = classificarErro(a);
    assert(
      /^[a-z0-9_]{1,60}$/.test(codigo),
      `o código ${JSON.stringify(codigo)} seria recusado pelo banco`,
    );
  }
});

Deno.test("criarSqlClient exige DATABASE_URL em vez de silenciosamente não gravar", () => {
  const url = Deno.env.get("DATABASE_URL");
  const supa = Deno.env.get("SUPABASE_DB_URL");
  Deno.env.delete("DATABASE_URL");
  Deno.env.delete("SUPABASE_DB_URL");
  try {
    let lancou = false;
    try {
      criarSqlClient({});
    } catch {
      lancou = true;
    }
    assert(lancou, "criarSqlClient aceitou ficar sem banco");
  } finally {
    if (url) Deno.env.set("DATABASE_URL", url);
    if (supa) Deno.env.set("SUPABASE_DB_URL", supa);
  }
});

Deno.test("lerConfiguracaoSmtp retorna null quando host ou remetente estão ausentes", () => {
  const envOriginal = {
    host: Deno.env.get("SMTP_HOST"),
    remetente: Deno.env.get("EMAIL_REMETENTE"),
    sender: Deno.env.get("SMTP_SENDER"),
  };

  try {
    Deno.env.delete("SMTP_HOST");
    Deno.env.delete("EMAIL_REMETENTE");
    Deno.env.delete("SMTP_SENDER");
    assertEquals(lerConfiguracaoSmtp(), null);

    Deno.env.set("SMTP_HOST", "smtp.teste.com");
    assertEquals(lerConfiguracaoSmtp(), null);
  } finally {
    if (envOriginal.host) Deno.env.set("SMTP_HOST", envOriginal.host);
    else Deno.env.delete("SMTP_HOST");
    if (envOriginal.remetente) Deno.env.set("EMAIL_REMETENTE", envOriginal.remetente);
    else Deno.env.delete("EMAIL_REMETENTE");
    if (envOriginal.sender) Deno.env.set("SMTP_SENDER", envOriginal.sender);
    else Deno.env.delete("SMTP_SENDER");
  }
});

Deno.test("lerConfiguracaoSmtp configura TLS, portas e credenciais corretamente", () => {
  const envOriginal = {
    host: Deno.env.get("SMTP_HOST"),
    remetente: Deno.env.get("EMAIL_REMETENTE"),
    sender: Deno.env.get("SMTP_SENDER"),
    port: Deno.env.get("SMTP_PORT"),
    tls: Deno.env.get("SMTP_TLS"),
    user: Deno.env.get("SMTP_USER"),
    pass: Deno.env.get("SMTP_PASS"),
  };

  try {
    Deno.env.set("SMTP_HOST", "smtp.frila.test");
    Deno.env.delete("EMAIL_REMETENTE");
    Deno.env.set("SMTP_SENDER", "remetente-fallback@frila.test");
    Deno.env.set("SMTP_USER", "usuario-teste");
    Deno.env.set("SMTP_PASS", "senha-teste");

    // Porta padrão 587 (sem porta definida)
    Deno.env.delete("SMTP_PORT");
    Deno.env.delete("SMTP_TLS");
    let cfg = lerConfiguracaoSmtp();
    assertEquals(cfg?.host, "smtp.frila.test");
    assertEquals(cfg?.remetente, "remetente-fallback@frila.test");
    assertEquals(cfg?.porta, 587);
    assertEquals(cfg?.tls, false);
    assertEquals(cfg?.usuario, "usuario-teste");
    assertEquals(cfg?.senha, "senha-teste");

    // Porta 465 ativa TLS implícito
    Deno.env.set("SMTP_PORT", "465");
    cfg = lerConfiguracaoSmtp();
    assertEquals(cfg?.porta, 465);
    assertEquals(cfg?.tls, true);

    // SMTP_TLS=0 desativa TLS mesmo em 465 (ex: Mailpit local)
    Deno.env.set("SMTP_TLS", "0");
    cfg = lerConfiguracaoSmtp();
    assertEquals(cfg?.tls, false);
  } finally {
    for (const [k, v] of Object.entries({
      SMTP_HOST: envOriginal.host,
      EMAIL_REMETENTE: envOriginal.remetente,
      SMTP_SENDER: envOriginal.sender,
      SMTP_PORT: envOriginal.port,
      SMTP_TLS: envOriginal.tls,
      SMTP_USER: envOriginal.user,
      SMTP_PASS: envOriginal.pass,
    })) {
      if (v !== undefined) Deno.env.set(k, v);
      else Deno.env.delete(k);
    }
  }
});

Deno.test("classificarErro classifica timeouts, reset e mensagens de sucesso SMTP", () => {
  assertEquals(classificarErro(new Error("ETIMEDOUT")).codigo, "falha_de_conexao");
  assertEquals(classificarErro(new Error("connection reset by peer")).transitorio, true);
  assertEquals(classificarErro(new Error("connection closed")).transitorio, true);
  assertEquals(classificarErro(new Error("250 Message accepted")).codigo, "smtp_250");
  assertEquals(classificarErro(new Error("250 Message accepted")).transitorio, false);
});

// ── Auditoria de Privacidade (RN15, LGPD) ────────────────────────────────────

Deno.test("RN15 / LGPD: modelos de e-mail nunca vazam relato, telefone ou CPF, e e-mail do autor não entra no assunto", () => {
  const mockDados: DadosDaOcorrencia = {
    ocorrencia_id: "c1000000-0000-4000-8000-000000000001",
    tipo: "denuncia",
    motivo: "assedio",
    criada_em: "2026-10-01T14:30:00Z",
    prazo_resposta_ate: "2026-10-08",
    alvo_tipo: "profissional",
  };

  const regexCpf = /\b\d{3}\.\d{3}\.\d{3}-\d{2}\b/;
  const regexTelefone = /(?:\+55\s*)?(?:\([1-9]{2}\)\s*|[1-9]{2}\s+)(?:9\d{4}|\d{4})[- ]\d{4}/;

  const modelos = [
    denunciaParaEquipe(mockDados),
    denunciaParaAutor(mockDados),
    contestacaoParaEquipe(mockDados),
    contestacaoParaAutor(mockDados),
    revisaoDespachoParaEquipe(mockDados),
    revisaoDespachoParaAutor(mockDados),
    alertaParaEquipe("erro_5xx", 12),
  ];

  for (const m of modelos) {
    // 1. Assunto nunca traz e-mail
    assert(!m.assunto.includes("@"), `Assunto contém e-mail: ${m.assunto}`);
    // 2. Nem assunto nem corpo contêm telefone
    assert(!regexTelefone.test(m.assunto), `Assunto contém telefone: ${m.assunto}`);
    assert(!regexTelefone.test(m.texto), `Texto contém telefone: ${m.texto}`);
    // 3. Nem assunto nem corpo contêm CPF
    assert(!regexCpf.test(m.assunto), `Assunto contém CPF: ${m.assunto}`);
    assert(!regexCpf.test(m.texto), `Texto contém CPF: ${m.texto}`);
  }

  // Garante que o texto de denúncia avisa expressamente que o relato não vai por e-mail
  const equipeMsg = denunciaParaEquipe(mockDados);
  assert(
    equipeMsg.texto.includes("O relato não vai por e-mail"),
    "denúncia para equipe deve afirmar expressamente a ausência do relato por e-mail (RN15)",
  );
  assert(
    !equipeMsg.texto.includes("Maria"),
    "denúncia para equipe não pode inventar nomes civis",
  );
});

Deno.test("prRWMvWj: os modelos que não são de denúncia não prometem 24h e trazem prazos de 5 dias úteis e 15 dias corridos", () => {
  const d = dados();
  const contAutor = contestacaoParaAutor(d);
  const revEquipe = revisaoDespachoParaEquipe(d);
  const revAutor = revisaoDespachoParaAutor(d);

  for (const m of [contAutor, revEquipe, revAutor]) {
    assert(!m.assunto.toLowerCase().includes("24h") && !m.assunto.toLowerCase().includes("24 h"), `Assunto contém 24h: ${m.assunto}`);
    assert(!m.texto.toLowerCase().includes("24h") && !m.texto.toLowerCase().includes("24 h"), `Texto contém 24h: ${m.texto}`);
  }

  assertStringIncludes(contAutor.texto, "5 dias úteis");
  assertStringIncludes(contAutor.texto, "15 dias corridos");
  assertStringIncludes(revEquipe.texto, "5 dias úteis");
  assertStringIncludes(revAutor.texto, "5 dias úteis");
});

// O modelo sabe o motivo, mas não se a denúncia tem foto, e com foto o prazo é de 24 horas em qualquer motivo. Por isso o e-mail
// diz a regra inteira e não calcula data nenhuma.
Deno.test("denúncia, para quem denuncia: a regra dos prazos por extenso, sem data de resposta", async () => {
  const PRAZOS =
    "Analisamos em até 24 horas as denúncias de foto, de risco à segurança, de assédio e de discriminação; as demais, em até 5 dias úteis. " +
    "Guarde o protocolo: é por ele que acompanhamos o caso.";

  for (const motivo of ["assedio", "discriminacao", "risco_seguranca", "outro"]) {
    const m = denunciaParaAutor(dados({ motivo }));
    assertStringIncludes(m.texto, PRAZOS);
    assertStringIncludes(m.texto, `Protocolo: ${OCORRENCIA}`);
    assertStringIncludes(m.texto, "procure a autoridade policial");
    assert(!/\d{2}\/\d{2}\/\d{4}/.test(m.assunto + m.texto), `${motivo}: o e-mail não traz data`);
    assert(!m.texto.includes("Prazo de resposta"), `${motivo}: nem promete dia`);
    assert(!m.texto.includes("15 dias corridos") && !m.texto.includes("triagem"), `${motivo}: nem o texto anterior`);
  }

  // O mesmo texto é o que sai pela fila.
  const e = espiao([pedido()], dados());
  assertEquals((await chamar(e, sucesso)).status, 200);
  const enviado = e.enviados.find((m) => m.para === "ana@frila.test");
  assert(enviado, "quem denunciou recebe o e-mail");
  assertStringIncludes(enviado.texto, PRAZOS);
});

// A mesma regra de `privado.denuncia_prazo_ate`: só o motivo `outro` sem foto tem 5 dias úteis; motivo desconhecido vale 24 horas.
Deno.test("denúncia, para a equipe: o prazo do tipo no assunto e no corpo, sem data", () => {
  for (const motivo of ["assedio", "discriminacao", "risco_seguranca", "motivo_novo"]) {
    const m = denunciaParaEquipe(dados({ motivo }));
    assertEquals(m.assunto, "[Frila] Denúncia 3F2A1B9C · responder em até 24 horas");
    assertStringIncludes(m.texto, "Prazo: até 24 horas da abertura (30/09/2026 às 11:00)");
    assert(!m.texto.includes("5 dias úteis"), `${motivo}: não fala em 5 dias úteis`);
  }
  const outro = denunciaParaEquipe(dados({ motivo: "outro" }));
  assertEquals(outro.assunto, "[Frila] Denúncia 3F2A1B9C · até 24 horas com foto, 5 dias úteis sem foto");
  assertStringIncludes(outro.texto, "Prazo: com foto, até 24 horas da abertura (30/09/2026 às 11:00); sem foto, até 5 dias úteis");
  assertStringIncludes(outro.texto, "Abra a ocorrência hoje para ver se há foto.");

  for (const m of [outro, denunciaParaEquipe(dados())]) {
    assert(!/\d{2}\/\d{2}\/\d{4}/.test(m.assunto), "o assunto não traz data");
    assertStringIncludes(m.texto, "Aberta em: 29/09/2026 às 11:00 (horário de Brasília)");
    assertEquals(m.texto.match(/\d{2}\/\d{2}\/\d{4}/g), ["29/09/2026", "30/09/2026"], "no corpo, só a abertura e o fim das 24 horas");
    assert(!m.texto.includes("15 dias corridos") && !m.texto.includes("triagem"), "nem o texto anterior");
  }
});

// Em `outro`, o banco diz se há foto (`com_foto`): o e-mail da equipe cobra o mesmo prazo do alerta e da fila.
Deno.test("denúncia de motivo outro, para a equipe: com foto é a grave e diz só 24 horas; sem foto, só 5 dias úteis", () => {
  const grave = denunciaParaEquipe(dados({ motivo: "outro", com_foto: true }));
  assertEquals(grave.assunto, "[Frila] Denúncia 3F2A1B9C · responder em até 24 horas");
  assertStringIncludes(grave.texto, "Prazo: até 24 horas da abertura (30/09/2026 às 11:00)");
  assert(!grave.texto.includes("dias úteis") && !grave.texto.includes("ver se há foto"), "a grave não fala em dias úteis");

  const comum = denunciaParaEquipe(dados({ motivo: "outro", com_foto: false }));
  assertEquals(comum.assunto, "[Frila] Denúncia 3F2A1B9C · responder em até 5 dias úteis");
  assertStringIncludes(comum.texto, "Prazo: até 5 dias úteis (até 06/10/2026)");
  assert(!comum.texto.includes("24 horas") && !comum.texto.includes("ver se há foto"), "a comum não fala em 24 horas");

  // Quem denunciou lê o mesmo de antes, com ou sem o campo.
  for (const com_foto of [true, false]) {
    assertEquals(denunciaParaAutor(dados({ motivo: "outro", com_foto })), denunciaParaAutor(dados({ motivo: "outro" })));
  }
});

// Motivo com prazo em lei (0.2.139): o banco manda decidir_ate e conteudo_oculto (`privado.dados_do_email`).
Deno.test("denúncia com prazo em lei: categoria, horas certas e o que saiu do ar, para os dois lados", async () => {
  const casos = [
    { motivo: "conteudo_intimo", categoria: "Imagem ou texto íntimo sem autorização", decidir_ate: "2026-09-29T16:00:00+00:00", horas: 2, oculto: false },
    { motivo: "violencia_mulher", categoria: "Violência contra a mulher", decidir_ate: "2026-09-29T20:00:00+00:00", horas: 6, oculto: false },
    { motivo: "conteudo_intimo", categoria: "Imagem ou texto íntimo sem autorização", decidir_ate: "2026-09-30T14:00:00+00:00", horas: 24, oculto: true },
  ];
  for (const c of casos) {
    const d = dados({ motivo: c.motivo, decidir_ate: c.decidir_ate, conteudo_oculto: c.oculto });
    const equipe = denunciaParaEquipe(d);
    assertEquals(equipe.assunto, `[Frila] Denúncia 3F2A1B9C · responder em até ${c.horas} horas`);
    assertStringIncludes(equipe.texto, `Categoria: ${c.categoria}`);
    assertStringIncludes(equipe.texto, `Prazo: até ${c.horas} horas da abertura (`);
    assertStringIncludes(equipe.texto, c.oculto ? "O conteúdo já saiu do ar." : "Nada saiu do ar sozinho.");

    const autor = denunciaParaAutor(d);
    assertEquals(autor.assunto, "Recebemos o seu aviso, protocolo 3F2A1B9C");
    assert(autor.texto.startsWith(ABERTURA_PROTOCOLO + "\n\nRecebemos a sua denúncia"));
    assertStringIncludes(
      autor.texto,
      `Recebemos a sua denúncia, protocolo 3F2A1B9C. ` +
        (c.oculto
          ? "O conteúdo já saiu do ar, e uma pessoa da equipe decide em até 24 horas."
          : `A equipe já foi avisada e responde em até ${c.horas} horas.`) +
        " Não contamos a quem publicou quem fez a denúncia. Para saber do caso, responda a este e-mail, sem mandar a imagem.",
    );
    // Os textos aprovados: o 190 vem colado ao parágrafo.
    assertStringIncludes(autor.texto, "sem mandar a imagem.\nEm perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.");
    for (const m of [equipe, autor]) {
      assert(!m.texto.includes("5 dias úteis") && !m.texto.includes("Não classificado"), `${c.motivo}: nem o prazo nem a categoria dos outros`);
    }
  }
  // Pela fila, o que o banco manda chega ao texto.
  const e = espiao([pedido()], dados({ motivo: "conteudo_intimo", decidir_ate: "2026-09-29T16:00:00+00:00", conteudo_oculto: false }));
  assertEquals((await chamar(e, sucesso)).status, 200);
  assert(e.enviados.every((m) => m.texto.includes("2 horas")) && e.enviados.length === 2, "os dois e-mails dizem 2 horas");
});

Deno.test("denúncia, para a equipe: a hora é a de Brasília, também na virada do dia e do ano", () => {
  const virada = denunciaParaEquipe(dados({ criada_em: "2027-01-01T02:30:00.123456+00:00" }));
  assertStringIncludes(virada.texto, "Aberta em: 31/12/2026 às 23:30 (horário de Brasília)");
  assertStringIncludes(virada.texto, "(01/01/2027 às 23:30)");
  const meiaNoite = denunciaParaEquipe(dados({ criada_em: "2026-10-02T03:00:00Z" }));
  assertStringIncludes(meiaNoite.texto, "Aberta em: 02/10/2026 às 00:00 (horário de Brasília)");
});

Deno.test("enviar-email: clamp de limite e vt protege contra valores abusivos ou negativos", async () => {
  let limiteCapturado = 0;
  let vtCapturado = 0;

  const mockSql: SqlClient = {
    reciboPodeSair: () => Promise.resolve(true),
    anotarReciboForaDoLimite: () => Promise.resolve(),
    deixarParaOJunto: () => Promise.resolve(false),
    listaDoJunto: () => Promise.resolve([]),
    juntoEnviado: () => Promise.resolve(),
    lerFilaEmail: (limite, vt) => {
      limiteCapturado = limite;
      vtCapturado = vt;
      return Promise.resolve([]);
    },
    emailDoAvisoSocial: () => Promise.resolve(null),
    registrarAvisoSocialEnviado: () => Promise.resolve(),
    dadosDaDecisao: () => Promise.resolve(null),
    registrarDecisaoEnviada: () => Promise.resolve(),
    confirmarDecisoes: () => Promise.resolve(),
    confirmarAvisoDeApagamento: () => Promise.resolve(),
    dadosDoEmail: () => Promise.resolve(null),
    registrarEnviado: () => Promise.resolve(),
    registrarFalha: () => Promise.resolve(0),
    registrarFalhaOperacional: () => Promise.resolve(),
    concluir: () => Promise.resolve(),
  };

  // Caso 1: Valores acima do teto máximo são limitados
  const resMax = await processarEnvioEmail(
    requisicao({ limite: 99999, vt: 99999 }),
    {
      agendadorSecret: SEGREDO,
      sqlClient: mockSql,
      enviar: () => Promise.resolve({ ok: true, mensagemId: "ok" }),
      caixaDaEquipe: EQUIPE,
    },
  );
  assertEquals(resMax.status, 200);
  assertEquals(limiteCapturado, 200);
  assertEquals(vtCapturado, 300);

  // Caso 2: Valores negativos ou zero são elevados ao piso mínimo de 1
  const resMin = await processarEnvioEmail(
    requisicao({ limite: -10, vt: 0 }),
    {
      agendadorSecret: SEGREDO,
      sqlClient: mockSql,
      enviar: () => Promise.resolve({ ok: true, mensagemId: "ok" }),
      caixaDaEquipe: EQUIPE,
    },
  );
  assertEquals(resMin.status, 200);
  assertEquals(limiteCapturado, 1);
  assertEquals(vtCapturado, 1);
});

// ── Lacuna 5: Caracterização de Timeout SMTP (Handshake, Socket, Retentativa e Teto) ──

Deno.test("Lacuna 5: classificarErro classifica exaustivamente timeouts de conexao e handshake SMTP como transitorios", () => {
  const casosTimeout = [
    "ETIMEDOUT",
    "connect ETIMEDOUT 198.51.100.1:587",
    "Connection timed out",
    "connection timed out during TLS handshake",
    "SMTP timeout waiting for 220 banner",
    "The operation was aborted due to timeout",
    "socket timeout while waiting for server response",
    "connection reset",
    "read ECONNRESET",
    "connection closed by remote host",
  ];

  for (const msg of casosTimeout) {
    const res = classificarErro(new Error(msg));
    assertEquals(res.codigo, "falha_de_conexao", `Erro '${msg}' deveria ser classificado como falha_de_conexao`);
    assertEquals(res.transitorio, true, `Erro '${msg}' deveria ser marcado como transitório`);
  }

  // Erro 421 contendo 'Timeout' tem prioridade da regex de timeout ('falha_de_conexao')
  const erro421Timeout = classificarErro(new Error("421 4.4.2 Timeout waiting for data from client"));
  assertEquals(erro421Timeout.codigo, "falha_de_conexao");
  assertEquals(erro421Timeout.transitorio, true);

  // Erro 421 puro sem a palavra timeout classifica como smtp_421 (transitório)
  const erro421Puro = classificarErro(new Error("421 Service not available, closing transmission channel"));
  assertEquals(erro421Puro.codigo, "smtp_421");
  assertEquals(erro421Puro.transitorio, true);
});

Deno.test("Lacuna 5: timeout SMTP no envio de ocorrencia em primeira leitura mantem pedido pendente na fila", async () => {
  const e = espiao([pedido({ msg_id: 501, read_ct: 1 })]);
  const timeoutEnvio = () => Promise.resolve<ResultadoEnvio>({
    ok: false,
    codigo: "falha_de_conexao",
    transitorio: true,
  });

  const res = await chamar(e, timeoutEnvio);
  assertEquals(res.status, 200);

  const corpo = await res.json();
  assertEquals(corpo.ok, true);
  assertEquals(corpo.processados, 1);
  assertEquals(corpo.relatorio, [
    { msg_id: 501, status: "pendente", detalhe: "falha_de_conexao" },
  ]);

  // Registrou a falha na ocorrência para auditoria
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "falha_de_conexao" }]);
  // NÃO concluiu no pgmq (mensagem permanece na fila para expirar o visibility timeout e retentar)
  assertEquals(e.arquivados, []);
  // Nada foi gravado como enviado
  assertEquals(e.registrados, []);
});

Deno.test("Lacuna 5: timeout SMTP repetido que atinge teto de leituras arquiva pedido no pgmq para nao travar fila", async () => {
  // read_ct = 5 (atingiu TETO_DE_LEITURAS)
  const e = espiao([pedido({ msg_id: 502, read_ct: 5 })]);
  const timeoutEnvio = () => Promise.resolve<ResultadoEnvio>({
    ok: false,
    codigo: "falha_de_conexao",
    transitorio: true,
  });

  const res = await chamar(e, timeoutEnvio);
  assertEquals(res.status, 200);

  const corpo = await res.json();
  assertEquals(corpo.ok, true);
  assertEquals(corpo.processados, 1);
  assertEquals(corpo.relatorio, [
    { msg_id: 502, status: "arquivado", detalhe: "teto_de_leituras_excedido" },
  ]);

  // Registrou a falha
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "falha_de_conexao" }]);
  // Concluiu/arquivou no pgmq para evitar loop infinito
  assertEquals(e.arquivados, [502]);
});

Deno.test("Lacuna 5: timeout SMTP em alerta operacional mantem pendente sob read_ct baixo e arquiva no teto", async () => {
  const pedidoAlertaPendente = pedido({
    msg_id: 503,
    read_ct: 2,
    mensagem: { tipo: "alerta", codigo: "queda_banco", valor: 3 },
  });
  const e1 = espiao([pedidoAlertaPendente]);
  const timeoutEnvio = () => Promise.resolve<ResultadoEnvio>({
    ok: false,
    codigo: "falha_de_conexao",
    transitorio: true,
  });

  const res1 = await chamar(e1, timeoutEnvio);
  assertEquals(res1.status, 200);
  const corpo1 = await res1.json();
  assertEquals(corpo1.relatorio, [
    { msg_id: 503, status: "pendente", detalhe: "falha_de_conexao" },
  ]);
  assertEquals(e1.arquivados, []);

  // Agora no teto de leituras (read_ct = 5)
  const pedidoAlertaTeto = pedido({
    msg_id: 504,
    read_ct: 5,
    mensagem: { tipo: "alerta", codigo: "queda_banco", valor: 3 },
  });
  const e2 = espiao([pedidoAlertaTeto]);
  const res2 = await chamar(e2, timeoutEnvio);
  assertEquals(res2.status, 200);
  const corpo2 = await res2.json();
  assertEquals(corpo2.relatorio, [
    { msg_id: 504, status: "arquivado", detalhe: "falha_de_conexao" },
  ]);
  assertEquals(e2.arquivados, [504]);
});

Deno.test("Lacuna 5: lote heterogeneo lida independentemente com sucesso, timeout SMTP e erro permanente 5xx", async () => {
  const p1 = pedido({ msg_id: 510, read_ct: 1, mensagem: { tipo: "denuncia", ocorrencia_id: "c1000000-0000-4000-8000-000000000001" } });
  const p2 = pedido({ msg_id: 511, read_ct: 1, mensagem: { tipo: "denuncia", ocorrencia_id: "c1000000-0000-4000-8000-000000000002" } });
  const p3 = pedido({ msg_id: 512, read_ct: 1, mensagem: { tipo: "denuncia", ocorrencia_id: "c1000000-0000-4000-8000-000000000003" } });

  const pedidos = [p1, p2, p3];
  const e = espiao(pedidos);

  // Sobrescreve dadosDoEmail para simular destinos apenas para a equipe em cada caso
  e.sql.dadosDoEmail = (id) => Promise.resolve(dados({
    ocorrencia_id: id,
    equipe_pendente: true,
    autor_pendente: false,
  }));

  const envioHeterogeneo = (email: Email): Promise<ResultadoEnvio> => {
    if (email.texto.includes("c1000000-0000-4000-8000-000000000001")) {
      return Promise.resolve({ ok: true });
    }
    if (email.texto.includes("c1000000-0000-4000-8000-000000000002")) {
      return Promise.resolve({ ok: false, codigo: "falha_de_conexao", transitorio: true });
    }
    // p3 tem erro definitivo (ex: caixa de e-mail rejeitada 550)
    return Promise.resolve({ ok: false, codigo: "smtp_550", transitorio: false });
  };

  const res = await chamar(e, envioHeterogeneo);
  assertEquals(res.status, 200);

  const corpo = await res.json();
  assertEquals(corpo.ok, true);
  assertEquals(corpo.processados, 3);
  assertEquals(corpo.relatorio, [
    { msg_id: 510, status: "enviado" },
    { msg_id: 511, status: "pendente", detalhe: "falha_de_conexao" },
    { msg_id: 512, status: "arquivado", detalhe: "smtp_550" },
  ]);

  // Mensagem 510 concluída por sucesso; mensagem 512 concluída por erro fatal 5xx; 511 preservada na fila
  assertEquals(e.arquivados, [510, 512]);
  assertEquals(e.registrados.map((r) => r.ocorrencia), ["c1000000-0000-4000-8000-000000000001"]);
  assertEquals(e.falhas, [
    { ocorrencia: "c1000000-0000-4000-8000-000000000002", codigo: "falha_de_conexao" },
    { ocorrencia: "c1000000-0000-4000-8000-000000000003", codigo: "smtp_550" },
  ]);
});

Deno.test("Lacuna 5: falha parcial por timeout SMTP entre equipe e autor registra entrega parcial e nao duplica", async () => {
  const e = espiao([pedido({ msg_id: 520, read_ct: 1 })]);

  // Equipe passa, mas autor sofre timeout
  const envioMisto = (email: Email): Promise<ResultadoEnvio> => {
    if (email.para === CASOS) {
      return Promise.resolve({ ok: true });
    }
    return Promise.resolve({ ok: false, codigo: "falha_de_conexao", transitorio: true });
  };

  const res = await chamar(e, envioMisto);
  assertEquals(res.status, 200);

  const corpo = await res.json();
  assertEquals(corpo.relatorio, [
    { msg_id: 520, status: "pendente", detalhe: "falha_de_conexao" },
  ]);

  // Equipe foi gravada como entregue
  assertEquals(e.registrados.length, 1);
  assertEquals(e.registrados[0].destino, "equipe");

  // Autor falhou e registrou falha
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "falha_de_conexao" }]);
  // Pedido mantido pendente para a próxima rodada
  assertEquals(e.arquivados, []);
});

Deno.test("mutação: classificarErro classifica exaustivamente falhas de credenciais/autenticação SMTP como não-transitórias", () => {
  const mensagensAutenticacao = [
    "Authentication failed: invalid username or password",
    "Invalid credentials provided by client",
    "auth error: unauthorized",
    "SMTP client credential rejected",
    "Authorization required by server",
    "Failed to authenticate against relay",
    "not authenticated",
    "auth_failed: bad username or secret",
    "authorized users only",
  ];

  for (const msg of mensagensAutenticacao) {
    const res = classificarErro(new Error(msg));
    assertEquals(
      res,
      { codigo: "falha_de_autenticacao", transitorio: false },
      `Mensagem '${msg}' deveria ser classificada como falha_de_autenticacao definitiva`,
    );
  }

  // Falsos positivos: palavras que contêm 'auth' ou 'credential' apenas como substring interna
  // ou prefixo que não seja flexão de autenticação não devem casar com falha_de_autenticacao.
  const mensagensFalsosPositivos = [
    "author not found in database",
    "south datacenter temporary route error",
    "authoritative DNS response failure",
    "oauth temporary token network failure",
  ];

  for (const msg of mensagensFalsosPositivos) {
    const res = classificarErro(new Error(msg));
    assertEquals(
      res,
      { codigo: "erro_nao_classificado", transitorio: true },
      `Mensagem '${msg}' não deveria casar com falha_de_autenticacao`,
    );
  }
});

Deno.test("mutação: falha_de_autenticacao no envio de ocorrencia arquiva imediatamente o pedido sem queimar leituras", async () => {
  const e = espiao([pedido({ msg_id: 530, read_ct: 1 })]);

  // Passa pelo classificarErro real a partir de uma exceção do provedor SMTP
  const envioAuthInvalida = (_email: Email): Promise<ResultadoEnvio> => {
    try {
      throw new Error("Authorization required: user credentials rejected");
    } catch (erro) {
      const { codigo, transitorio } = classificarErro(erro);
      return Promise.resolve({ ok: false, codigo, transitorio });
    }
  };

  const res = await chamar(e, envioAuthInvalida);
  assertEquals(res.status, 200);

  const corpo = await res.json();
  assertEquals(corpo.relatorio, [
    { msg_id: 530, status: "arquivado", detalhe: "falha_de_autenticacao" },
  ]);

  // Registra falha no banco
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "falha_de_autenticacao" }]);
  // Arquivado imediatamente no pgmq sem consumir mais tentativas
  assertEquals(e.arquivados, [530]);
});

Deno.test("mutação: falha_de_autenticacao em alerta operacional arquiva imediatamente no pgmq", async () => {
  const p: PedidoDaFila = {
    msg_id: 540,
    read_ct: 1,
    mensagem: {
      tipo: "alerta",
      codigo: "erro_5xx",
      valor: 42,
    },
  };
  const e = espiao([p]);

  // Passa pelo classificarErro real a partir de uma exceção do provedor SMTP
  const envioAuthInvalida = (_email: Email): Promise<ResultadoEnvio> => {
    try {
      throw new Error("auth_failed: unauthorized");
    } catch (erro) {
      const { codigo, transitorio } = classificarErro(erro);
      return Promise.resolve({ ok: false, codigo, transitorio });
    }
  };

  const res = await chamar(e, envioAuthInvalida);
  assertEquals(res.status, 200);

  const corpo = await res.json();
  assertEquals(corpo.relatorio, [
    { msg_id: 540, status: "arquivado", detalhe: "falha_de_autenticacao" },
  ]);

  // Arquivado imediatamente no pgmq sem queimar retentativas
  assertEquals(e.arquivados, [540]);
});

Deno.test("segurança (AUDITORIA-EMAIL.md): validarDestinatario recusa strings com CR, LF, CRLF e %0d%0a", () => {
  // Casos maliciosos de injeção de cabeçalhos SMTP com CR, LF, CRLF
  assertEquals(validarDestinatario("ana@frila.test\r\nBcc: evil@attacker.com"), false);
  assertEquals(validarDestinatario("ana@frila.test\nSubject: Injetado"), false);
  assertEquals(validarDestinatario("ana@frila.test\rTo: outro@frila.test"), false);
  assertEquals(validarDestinatario("\rana@frila.test"), false);
  assertEquals(validarDestinatario("ana@frila.test\n"), false);
  assertEquals(validarDestinatario(""), false);
  assertEquals(validarDestinatario("   "), false);

  // Casos com variantes codificadas em URL (%0d, %0a, %0d%0a, maiúsculas %0D%0A)
  assertEquals(validarDestinatario("ana@frila.test%0d%0aBcc:evil@attacker.com"), false);
  assertEquals(validarDestinatario("ana@frila.test%0D%0ABcc:evil@attacker.com"), false);
  assertEquals(validarDestinatario("ana@frila.test%0aSubject:Injetado"), false);
  assertEquals(validarDestinatario("ana@frila.test%0dTo:outro@frila.test"), false);

  // Casos legítimos (subdomínios, tags +, maiúsculas, formatos válidos)
  assertEquals(validarDestinatario("ana@frila.test"), true);
  assertEquals(validarDestinatario("equipe@frila.app"), true);
  assertEquals(validarDestinatario("usuario.valido+tag@sub.dominio.com.br"), true);
  assertEquals(validarDestinatario("Usuario.Com.Maiusculas@DOMINIO.COM"), true);
  assertEquals(validarDestinatario("user+filtro.especial@empresa.co.uk"), true);
});

Deno.test("segurança (AUDITORIA-EMAIL.md): tentativa de injeção de CR/LF em autor_email é arquivada como destinatario_invalido", async () => {
  const d = dados({
    autor_email: "ana@frila.test\r\nBcc: espião@hacker.com",
    equipe_pendente: false,
    autor_pendente: true,
  });
  const e = espiao([pedido({ msg_id: 601 })], d);

  const res = await chamar(e, () => Promise.resolve({ ok: true }));
  assertEquals(res.status, 200);

  const corpo = await res.json();
  assertEquals(corpo.relatorio, [
    { msg_id: 601, status: "arquivado", detalhe: "destinatario_invalido" },
  ]);

  // Nenhum e-mail enviado ao provedor
  assertEquals(e.enviados.length, 0);
  // Registra falha no banco com código padronizado
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "destinatario_invalido" }]);
  // Pedido arquivado na fila sem insistir
  assertEquals(e.arquivados, [601]);
});

Deno.test("segurança (AUDITORIA-EMAIL.md): criarEnvioSmtp recusa envio se para, responderPara, remetente ou assunto contiverem CR, LF ou %0d%0a", async () => {
  const cfg = {
    host: "smtp.teste.local",
    porta: 587,
    remetente: "noreply@frila.app",
    tls: false,
  };
  const enviar = criarEnvioSmtp(cfg);

  // Injeção no campo para com CRLF
  const rPara = await enviar({
    para: "vitima@frila.app\r\nCc: bisbilhoteiro@frila.app",
    assunto: "Teste",
    texto: "Conteúdo",
  });
  assertEquals(rPara, { ok: false, codigo: "destinatario_invalido", transitorio: false });

  // Injeção no campo para com %0d%0a
  const rParaEncoded = await enviar({
    para: "vitima@frila.app%0d%0aBcc:hacker@frila.app",
    assunto: "Teste",
    texto: "Conteúdo",
  });
  assertEquals(rParaEncoded, { ok: false, codigo: "destinatario_invalido", transitorio: false });

  // Injeção no campo responderPara com CRLF
  const rReply = await enviar({
    para: "vitima@frila.app",
    assunto: "Teste",
    texto: "Conteúdo",
    responderPara: "equipe@frila.app\r\nBcc: vazamento@frila.app",
  });
  assertEquals(rReply, { ok: false, codigo: "destinatario_invalido", transitorio: false });

  // Injeção no campo responderPara com %0d%0a
  const rReplyEncoded = await enviar({
    para: "vitima@frila.app",
    assunto: "Teste",
    texto: "Conteúdo",
    responderPara: "equipe@frila.app%0D%0ABcc:vazamento@frila.app",
  });
  assertEquals(rReplyEncoded, { ok: false, codigo: "destinatario_invalido", transitorio: false });

  // Injeção no campo assunto com CRLF
  const rAssunto = await enviar({
    para: "vitima@frila.app",
    assunto: "Assunto Injetado\r\nBcc: atacante@frila.app",
    texto: "Conteúdo",
  });
  assertEquals(rAssunto, { ok: false, codigo: "destinatario_invalido", transitorio: false });

  // Injeção no campo remetente
  const cfgInjetada = { ...cfg, remetente: "noreply@frila.app\r\nBcc: espião@frila.app" };
  const enviarCfgInjetada = criarEnvioSmtp(cfgInjetada);
  const rRemetente = await enviarCfgInjetada({
    para: "vitima@frila.app",
    assunto: "Teste",
    texto: "Conteúdo",
  });
  assertEquals(rRemetente, { ok: false, codigo: "destinatario_invalido", transitorio: false });
});

Deno.test("segurança (AUDITORIA-EMAIL.md): validarTextoCabecalhoSmtp recusa caracteres CR, LF, CRLF e codificações percent-encoded", () => {
  // Injeções literais de quebra de linha
  assertEquals(validarTextoCabecalhoSmtp("Assunto\r\nBcc: atacante@frila.app"), false);
  assertEquals(validarTextoCabecalhoSmtp("Assunto\nSubject: Injetado"), false);
  assertEquals(validarTextoCabecalhoSmtp("Assunto\rTo: outro@frila.app"), false);
  assertEquals(validarTextoCabecalhoSmtp("\rAssunto"), false);
  assertEquals(validarTextoCabecalhoSmtp("Assunto\n"), false);

  // Injeções percent-encoded case-insensitive (%0d, %0a, %0D, %0A)
  assertEquals(validarTextoCabecalhoSmtp("Assunto%0d%0aBcc:atacante@frila.app"), false);
  assertEquals(validarTextoCabecalhoSmtp("Assunto%0D%0ABcc:atacante@frila.app"), false);
  assertEquals(validarTextoCabecalhoSmtp("Assunto%0aSubject:Injetado"), false);
  assertEquals(validarTextoCabecalhoSmtp("Assunto%0dTo:outro@frila.app"), false);
  assertEquals(validarTextoCabecalhoSmtp("smtp.servidor.com%0d%0a"), false);
});

Deno.test("segurança: validarTextoCabecalhoSmtp recusa valores vazios, apenas espaços ou tipos não-string", () => {
  assertEquals(validarTextoCabecalhoSmtp(""), false);
  assertEquals(validarTextoCabecalhoSmtp("   "), false);
  assertEquals(validarTextoCabecalhoSmtp("\t"), false);
  // deno-lint-ignore no-explicit-any
  assertEquals(validarTextoCabecalhoSmtp(null as any), false);
  // deno-lint-ignore no-explicit-any
  assertEquals(validarTextoCabecalhoSmtp(undefined as any), false);
  // deno-lint-ignore no-explicit-any
  assertEquals(validarTextoCabecalhoSmtp(12345 as any), false);
});

Deno.test("segurança: validarTextoCabecalhoSmtp aceita cabeçalhos e assuntos legítimos com acentos e pontuação", () => {
  assertEquals(validarTextoCabecalhoSmtp("Protocolo #12345: Confirmação de Denúncia"), true);
  assertEquals(validarTextoCabecalhoSmtp("Notificação: vaga urgente para garçom (Águas Claras / DF)"), true);
  assertEquals(validarTextoCabecalhoSmtp("smtp.frila.app"), true);
  assertEquals(validarTextoCabecalhoSmtp("mail-relay-01.us-east-1.aws.com"), true);
  assertEquals(validarTextoCabecalhoSmtp("equipe+suporte-frila@dominio.com.br"), true);
});

Deno.test("enviar-email: recusa metodos GET, PUT e DELETE com 405 metodo_nao_permitido", async () => {
  for (const method of ["GET", "PUT", "DELETE"]) {
    const req = new Request("http://localhost/functions/v1/enviar-email", {
      method,
      headers: { "x-agendador-secret": "segredo" },
    });
    const res = await processarEnvioEmail(req, { agendadorSecret: "segredo" });
    assertEquals(res.status, 405);
    const json = await res.json();
    assertEquals(json.ok, false);
    assertEquals(json.erro, "metodo_nao_permitido");
  }
});

Deno.test("enviar-email: recusa chamada sem segredo ou com segredo incorreto com 401 nao_autorizado", async () => {
  const reqSemSegredo = new Request("http://localhost/functions/v1/enviar-email", {
    method: "POST",
  });
  const resSemSegredo = await processarEnvioEmail(reqSemSegredo, { agendadorSecret: "segredo" });
  assertEquals(resSemSegredo.status, 401);

  const reqSegredoErrado = new Request("http://localhost/functions/v1/enviar-email", {
    method: "POST",
    headers: { "x-agendador-secret": "segredo-incorreto" },
  });
  const resSegredoErrado = await processarEnvioEmail(reqSegredoErrado, { agendadorSecret: "segredo" });
  assertEquals(resSegredoErrado.status, 401);
});

Deno.test("enviar-email: corpo com JSON quebrado assume parametros padrao sem falhar", async () => {
  let limiteConsultado = 0;
  let vtConsultado = 0;
  const e = espiao([]);
  const sqlOriginal = e.sql.lerFilaEmail;
  e.sql.lerFilaEmail = (limite, vt) => {
    limiteConsultado = limite;
    vtConsultado = vt;
    return sqlOriginal(limite, vt);
  };

  const req = new Request("http://localhost/functions/v1/enviar-email", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": "segredo",
    },
    body: "{ json-quebrado",
  });

  const res = await processarEnvioEmail(req, {
    agendadorSecret: "segredo",
    enviar: () => Promise.resolve({ ok: true }),
    sqlClient: e.sql,
  });

  assertEquals(res.status, 200);
  assertEquals(limiteConsultado, LIMITE_PADRAO_EMAIL);
  assertEquals(vtConsultado, VT_PADRAO_EMAIL);
});





// B-DEMO: frila.app não é do Frila (não tem MX e aponta para IPs de terceiro). Nenhum modelo
// pode mandar quem lê o e-mail para lá.
Deno.test("B-DEMO: a assinatura de todo modelo aponta para frilabr.com, nunca para frila.app", () => {
  const d: DadosDaOcorrencia = {
    ocorrencia_id: "00000000-0000-4000-8000-0000000000aa",
    tipo: "denuncia",
    motivo: "outro",
    criada_em: "2026-11-08T12:00:00Z",
    prazo_resposta_ate: "2026-11-15",
  };
  const mensagens = [
    denunciaParaEquipe(d),
    denunciaParaAutor(d),
    contestacaoParaEquipe(d),
    contestacaoParaAutor(d),
    revisaoDespachoParaEquipe(d),
    revisaoDespachoParaAutor(d),
    alertaParaEquipe("teste_assinatura", 1),
  ];
  for (const m of mensagens) {
    assert(m.texto.endsWith("Equipe Frila\nfrilabr.com"), m.assunto);
    assertEquals(/frila\.app/i.test(`${m.assunto}\n${m.texto}`), false, m.assunto);
  }
});

// ── B-025: o destino interno (EMAIL_EQUIPE) e o Responder-para ao autor são separados ─
//
// O EMAIL_EQUIPE é só destino interno (denúncia, contestação, revisão de despacho e
// alerta). A resposta de quem recebeu o protocolo vai para EMAIL_RESPONDER_PARA, e sem
// ela para suporte@frilabr.com: nunca para o EMAIL_EQUIPE.

const VARIAVEIS_DE_CAIXA = ["EMAIL_EQUIPE", "EMAIL_CASOS", "EMAIL_RESPONDER_PARA"] as const;

async function comAmbiente(
  valores: Partial<Record<(typeof VARIAVEIS_DE_CAIXA)[number], string>>,
  fn: () => Promise<void> | void,
): Promise<void> {
  const anteriores = VARIAVEIS_DE_CAIXA.map((k) => [k, Deno.env.get(k)] as const);
  try {
    for (const k of VARIAVEIS_DE_CAIXA) {
      const v = valores[k];
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
    await fn();
  } finally {
    for (const [k, v] of anteriores) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
  }
}

// Sem `caixaDaEquipe`, `caixaDosCasos` nem `caixaResponderPara` injetados: as caixas vêm do
// ambiente, como no ar.
const peloAmbiente: Partial<Dependencias> = {};

Deno.test("B-025: o autor recebe com Reply-To = EMAIL_RESPONDER_PARA quando ela existe", async () => {
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE, EMAIL_RESPONDER_PARA: RESPONDER }, async () => {
    const e = espiao([pedido()]);
    await chamar(e, sucesso, peloAmbiente);

    const paraAutor = e.enviados.find((m) => m.para === "ana@frila.test");
    assert(paraAutor, "o autor não recebeu e-mail");
    assertEquals(paraAutor.responderPara, RESPONDER);
  });
});

Deno.test("B-025: sem EMAIL_RESPONDER_PARA o Reply-To é suporte@, mesmo com EMAIL_EQUIPE definida (o bug)", async () => {
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE, EMAIL_CASOS: CASOS }, async () => {
    const e = espiao([pedido()]);
    await chamar(e, sucesso, peloAmbiente);

    const paraAutor = e.enviados.find((m) => m.para === "ana@frila.test");
    assert(paraAutor, "o autor não recebeu e-mail");
    assertEquals(paraAutor.responderPara, SUPORTE);
    // O aviso interno do caso continua indo à caixa dos casos.
    assert(e.enviados.some((m) => m.para === CASOS), "a caixa dos casos não recebeu o aviso");
  });
});

Deno.test("B-025: EMAIL_RESPONDER_PARA vazia ou inválida cai em suporte@, e nunca no EMAIL_EQUIPE", async () => {
  for (const invalido of ["", "   ", "resposta@frila.test\r\nBcc: vazou@frila.test", "resposta@frila.test%0d%0aBcc:x"]) {
    await comAmbiente({ EMAIL_EQUIPE: EQUIPE, EMAIL_RESPONDER_PARA: invalido }, async () => {
      const e = espiao([pedido()]);
      const res = await chamar(e, sucesso, peloAmbiente);
      const corpo = await res.json();

      const paraAutor = e.enviados.find((m) => m.para === "ana@frila.test");
      assert(paraAutor, `o autor não recebeu e-mail com ${JSON.stringify(invalido)}`);
      assertEquals(paraAutor.responderPara, SUPORTE, JSON.stringify(invalido));
      // O valor ruim não derruba o protocolo: ele sai, com o Reply-To do suporte.
      assertEquals(corpo.relatorio[0].status, "enviado");
    });
  }
});

Deno.test("B-025: EMAIL_RESPONDER_PARA sem forma de e-mail ('abc') cai em suporte@", async () => {
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE, EMAIL_RESPONDER_PARA: "abc" }, async () => {
    const e = espiao([pedido()]);
    const res = await chamar(e, sucesso, peloAmbiente);
    const corpo = await res.json();

    const paraAutor = e.enviados.find((m) => m.para === "ana@frila.test");
    assert(paraAutor, "o autor não recebeu e-mail");
    assertEquals(paraAutor.responderPara, SUPORTE);
    assertEquals(corpo.relatorio[0].status, "enviado");
  });
  // Outras formas que não são e-mail também caem no suporte; a forma mínima passa.
  for (const ruim of ["abc@", "@frila.test", "a@b", "a@@frila.test", "a b@frila.test", "a@frila.test b@frila.test"]) {
    assertEquals(caixaResponderPara(ruim), SUPORTE, ruim);
  }
  assertEquals(caixaResponderPara("a@b.co"), "a@b.co");
});

Deno.test("B-025: caixaResponderPara usa a injetada, depois o ambiente, depois suporte@, e ignora o EMAIL_EQUIPE", async () => {
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE, EMAIL_RESPONDER_PARA: RESPONDER }, () => {
    assertEquals(caixaResponderPara("injetada@frila.test"), "injetada@frila.test");
    assertEquals(caixaResponderPara(), RESPONDER);
    assertEquals(caixaResponderPara("  "), RESPONDER);
    assertEquals(caixaResponderPara("x@frila.test\nBcc: y@frila.test"), SUPORTE);
  });
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE, EMAIL_RESPONDER_PARA: `  ${RESPONDER}  ` }, () => {
    assertEquals(caixaResponderPara(), RESPONDER);
  });
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE }, () => {
    assertEquals(caixaResponderPara(), SUPORTE);
    // O destino interno não muda com a função nova.
    assertEquals(caixaDaEquipe(), EQUIPE);
  });
});

Deno.test("B-025: as três ocorrências vão ao EMAIL_CASOS e o alerta ao EMAIL_EQUIPE, sem Reply-To, e o autor responde para EMAIL_RESPONDER_PARA", async () => {
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE, EMAIL_CASOS: CASOS, EMAIL_RESPONDER_PARA: RESPONDER }, async () => {
    for (const tipo of ["denuncia", "contestacao", "revisao_despacho"]) {
      const e = espiao(
        [pedido({ mensagem: { tipo, ocorrencia_id: OCORRENCIA } })],
        dados({ tipo }),
      );
      await chamar(e, sucesso, peloAmbiente);

      const paraEquipe = e.enviados.filter((m) => m.para === CASOS);
      assertEquals(paraEquipe.length, 1, `${tipo}: a caixa dos casos recebe um aviso`);
      // O aviso interno não leva Reply-To do autor (nem nenhum outro): como era antes.
      assertEquals(paraEquipe[0].responderPara, undefined, tipo);

      const paraAutor = e.enviados.find((m) => m.para === "ana@frila.test");
      assert(paraAutor, `${tipo}: o autor não recebeu e-mail`);
      assertEquals(paraAutor.responderPara, RESPONDER, tipo);
      // A caixa de resposta não vira destino de aviso interno.
      assert(!e.enviados.some((m) => m.para === RESPONDER), tipo);
    }

    const e = espiao([
      pedido({ mensagem: { tipo: "alerta", codigo: "fila_despacho_parada", valor: 3 } }),
    ]);
    await chamar(e, sucesso, peloAmbiente);
    assertEquals(e.enviados.length, 1);
    assertEquals(e.enviados[0].para, EQUIPE);
    assertEquals(e.enviados[0].responderPara, undefined);
  });
});

// ── B-026: casos de usuário vão ao EMAIL_CASOS (suporte@); EMAIL_EQUIPE só para 'alerta' ─
//
// denúncia, contestação e revisão de despacho levam dado pessoal e voltam à caixa dos
// casos. A caixa da equipe (equipe@) fica só com os alertas técnicos do monitoramento.
// EMAIL_CASOS ausente, vazia ou inválida é suporte@frilabr.com: nunca o EMAIL_EQUIPE.

Deno.test("B-026: denúncia, contestação e revisão de despacho vão ao EMAIL_CASOS e o alerta ao EMAIL_EQUIPE (caixas distintas)", async () => {
  await comAmbiente(
    {
      EMAIL_EQUIPE: EQUIPE,
      EMAIL_CASOS: CASOS,
      EMAIL_RESPONDER_PARA: RESPONDER,
    },
    async () => {
      for (const tipo of ["denuncia", "contestacao", "revisao_despacho"]) {
        const e = espiao(
          [pedido({ mensagem: { tipo, ocorrencia_id: OCORRENCIA } })],
          dados({ tipo }),
        );
        await chamar(e, sucesso, peloAmbiente);

        assertEquals(
          e.enviados.map((m) => m.para).sort(),
          ["ana@frila.test", CASOS].sort(),
          `${tipo}: o aviso interno vai só à caixa dos casos`,
        );
        assert(
          !e.enviados.some((m) => m.para === EQUIPE),
          `${tipo}: nada vai ao EMAIL_EQUIPE`,
        );
        assertEquals(
          e.enviados.find((m) => m.para === CASOS)!.responderPara,
          undefined,
          tipo,
        );
        assertEquals(
          e.enviados.find((m) => m.para === "ana@frila.test")!.responderPara,
          RESPONDER,
          `${tipo}: o autor responde para EMAIL_RESPONDER_PARA`,
        );
        // O destino registrado no banco continua "equipe" (a coluna não muda de nome).
        assertEquals(e.registrados.map((r) => r.destino).sort(), [
          "autor",
          "equipe",
        ], tipo);
      }

      const e = espiao([
        pedido({
          mensagem: {
            tipo: "alerta",
            codigo: "fila_despacho_parada",
            valor: 3,
          },
        }),
      ]);
      await chamar(e, sucesso, peloAmbiente);
      assertEquals(e.enviados.length, 1);
      assertEquals(e.enviados[0].para, EQUIPE);
      assertEquals(e.enviados[0].responderPara, undefined);
    },
  );
});

Deno.test("B-026: EMAIL_CASOS ausente, vazia, inválida ou sem @ cai em suporte@, nunca no EMAIL_EQUIPE", async () => {
  const casosRuins: Array<string | undefined> = [
    undefined,
    "",
    "   ",
    "casos@frila.test\r\nBcc: vazou@frila.test",
    "casos@frila.test%0d%0aBcc:x",
    "abc",
  ];
  for (const ruim of casosRuins) {
    await comAmbiente(
      {
        EMAIL_EQUIPE: EQUIPE,
        EMAIL_CASOS: ruim,
        EMAIL_RESPONDER_PARA: RESPONDER,
      },
      async () => {
        const e = espiao([pedido()]);
        const res = await chamar(e, sucesso, peloAmbiente);
        const corpo = await res.json();

        const alvo = JSON.stringify(ruim);
        assertEquals(corpo.relatorio[0].status, "enviado", alvo);
        assert(
          e.enviados.some((m) =>
            m.para === SUPORTE && m.responderPara === undefined
          ),
          `EMAIL_CASOS=${alvo}: o aviso do caso devia ir a ${SUPORTE}`,
        );
        assert(
          !e.enviados.some((m) => m.para === EQUIPE),
          `EMAIL_CASOS=${alvo}: vazou ao EMAIL_EQUIPE`,
        );
      },
    );
  }
});

Deno.test("B-026: o alerta não usa o EMAIL_CASOS, e sem EMAIL_EQUIPE segue em suporte@ como antes", async () => {
  await comAmbiente({ EMAIL_CASOS: CASOS }, async () => {
    const e = espiao([
      pedido({
        mensagem: { tipo: "alerta", codigo: "fila_despacho_parada", valor: 3 },
      }),
    ]);
    await chamar(e, sucesso, peloAmbiente);
    assertEquals(e.enviados.map((m) => m.para), [SUPORTE]);
  });
});

Deno.test("B-026: caixaDosCasos usa a injetada, depois o ambiente, depois suporte@, e ignora o EMAIL_EQUIPE", async () => {
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE, EMAIL_CASOS: CASOS }, () => {
    assertEquals(caixaDosCasos("injetada@frila.test"), "injetada@frila.test");
    assertEquals(caixaDosCasos(), CASOS);
    assertEquals(caixaDosCasos("  "), CASOS);
    assertEquals(caixaDosCasos("x@frila.test\nBcc: y@frila.test"), SUPORTE);
  });
  await comAmbiente(
    { EMAIL_EQUIPE: EQUIPE, EMAIL_CASOS: `  ${CASOS}  ` },
    () => {
      assertEquals(caixaDosCasos(), CASOS);
    },
  );
  await comAmbiente({ EMAIL_EQUIPE: EQUIPE }, () => {
    assertEquals(caixaDosCasos(), SUPORTE);
    // A caixa dos alertas não muda.
    assertEquals(caixaDaEquipe(), EQUIPE);
  });
  for (
    const ruim of [
      "abc@",
      "@frila.test",
      "a@b",
      "a@@frila.test",
      "a b@frila.test",
    ]
  ) {
    assertEquals(caixaDosCasos(ruim), SUPORTE, ruim);
  }
  assertEquals(caixaDosCasos("a@b.co"), "a@b.co");
});

// ── bB0tV5R8 fase 2: falha de SMTP que arquiva o pedido deixa rastro na sonda ──────
//
// Antes, o alerta com falha definitiva era arquivado sem registro nenhum: a fila ficava
// vazia, o `/saude` ficava verde e ninguém sabia. O registro é só o código (RN15) e
// nunca impede o arquivamento.

function alertaPedido(msgId: number, readCt = 1): PedidoDaFila {
  return pedido({
    msg_id: msgId,
    read_ct: readCt,
    mensagem: { tipo: "alerta", codigo: "fila_despacho_parada", valor: 7 },
  });
}

const recusaDefinitiva = (codigo: string) => (_e: Email) =>
  Promise.resolve<ResultadoEnvio>({ ok: false, codigo, transitorio: false });
const recusaTransitoria = (codigo: string) => (_e: Email) =>
  Promise.resolve<ResultadoEnvio>({ ok: false, codigo, transitorio: true });

Deno.test("bB0tV5R8: 535 real do provedor deixa rastro de falha de autenticação para destino autor", async () => {
  const e = espiao(
    [pedido({ msg_id: 900 })],
    dados({ equipe_pendente: false, autor_pendente: true }),
  );
  const erro535DoProvedor = (_e: Email) => {
    const falha = classificarErro(
      new Error("535 5.7.8 Authentication credentials invalid"),
    );
    return Promise.resolve<ResultadoEnvio>({ ok: false, ...falha });
  };

  const res = await chamar(e, erro535DoProvedor);

  assertEquals(res.status, 200);
  assertEquals(e.falhasOperacionais, ["falha_de_autenticacao"]);
  assertEquals(e.ordem, [
    "falha_operacional:falha_de_autenticacao",
    "concluir:900",
  ]);
  assertEquals((await res.json()).relatorio, [
    { msg_id: 900, status: "arquivado", detalhe: "falha_de_autenticacao" },
  ]);
});

// O `denomailer@1.6.0` lança `new Error(cmd.code + ": " + cmd.args)`: o código vem
// seguido de dois-pontos. Estes textos são o formato do fio, sem a palavra
// "authentication" que o fallback por palavra reconheceria.
Deno.test("bB0tV5R8: 535 no formato do denomailer (com dois-pontos) é falha_de_autenticacao", () => {
  const textos = [
    "535: 5.7.8 Username and Password not accepted",
    "535: 5.7.8 Username and Password not accepted. For more information, go to https://support.google.com/mail/?p=BadCredentials",
    "535: 5.7.8 Authentication credentials invalid",
  ];
  for (const t of textos) {
    assertEquals(
      classificarErro(new Error(t)),
      { codigo: "falha_de_autenticacao", transitorio: false },
      t,
    );
  }
  // Os outros códigos com dois-pontos seguem a regra da classe.
  assertEquals(classificarErro(new Error("550: 5.1.1 user unknown")), {
    codigo: "smtp_550",
    transitorio: false,
  });
  assertEquals(classificarErro(new Error("451: 4.3.0 Try again later")), {
    codigo: "smtp_451",
    transitorio: true,
  });
});

Deno.test("bB0tV5R8: 535 do denomailer sem palavra-chave arquiva COM rastro, mesmo no teto de leituras", async () => {
  const e = espiao([alertaPedido(905, TETO_DE_LEITURAS)]);
  const recusaDoDenomailer = (_e: Email) =>
    Promise.resolve<ResultadoEnvio>({
      ok: false,
      ...classificarErro(new Error("535: 5.7.8 Username and Password not accepted")),
    });

  const res = await chamar(e, recusaDoDenomailer);

  assertEquals(res.status, 200);
  assertEquals(e.falhasOperacionais, ["falha_de_autenticacao"]);
  assertEquals(e.ordem, ["falha_operacional:falha_de_autenticacao", "concluir:905"]);
  assertEquals((await res.json()).relatorio, [
    { msg_id: 905, status: "arquivado", detalhe: "falha_de_autenticacao" },
  ]);
});

Deno.test("bB0tV5R8: alerta com falha definitiva de SMTP registra o código ANTES de arquivar", async () => {
  const e = espiao([alertaPedido(901)]);

  const res = await chamar(e, recusaDefinitiva("falha_de_autenticacao"));

  assertEquals(res.status, 200);
  assertEquals(e.falhasOperacionais, ["falha_de_autenticacao"]);
  assertEquals(e.ordem, ["falha_operacional:falha_de_autenticacao", "concluir:901"]);
  assertEquals((await res.json()).relatorio, [
    { msg_id: 901, status: "arquivado", detalhe: "falha_de_autenticacao" },
  ]);
});

Deno.test("bB0tV5R8: alerta transitório que estoura o teto de leituras também registra", async () => {
  const e = espiao([alertaPedido(902, TETO_DE_LEITURAS)]);

  await chamar(e, recusaTransitoria("falha_de_conexao"));

  assertEquals(e.falhasOperacionais, ["falha_de_conexao"]);
  assertEquals(e.arquivados, [902]);
});

Deno.test("bB0tV5R8: alerta transitório abaixo do teto continua na fila e não registra nada", async () => {
  const e = espiao([alertaPedido(903, TETO_DE_LEITURAS - 1)]);

  const res = await chamar(e, recusaTransitoria("falha_de_conexao"));

  assertEquals(e.falhasOperacionais, []);
  assertEquals(e.arquivados, []);
  assertEquals((await res.json()).relatorio, [
    { msg_id: 903, status: "pendente", detalhe: "falha_de_conexao" },
  ]);
});

Deno.test("bB0tV5R8: alerta enviado com sucesso não registra falha", async () => {
  const e = espiao([alertaPedido(904)]);

  await chamar(e, () => Promise.resolve<ResultadoEnvio>({ ok: true }));

  assertEquals(e.falhasOperacionais, []);
  assertEquals(e.arquivados, [904]);
});

Deno.test("bB0tV5R8: alerta com caixa da equipe inválida registra destinatario_invalido em vez de sumir", async () => {
  const e = espiao([alertaPedido(905)]);

  const res = await chamar(
    e,
    () => Promise.resolve<ResultadoEnvio>({ ok: true }),
    { caixaDaEquipe: "equipe@frila.test\nBcc: x@frila.test", caixaDosCasos: CASOS },
  );

  assertEquals(e.enviados, []);
  assertEquals(e.falhasOperacionais, ["destinatario_invalido"]);
  assertEquals(e.ordem, ["falha_operacional:destinatario_invalido", "concluir:905"]);
  assertEquals((await res.json()).relatorio, [
    { msg_id: 905, status: "arquivado", detalhe: "destinatario_invalido" },
  ]);
});

Deno.test("bB0tV5R8: se gravar a falha operacional lançar, o alerta ainda é arquivado", async () => {
  const e = espiao([alertaPedido(906)]);
  e.sql.registrarFalhaOperacional = () => Promise.reject(new Error("banco fora"));

  const res = await chamar(e, recusaDefinitiva("smtp_550"));

  assertEquals(res.status, 200);
  assertEquals(e.arquivados, [906]);
  assertEquals((await res.json()).relatorio, [
    { msg_id: 906, status: "arquivado", detalhe: "smtp_550" },
  ]);
});

Deno.test("bB0tV5R8: o registro operacional recebe só o código, nunca destinatário nem assunto", async () => {
  const e = espiao([alertaPedido(907)]);
  const recebido: unknown[][] = [];
  e.sql.registrarFalhaOperacional = (...args: unknown[]) => {
    recebido.push(args);
    return Promise.resolve();
  };

  await chamar(e, recusaDefinitiva("smtp_553"));

  assertEquals(recebido, [["smtp_553"]]);
  assertEquals(/^[a-z0-9_]{1,60}$/.test(String(recebido[0][0])), true);
});

Deno.test("bB0tV5R8: ocorrência cuja caixa da equipe recusa de forma definitiva registra o código", async () => {
  const e = espiao([pedido({ msg_id: 910 })], dados({ equipe_pendente: true, autor_pendente: false }));

  await chamar(e, recusaDefinitiva("smtp_550"));

  assertEquals(e.falhasOperacionais, ["smtp_550"]);
  assertEquals(e.ordem, ["falha_operacional:smtp_550", "concluir:910"]);
});

Deno.test("bB0tV5R8: caixa de um usuário que não existe (550) não acende a sonda", async () => {
  const e = espiao([pedido({ msg_id: 911 })], dados({ equipe_pendente: false, autor_pendente: true }));

  const res = await chamar(e, recusaDefinitiva("smtp_550"));

  // O erro por ocorrência continua no banco e o pedido é arquivado, como antes...
  assertEquals(e.falhas, [{ ocorrencia: OCORRENCIA, codigo: "smtp_550" }]);
  assertEquals(e.arquivados, [911]);
  assertEquals((await res.json()).relatorio[0].status, "arquivado");
  // ...mas um endereço digitado errado por uma pessoa não é incidente do sistema.
  assertEquals(e.falhasOperacionais, []);
});

Deno.test("bB0tV5R8: recusa de autenticação no SMTP registra mesmo quando o destino era o autor", async () => {
  const e = espiao([pedido({ msg_id: 912 })], dados({ equipe_pendente: false, autor_pendente: true }));

  await chamar(e, recusaDefinitiva("falha_de_autenticacao"));

  assertEquals(e.falhasOperacionais, ["falha_de_autenticacao"]);
  assertEquals(e.arquivados, [912]);
});

Deno.test("bB0tV5R8: ocorrência com falha transitória abaixo do teto fica na fila e não registra", async () => {
  const e = espiao([pedido({ msg_id: 913, read_ct: 1 })], dados({ equipe_pendente: true, autor_pendente: false }));

  await chamar(e, recusaTransitoria("falha_de_conexao"));

  assertEquals(e.falhasOperacionais, []);
  assertEquals(e.arquivados, []);
});

Deno.test("bB0tV5R8: ocorrência que estoura o teto de leituras por falha de conexão registra", async () => {
  const e = espiao(
    [pedido({ msg_id: 914, read_ct: TETO_DE_LEITURAS })],
    dados({ equipe_pendente: true, autor_pendente: false }),
  );

  await chamar(e, recusaTransitoria("falha_de_conexao"));

  assertEquals(e.falhasOperacionais, ["falha_de_conexao"]);
  assertEquals(e.arquivados, [914]);
});

Deno.test("bB0tV5R8: ocorrência em que equipe e autor falham registra um único código", async () => {
  const e = espiao([pedido({ msg_id: 915 })], dados({ equipe_pendente: true, autor_pendente: true }));

  await chamar(e, recusaDefinitiva("smtp_550"));

  assertEquals(e.falhasOperacionais, ["smtp_550"]);
});

Deno.test("bB0tV5R8: criarSqlClient entrega um registrarFalhaOperacional ao SqlClient de verdade", () => {
  const cliente = criarSqlClient({ dbUrl: "postgres://usuario:senha@127.0.0.1:1/banco" });
  assertEquals(typeof cliente.registrarFalhaOperacional, "function");
});

// O registro grava na origem que a sonda lê. Nenhum teste Deno chega ao SQL de verdade, e
// uma origem grafada diferente (`enviar-email` com hífen, por exemplo) deixaria o rastro
// gravado e a sonda cega: exatamente o silêncio que este cartão fecha.
Deno.test("bB0tV5R8: a origem gravada por enviar-email é a que a sonda do banco lê", async () => {
  const funcao = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  const migracao = await Deno.readTextFile(
    new URL("../../migrations/20261117100000_saude_operacional.sql", import.meta.url),
  );

  const gravada = /registrar_falha_execucao\(\s*'([a-z_-]+)'::text,\s*\$\{codigo\}/.exec(funcao);
  const lida = /f\.origem = '([a-z_-]+)'/.exec(migracao);

  assertEquals(gravada !== null && lida !== null, true);
  assertEquals(gravada![1], lida![1]);
  assertEquals(gravada![1], "enviar_email");
});

// ── Ramos de arquivamento sem envio: pedido sem ocorrência e nada pendente ────

/** O espião, mais a conta de quantas vezes o banco foi consultado por `dadosDoEmail`. */
function espiaoContandoConsultas(pedidos: PedidoDaFila[], d: DadosDoEmail | null = dados()) {
  const e = espiao(pedidos, d);
  const consultas: string[] = [];
  const original = e.sql.dadosDoEmail;
  e.sql.dadosDoEmail = (ocorrenciaId) => {
    consultas.push(ocorrenciaId);
    return original(ocorrenciaId);
  };
  return { e, consultas };
}

Deno.test("pedido sem ocorrencia_id, ou com ocorrencia_id que não é texto, é arquivado sem consultar o banco nem enviar", async () => {
  const mensagens: Array<Record<string, unknown>> = [
    { tipo: "denuncia" },
    { tipo: "denuncia", ocorrencia_id: 42 },
    { tipo: "denuncia", ocorrencia_id: null },
    { tipo: "denuncia", ocorrencia_id: "" },
  ];
  for (const mensagem of mensagens) {
    const { e, consultas } = espiaoContandoConsultas([pedido({ msg_id: 7, mensagem })]);
    const res = await chamar(e, sucesso);

    assertEquals(res.status, 200, JSON.stringify(mensagem));
    const corpo = await res.json();
    assertEquals(corpo.relatorio[0].status, "arquivado", JSON.stringify(mensagem));
    assertEquals(corpo.relatorio[0].detalhe, "pedido_sem_ocorrencia", JSON.stringify(mensagem));
    assertEquals(e.arquivados, [7], JSON.stringify(mensagem));
    assertEquals(consultas, [], `consultou o banco: ${JSON.stringify(mensagem)}`);
    assertEquals(e.enviados.length, 0, JSON.stringify(mensagem));
    assertEquals(e.falhas, [], JSON.stringify(mensagem));
  }
});

Deno.test("só o autor pendente, mas sem e-mail do autor: nada_pendente, arquivado sem enviar", async () => {
  const { e, consultas } = espiaoContandoConsultas(
    [pedido({ msg_id: 9 })],
    dados({ equipe_pendente: false, autor_pendente: true, autor_email: null }),
  );
  const res = await chamar(e, sucesso);

  assertEquals(res.status, 200);
  const corpo = await res.json();
  assertEquals(corpo.relatorio[0].status, "arquivado");
  assertEquals(corpo.relatorio[0].detalhe, "nada_pendente");
  assertEquals(e.arquivados, [9]);
  assertEquals(consultas, [OCORRENCIA], "aqui o banco é consultado uma vez, para saber o que está pendente");
  assertEquals(e.enviados.length, 0);
  assertEquals(e.registrados, []);
  assertEquals(e.falhas, []);
});

Deno.test("DEF-02: lerConfiguracaoSmtp rejeita credencial parcial e ausência de auth em host não local", () => {
  const chaves = ["SMTP_HOST", "EMAIL_REMETENTE", "SMTP_SENDER", "SMTP_PORT", "SMTP_TLS", "SMTP_USER", "SMTP_PASS"];
  const backup = Object.fromEntries(chaves.map((k) => [k, Deno.env.get(k)]));
  try {
    Deno.env.set("EMAIL_REMETENTE", "noreply@frila.test");
    Deno.env.delete("SMTP_SENDER");
    Deno.env.set("SMTP_PORT", "587");
    Deno.env.delete("SMTP_TLS");

    // Host remoto sem usuário e sem senha -> rejeitado (null)
    Deno.env.set("SMTP_HOST", "smtp.provedor.example");
    Deno.env.delete("SMTP_USER");
    Deno.env.delete("SMTP_PASS");
    assertEquals(lerConfiguracaoSmtp(), null);

    // Host remoto só com usuário -> rejeitado (null)
    Deno.env.set("SMTP_USER", "user-only");
    assertEquals(lerConfiguracaoSmtp(), null);

    // Host remoto só com senha -> rejeitado (null)
    Deno.env.delete("SMTP_USER");
    Deno.env.set("SMTP_PASS", "pass-only");
    assertEquals(lerConfiguracaoSmtp(), null);

    // Host local só com usuário (parcial) -> também rejeitado (null)
    Deno.env.set("SMTP_HOST", "127.0.0.1");
    Deno.env.set("SMTP_USER", "user-only");
    Deno.env.delete("SMTP_PASS");
    assertEquals(lerConfiguracaoSmtp(), null);

    // Host local sem credenciais (Mailpit/Inbucket) -> aceito
    Deno.env.delete("SMTP_USER");
    Deno.env.delete("SMTP_PASS");
    for (const hostLocal of ["127.0.0.1", "localhost", "mailpit", "inbucket", "host.docker.internal"]) {
      Deno.env.set("SMTP_HOST", hostLocal);
      const cfgLocal = lerConfiguracaoSmtp();
      assertEquals(cfgLocal?.host, hostLocal);
      assertEquals(cfgLocal?.usuario, undefined);
      assertEquals(cfgLocal?.senha, undefined);
    }

    // Host remoto com par completo -> aceito
    Deno.env.set("SMTP_HOST", "smtp.provedor.example");
    Deno.env.set("SMTP_USER", "usuario");
    Deno.env.set("SMTP_PASS", "senha");
    const cfgRemoto = lerConfiguracaoSmtp();
    assertEquals(cfgRemoto?.host, "smtp.provedor.example");
    assertEquals(cfgRemoto?.usuario, "usuario");
    assertEquals(cfgRemoto?.senha, "senha");
  } finally {
    for (const [k, v] of Object.entries(backup)) {
      if (v !== undefined) Deno.env.set(k, v);
      else Deno.env.delete(k);
    }
  }
});

Deno.test("DEF-02: criarEnvioSmtp recusa envio com credencial parcial ou host remoto sem auth antes da rede", async () => {
  const emailTeste: Email = {
    para: "destino@frila.test",
    assunto: "Teste DEF-02",
    texto: "Corpo sintético",
  };
  const casos = [
    { host: "smtp.provedor.example", porta: 587, remetente: "noreply@frila.test", tls: false },
    { host: "smtp.provedor.example", porta: 587, remetente: "noreply@frila.test", tls: false, usuario: "so-user" },
    { host: "smtp.provedor.example", porta: 587, remetente: "noreply@frila.test", tls: false, senha: "so-pass" },
    { host: "localhost", porta: 1025, remetente: "noreply@frila.test", tls: false, usuario: "so-user" },
  ];
  for (const cfg of casos) {
    const res = await criarEnvioSmtp(cfg)(emailTeste);
    assertEquals(res, { ok: false, codigo: "falha_de_autenticacao", transitorio: false });
  }
});

function pedidoSocial(read_ct = 1, provedor = "apple"): PedidoDaFila {
  return pedido({
    read_ct,
    mensagem: {
      tipo: "identidade_social_vinculada",
      usuario_id: OCORRENCIA,
      provedor,
      email: "terceiro@frila.test",
    },
  });
}

Deno.test("aviso social usa só o endereço consultado e grava envio antes de arquivar", async () => {
  for (const [provedor, nome] of [["apple", "Apple"], ["google", "Google"]]) {
    const e = espiao([pedidoSocial(1, provedor)]);
    let pendente = true;
    e.sql.emailDoAvisoSocial = (usuarioId, recebido) => {
      assertEquals([usuarioId, recebido], [OCORRENCIA, provedor]);
      return Promise.resolve(pendente ? "titular@frila.test" : null);
    };
    e.sql.dadosDoEmail = () => { throw new Error("Não deve ler ocorrência"); };
    e.sql.registrarAvisoSocialEnviado = (usuarioId, recebido) => {
      assertEquals([usuarioId, recebido], [OCORRENCIA, provedor]);
      pendente = false;
      e.ordem.push("marcar_enviado");
      return Promise.resolve();
    };

    const resposta = await (await chamar(e, sucesso)).json();
    assertEquals(
      e.enviados.map(({ para, responderPara }) => ({ para, responderPara })),
      [{ para: "titular@frila.test", responderPara: undefined }],
    );
    assert(e.enviados[0].texto.includes(`Provedor: ${nome}\nE-mail da conta: titular@frila.test`));
    assert(!e.enviados[0].texto.includes("terceiro@frila.test"));
    assertEquals(e.ordem, ["marcar_enviado", "concluir:1"]);
    assertEquals(resposta.relatorio, [{ msg_id: 1, status: "enviado" }]);
    assertEquals((await (await chamar(e, sucesso)).json()).relatorio[0].status, "arquivado");
    assertEquals(e.enviados.length, 1);
  }
});

Deno.test("aviso social arquiva sem enviar quando a RPC recusa ou o endereço é inválido", async () => {
  // A RPC responde null para conta anonimizada, e-mail ausente ou aviso já enviado.
  for (const email of [null, "", "invalido", "titular@frila.test%0d%0a", "<titular@frila.test>", "lista,titular@frila.test"]) {
    const e = espiao([pedidoSocial()]);
    e.sql.emailDoAvisoSocial = () => Promise.resolve(email);
    await chamar(e, sucesso);
    assertEquals(e.enviados, []);
    assertEquals(e.arquivados, [1]);
  }
});

Deno.test("aviso social rejeita provedor estranho antes da consulta", async () => {
  const e = espiao([pedidoSocial(1, "externo")]);
  e.sql.emailDoAvisoSocial = () => { throw new Error("Não deve consultar"); };
  assertEquals((await (await chamar(e, sucesso)).json()).relatorio, [
    { msg_id: 1, status: "arquivado", detalhe: "pedido_invalido" },
  ]);
  assertEquals(e.enviados, []);
});

Deno.test("aviso social obedece ao retry, teto e sonda do consumidor", async () => {
  for (const [readCt, transitorio, codigo, status, sonda] of [
    [1, true, "smtp_450", "pendente", []],
    [1, false, "smtp_550", "arquivado", []],
    [TETO_DE_LEITURAS, true, "falha_de_conexao", "arquivado", ["falha_de_conexao"]],
  ] as const) {
    const e = espiao([pedidoSocial(readCt)]);
    e.sql.emailDoAvisoSocial = () => Promise.resolve("titular@frila.test");
    const res = await chamar(e, () => Promise.resolve({ ok: false, transitorio, codigo }));
    assertEquals((await res.json()).relatorio[0].status, status);
    assertEquals(e.arquivados, status === "arquivado" ? [1] : []);
    assertEquals(e.falhasOperacionais, [...sonda]);
    assertEquals(e.falhas, []);
  }
});

Deno.test("aviso social descarta erros brutos no relatório, na sonda e nos logs", async () => {
  const e = espiao([pedidoSocial(TETO_DE_LEITURAS), pedidoSocial()]);
  const bruto = "titular@frila.test token 654321";
  e.sql.emailDoAvisoSocial = () => Promise.resolve("titular@frila.test");
  const logs: unknown[][] = [];
  const originais = [console.log, console.warn, console.error] as const;
  console.log = console.warn = console.error = (...args) => { logs.push(args); };
  let chamadas = 0;
  try {
    const res = await chamar(e, () => {
      if (++chamadas === 1) throw new Error(bruto);
      return Promise.resolve({ ok: false, transitorio: true, codigo: bruto });
    });
    assertEquals((await res.json()).relatorio, [
      { msg_id: 1, status: "arquivado", detalhe: "falha_processar_aviso_social" },
      { msg_id: 1, status: "pendente", detalhe: "erro_nao_classificado" },
    ]);
    assertEquals(e.falhasOperacionais, ["falha_processar_aviso_social"]);
    assertEquals(logs, []);
  } finally {
    [console.log, console.warn, console.error] = originais;
  }
});

// ── Conteúdo escondido e decisão (0.2.139) ────────────────────────────────────

const ESCONDIDO = "7a2a1b9c-1111-4000-8000-000000000009";
const FIM = "\n\nEquipe Frila\nfrilabr.com";
const REGRA_INTIMO = "proíbem publicar nudez, conteúdo sexual e imagem de outra pessoa sem autorização";
const REGRA_VIOLENCIA = "proíbem ofender, ameaçar, assediar ou perseguir qualquer pessoa";

Deno.test("decisão: cada texto é o de frila-docs, palavra por palavra", () => {
  const para = "titular@frila.test";
  const motivo = "A foto mostra nudez";
  const EM_ANALISE = "Um conteúdo seu está em análise no Frila";
  const DECISAO = "Decisão sobre um conteúdo seu no Frila";
  const PROTOCOLO = "Decisão sobre o protocolo 3F2A1B9C";
  const casos: Array<[DadosDaDecisao, string, string]> = [
    [
      { modelo: "escondido", para, conteudo: "foto_perfil", regra: "conteudo_intimo" },
      EM_ANALISE,
      `Escondemos a sua foto de perfil no Frila, de forma automática e provisória, enquanto a equipe analisa se está de acordo com as Regras da Comunidade, que ${REGRA_INTIMO}. A sua conta, as suas candidaturas e os seus turnos não mudam. Uma pessoa da equipe decide em até 24 horas, e você recebe o resultado por e-mail. Se você discorda, conteste respondendo a este e-mail. Respondemos em até 24 horas. Até lá, uma foto nova também não aparece.`,
    ],
    [
      // 22h de 12/01 em Brasília: a data é a de quem lê.
      { modelo: "escondido", para, conteudo: "texto_vaga", regra: "violencia_mulher", inicio_em: "2027-01-13T01:00:00+00:00" },
      EM_ANALISE,
      `Escondemos o texto da sua vaga de 12/01/2027 no Frila, de forma automática e provisória, enquanto a equipe analisa se está de acordo com as Regras da Comunidade, que ${REGRA_VIOLENCIA}. Enquanto a equipe analisa, a sua conta, as suas candidaturas e os seus turnos não mudam. Uma pessoa da equipe decide em até 24 horas, e você recebe o resultado por e-mail. Se você discorda, conteste respondendo a este e-mail. Respondemos em até 24 horas.`,
    ],
    [
      { modelo: "retirado", para, conteudo: "foto_perfil", regra: "conteudo_intimo", motivo },
      DECISAO,
      `A equipe analisou e retirou do ar a sua foto de perfil. Motivo: ${motivo}. Pelas Regras da Comunidade, é proibido publicar nudez, conteúdo sexual e imagem de outra pessoa sem autorização. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.`,
    ],
    [
      // Texto de vaga com turno cancelado: a frase entra antes do convite a contestar.
      { modelo: "retirado", para, conteudo: "texto_vaga", regra: "ofensa", motivo, inicio_em: "2027-01-13T01:00:00+00:00", turnos_cancelados: true },
      DECISAO,
      `A equipe analisou e retirou do ar o texto da sua vaga de 12/01/2027. Motivo: ${motivo}. Pelas Regras da Comunidade, é proibido ofender, ameaçar, assediar ou perseguir qualquer pessoa. Os turnos desta vaga que ainda não tinham começado foram cancelados, sem falta para ninguém. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.`,
    ],
    [
      { modelo: "voltou", para, conteudo: "texto_perfil", regra: "violencia_mulher" },
      DECISAO,
      "A equipe terminou a análise e o texto do seu perfil voltou a aparecer no Frila. Motivo: está de acordo com as Regras da Comunidade. Você não precisa fazer nada.",
    ],
    [
      { modelo: "voltou_sem_aviso", para, conteudo: "foto_perfil" },
      DECISAO,
      "Escondemos a sua foto de perfil por um período, para análise. A equipe terminou, e a sua foto de perfil voltou a aparecer no Frila. Motivo: está de acordo com as Regras da Comunidade. Você não precisa fazer nada.",
    ],
    [
      { modelo: "apagado", para, conteudo: "texto_perfil" },
      DECISAO,
      "A equipe terminou a análise do texto do seu perfil e não encontrou nada contra as Regras da Comunidade. O conteúdo não volta a aparecer com esta decisão. Você não precisa fazer nada.",
    ],
    [
      { modelo: "denuncia_retirado", para, protocolo: OCORRENCIA, motivo },
      PROTOCOLO,
      `A equipe analisou a denúncia de protocolo 3F2A1B9C e retirou o conteúdo do ar. Motivo: ${motivo}. Se você discorda de algo nesta decisão, conteste em até 5 dias úteis, respondendo a este e-mail.`,
    ],
    [
      { modelo: "denuncia_mantido", para, protocolo: OCORRENCIA, motivo },
      PROTOCOLO,
      `A equipe analisou a denúncia de protocolo 3F2A1B9C e manteve o conteúdo no ar. Motivo: ${motivo}. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.`,
    ],
    [
      { modelo: "denuncia_apagado", para, protocolo: OCORRENCIA, motivo },
      PROTOCOLO,
      `A equipe terminou a análise do protocolo 3F2A1B9C e não encontrou descumprimento das Regras da Comunidade. Motivo: ${motivo}. O conteúdo que você apontou não está mais no Frila. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.`,
    ],
    [
      { modelo: "denuncia_fora", para, protocolo: OCORRENCIA },
      PROTOCOLO,
      [
        "A equipe analisou o protocolo 3F2A1B9C. O conteúdo que você apontou não está no Frila, por isso não conseguimos tirá-lo do ar. O que fazer agora:",
        "1. Denuncie no próprio site ou aplicativo onde ele está. Procure a opção de imagem íntima ou de violência.",
        "2. Guarde o link, a data e o nome do perfil. Se aparecer alguém com menos de 18 anos, não salve nem copie a imagem.",
        "3. Registre ocorrência na Polícia Civil.",
        "4. Se for imagem íntima sua, feita quando você já tinha 18 anos, o StopNCII ajuda a barrar cópias, de graça e sem você enviar a imagem: https://stopncii.org/?lang=pt-br",
        "5. Se a pessoa tiver menos de 18 anos, ligue 100 (Disque 100).",
        "",
        "Em perigo, ligue 190. Para violência contra a mulher, ligue 180, grátis, a qualquer hora.",
        "Se o conteúdo estiver no Frila, escreva para suporte@frilabr.com com o protocolo e diga onde ele aparece.",
      ].join("\n"),
    ],
  ];
  for (const [d, assunto, corpo] of casos) {
    const abertura = d.modelo.startsWith("denuncia_") ? ABERTURA_PROTOCOLO : ABERTURA_PUBLICOU;
    assertEquals(decisaoSobreConteudo(d), { assunto, texto: `${abertura}\n\n${corpo}${FIM}` }, d.modelo);
  }

  assertEquals(avisoSemIdentificacao(OCORRENCIA), {
    assunto: "Falta um dado no seu aviso, protocolo 3F2A1B9C",
    texto:
      `${ABERTURA_PROTOCOLO}\n\nRecebemos o seu aviso, protocolo 3F2A1B9C, mas ele ainda não permite identificar o conteúdo. Responda a este e-mail, sem mandar a imagem, com o link ou mais detalhes: em que parte do Frila você viu, quando e qual é o conteúdo. Assim que ele for identificado, começa a contar o prazo para sair do ar ou para explicarmos a decisão. Em perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.${FIM}`,
  });
});

Deno.test("caso separado: quem denunciou recebe só o recibo, em qualquer motivo, e a equipe lê quem chamar", () => {
  for (const extra of [{ motivo: "conteudo_intimo", decidir_ate: "2026-09-30T14:00:00+00:00", conteudo_oculto: true }, { motivo: "outro" }]) {
    const d = dados({ ...extra, separada: true });
    assertEquals(denunciaParaAutor(d), {
      assunto: "Recebemos o seu aviso, protocolo 3F2A1B9C",
      texto: `${ABERTURA_PROTOCOLO}\n\nRecebemos o seu aviso, protocolo 3F2A1B9C. Uma pessoa da equipe vai olhar com prioridade. Guarde este número.${FIM}`,
    });
    assertStringIncludes(denunciaParaEquipe(d).texto, "Chame agora o Jurídico e um dos sócios.");
  }
  assertStringIncludes(denunciaParaEquipe(dados({ aviso_segurado: true })).texto, "Quem publicou ainda não foi avisado");
  assert(!denunciaParaEquipe(dados()).texto.includes("Jurídico"));
  assertStringIncludes(alertaParaEquipe("caso_separado_3f2a1b9c", 1).texto, "Chame agora o Jurídico e um dos sócios.");
  assert(!alertaParaEquipe("moderacao_vencida", 1).texto.includes("Jurídico"));
});

Deno.test("foto por motivo comum: os mesmos e-mails, e o primeiro aviso é um texto só, sem regra (J31)", () => {
  const base = { criada_em: "2026-09-29T14:00:00+00:00", decidir_ate: "2026-09-30T14:00:00+00:00" };
  for (const motivo of ["assedio", "discriminacao", "risco_seguranca", "outro"]) {
    const saiu = dados({ ...base, motivo, conteudo_oculto: true });
    assertEquals(denunciaParaEquipe(saiu).assunto, "[Frila] Denúncia 3F2A1B9C · responder em até 24 horas");
    assertStringIncludes(denunciaParaEquipe(saiu).texto, "Prazo: até 24 horas da abertura (30/09/2026 às 11:00)");
    assertStringIncludes(denunciaParaAutor(saiu).texto, "O conteúdo já saiu do ar, e uma pessoa da equipe decide em até 24 horas.");
    const m = decisaoSobreConteudo({ modelo: "escondido", para: "x@frila.test", conteudo: "foto_perfil", regra: motivo })!;
    assertEquals(m, {
      assunto: "Um conteúdo seu está em análise no Frila",
      texto: `${ABERTURA_PUBLICOU}

Escondemos a sua foto de perfil no Frila, de forma automática e provisória, enquanto a equipe analisa se ela está de acordo com as Regras da Comunidade. Ainda não há decisão. Em foto, as Regras proíbem, por exemplo, ofensa, discriminação, nudez, conteúdo sexual, violência e imagem de outra pessoa sem autorização: https://frilabr.com/comunidade. A sua conta, as suas candidaturas e os seus turnos não mudam. Uma pessoa da equipe decide em até 24 horas, e você recebe o resultado por e-mail. Até lá, uma foto nova também não aparece. Se você discorda, conteste respondendo a este e-mail.${FIM}`,
    }, motivo);
    assertEquals(decisaoSobreConteudo({ modelo: "escondido", para: "x@frila.test", conteudo: "texto_vaga", regra: motivo }), null, "o texto é só da foto");
  }
  // Não saiu do ar sozinha: a equipe lê por quê, e quem denunciou lê só que a equipe foi avisada.
  for (const [freio, frase] of [["limite", "passou do limite de denúncias do dia"], ["ma_fe", "má-fé reconhecidas"]]) {
    const ficou = dados({ ...base, motivo: "outro", conteudo_oculto: false, freio });
    assertStringIncludes(denunciaParaEquipe(ficou).texto, "Nada saiu do ar sozinho.");
    assertStringIncludes(denunciaParaEquipe(ficou).texto, frase);
    assertEquals(denunciaParaAutor(ficou), denunciaParaAutor({ ...ficou, freio: undefined }));
    assertStringIncludes(denunciaParaAutor(ficou).texto, "A equipe já foi avisada e responde em até 24 horas.");
  }
  // Com a chave desligada nada disto vem do banco, e os textos são os de sempre.
  assertStringIncludes(denunciaParaEquipe(dados({ motivo: "outro" })).assunto, "até 24 horas com foto, 5 dias úteis sem foto");
});

Deno.test("má-fé: os textos do J33 e do J35 a J37, palavra por palavra, e nada de quem foi denunciado", () => {
  const base = { para: "x@frila.test", protocolo: OCORRENCIA, motivo: "O relato descreve um fato que não aconteceu" };
  const inicio = "Uma pessoa da equipe analisou a denúncia que você enviou, de protocolo 3F2A1B9C, e concluiu que ela foi feita de má-fé. Motivo: O relato descreve um fato que não aconteceu. ";
  const fim = "Se você discorda, conteste em até 5 dias úteis pelo e-mail suporte@frilabr.com, com o número do protocolo. Uma pessoa da equipe responde em até 5 dias úteis.";
  const segunda = (vez: string) =>
    `${inicio}Foi a ${vez} vez em 90 dias. Por isso, até 01/05/2027, as fotos que você denunciar esperam a análise da equipe antes de sair do ar. Isso não vale para imagem íntima nem para violência contra a mulher, que continuam com efeito imediato. Você pode continuar denunciando. ${fim}`;
  const desfeita = "Revimos a decisão sobre a denúncia de protocolo 3F2A1B9C. Resultado: ela não é mais considerada de má-fé. Motivo: O relato descreve um fato que não aconteceu.";
  // 2h de 02/05 em UTC ainda é dia 1º em Brasília.
  const ate = "2027-05-02T02:00:00+00:00";
  for (const [d, corpo] of [
    [{ ...base, modelo: "ma_fe" }, `${inicio}Você pode continuar denunciando, e nada muda agora. Se isso acontecer de novo em 90 dias, as fotos que você denunciar deixam de sair do ar na hora e esperam a análise da equipe. ${fim}`],
    [{ ...base, modelo: "ma_fe_sem_automatico", vezes: 2, ate }, segunda("segunda")],
    [{ ...base, modelo: "ma_fe_sem_automatico", vezes: 3, ate }, segunda("terceira")],
    [{ ...base, modelo: "ma_fe_sem_automatico", vezes: 5, ate }, segunda("quinta")],
    [{ ...base, modelo: "ma_fe_sem_automatico", vezes: 6, ate }, segunda("sexta")],
    [{ ...base, modelo: "ma_fe_sem_automatico", vezes: 10, ate }, segunda("décima")],
    [{ ...base, modelo: "ma_fe_sem_automatico", vezes: 11, ate }, segunda("décima primeira")],
    [{ ...base, modelo: "ma_fe_sem_automatico", vezes: 27, ate }, segunda("vigésima sétima")],
    [{ ...base, modelo: "ma_fe_sem_automatico", vezes: 4, ate }, segunda("quarta")],
    [{ ...base, modelo: "ma_fe_desfeita" }, desfeita],
    [{ ...base, modelo: "ma_fe_desfeita", efeito: "voltou" }, `${desfeita} Com isso, as fotos que você denunciar voltam a poder sair do ar na hora, antes da análise da equipe.`],
    [{ ...base, modelo: "ma_fe_desfeita", efeito: "continua", ate }, `${desfeita} Mesmo assim, até 01/05/2027, as fotos que você denunciar esperam a análise da equipe antes de sair do ar, por causa de outras decisões. Isso não vale para imagem íntima nem para violência contra a mulher, que continuam com efeito imediato.`],
  ] as Array<[DadosDaDecisao, string]>) {
    assertEquals(decisaoSobreConteudo(d), { assunto: "Decisão da equipe sobre o protocolo 3F2A1B9C", texto: `${ABERTURA_PROTOCOLO}\n\n${corpo}${FIM}` }, d.modelo);
  }
  for (const d of [{ modelo: "ma_fe", motivo: undefined }, { modelo: "ma_fe", protocolo: undefined }, { modelo: "ma_fe_sem_automatico" }, { modelo: "ma_fe_sem_automatico", vezes: 1, ate }, { modelo: "ma_fe_sem_automatico", vezes: 2, ate: "x" }, { modelo: "ma_fe_outra" }, { modelo: "ma_fe_desfeita", efeito: "continua" as const }, { modelo: "ma_fe_desfeita", efeito: "outro" as "voltou", ate }]) {
    assertEquals(decisaoSobreConteudo({ ...base, ...d }), null, JSON.stringify(d));
  }
});

Deno.test("denúncia repetida: com o motivo liberado, a decisão anterior vai no lugar do recebimento, sem falar da outra denúncia", () => {
  const base = { motivo: "violencia_mulher", decidir_ate: "2026-09-30T14:00:00+00:00", conteudo_oculto: false, mantido_antes: true };
  const com = dados({ ...base, resposta_pronta: "A foto mostra o salão vazio" });
  assertEquals(denunciaParaAutor(com), {
    assunto: "Recebemos o seu aviso, protocolo 3F2A1B9C",
    texto: `${ABERTURA_PROTOCOLO}

Recebemos a sua denúncia. A equipe já tinha analisado este conteúdo, e ele continua no Frila.

Motivo da decisão: A foto mostra o salão vazio.

Uma pessoa da equipe também vai ler o que você escreveu, em até 24 horas. Se a decisão mudar, ou se você trouxe algo novo, você recebe outro e-mail.

Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.

Não contamos a quem publicou quem fez a denúncia.

Em perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.${FIM}`,
  });
  assertStringIncludes(denunciaParaEquipe(com).texto, "se houver fato novo, decida; se não, encerre");
  const sem = dados({ ...base, resposta_pronta: null });
  assertStringIncludes(denunciaParaAutor(sem).texto, "A equipe já foi avisada e responde em até 24 horas.");
  assert(!denunciaParaAutor(sem).texto.includes("já tinha analisado"));
  assertStringIncludes(denunciaParaEquipe(sem).texto, "ainda não recebeu resposta");
  assert(!denunciaParaAutor(dados({ ...com, separada: true })).texto.includes("já tinha analisado"), "caso separado: só o recibo");
});

Deno.test("decisão: o conteúdo se nomeia sem apontar quem leu, e sem repetir 'no Frila'", () => {
  for (const [conteudo, nome] of [
    ["foto_perfil", "a sua foto de perfil no Frila"],
    ["texto_perfil", "o texto do seu perfil no Frila"],
    ["texto_vaga", "o texto da sua vaga no Frila"],
    ["recado_chamada", "um texto seu no Frila"],
    ["motivo_cancelamento", "um texto seu no Frila"],
  ]) {
    const e = (modelo: string) => decisaoSobreConteudo({ modelo, para: "x@frila.test", conteudo, regra: "conteudo_intimo", motivo: "A foto mostra nudez" })!.texto;
    assertStringIncludes(e("escondido"), `Escondemos ${nome}, de forma`);
    assertEquals(e("escondido").includes("uma foto nova"), conteudo === "foto_perfil");
    for (const modelo of ["escondido", "retirado", "voltou", "voltou_sem_aviso", "apagado"]) {
      assertEquals(/no Frila no Frila|recado|cancelamento|chamada/.test(e(modelo)), false, `${conteudo} ${modelo}`);
    }
  }
});

Deno.test("decisão: assunto e primeira linha não dizem do que se trata; a quem publicou, nada fala em denúncia", () => {
  for (const modelo of ["escondido", "retirado", "voltou", "voltou_sem_aviso", "apagado", "denuncia_retirado", "denuncia_mantido", "denuncia_apagado", "denuncia_fora"]) {
    for (const regra of ["conteudo_intimo", "violencia_mulher"]) {
      // Na retirada, a regra é a que a equipe escolheu.
      const chave = modelo === "retirado" && regra === "violencia_mulher" ? "ofensa" : regra;
      const m = decisaoSobreConteudo({ modelo, para: "x@frila.test", conteudo: "foto_perfil", regra: chave, motivo: "A foto mostra nudez", protocolo: OCORRENCIA })!;
      const [primeira, vazia] = m.texto.split("\n");
      assertEquals(vazia, "", "uma linha em branco depois da primeira");
      assertEquals(/[ií]ntim|nudez|viol[eê]ncia|den[uú]nci|mulher|crian[cç]a|retir|mant/i.test(m.assunto + primeira), false, modelo);
      if (modelo.startsWith("denuncia_")) continue;
      const tudo = `${m.assunto}\n${m.texto}`;
      assertEquals(/den[uú]nci|v[ií]tima|protocolo|violência|contra a mulher|conteudo_|violencia_/i.test(tudo), false, `${modelo}: ${tudo}`);
      assertEquals(tudo.includes(OCORRENCIA) || tudo.includes(protocoloCurto(OCORRENCIA)), false);
    }
  }
});

Deno.test("decisão: a função diz ao banco que sabe mandar, e segue se o banco ainda não souber ouvir", async () => {
  for (const falha of [false, true]) {
    const e = espiao([pedido()]);
    let vezes = 0;
    e.sql.confirmarDecisoes = () => {
      vezes++;
      return falha ? Promise.reject(new Error("função não existe")) : Promise.resolve();
    };
    await chamar(e, sucesso);
    assertEquals([vezes, e.enviados.length, e.arquivados], [1, 2, [1]]);
  }
});

Deno.test("retirada: a regra é um item das Regras da Comunidade, e o banco aceita os mesmos", () => {
  for (const [regra, frase] of Object.entries(REGRAS_DA_COMUNIDADE)) {
    const m = decisaoSobreConteudo({ modelo: "retirado", para: "x@frila.test", conteudo: "foto_perfil", regra, motivo: "A foto mostra o salão" })!;
    assertStringIncludes(m.texto, `Motivo: A foto mostra o salão. Pelas Regras da Comunidade, é proibido ${frase.replace("proíbem ", "")}. Se você discorda`);
  }
  // O item das Regras publicadas em frilabr.com/comunidade, seção 1: "Publicar [...] qualquer conteúdo envolvendo crianças e adolescentes".
  assertEquals(REGRAS_DA_COMUNIDADE.crianca, "proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes");
  // A lista da operação é a mesma; quem a confere é o pgTAP 994, que tenta retirar com cada chave.
  const migracao = Deno.readTextFileSync(new URL("../../migrations/20261224310000_denuncia_foto_e_limites.sql", import.meta.url));
  const listas = [...migracao.matchAll(/regra_aplicada in \(([^)]*)\)/g)].map((l) => l[1].split(",").map((x) => x.trim().replaceAll("'", "")));
  assertEquals(listas, [Object.keys(REGRAS_DA_COMUNIDADE)]);
});

Deno.test("decisão: faltou um dado, não sai frase quebrada", () => {
  const base = { para: "x@frila.test", conteudo: "foto_perfil", regra: "conteudo_intimo", motivo: "A foto mostra nudez", protocolo: OCORRENCIA };
  for (const d of [
    { ...base, modelo: "escondido", regra: "crianca" },
    { ...base, modelo: "escondido", regra: "ofensa" },
    { ...base, modelo: "retirado", regra: null },
    { ...base, modelo: "retirado", regra: "violencia_mulher" },
    { ...base, modelo: "retirado", motivo: undefined },
    { ...base, modelo: "voltou", conteudo: "nome" },
    { ...base, modelo: "denuncia_mantido", motivo: undefined },
    { ...base, modelo: "denuncia_fora", protocolo: undefined },
    { ...base, modelo: "denuncia_retirado", protocolo: undefined },
    { ...base, modelo: "outro" },
  ]) assertEquals(decisaoSobreConteudo(d), null, JSON.stringify(d));
});

const PEDIDOS_DE_DECISAO = [
  ["conteudo_escondido", { escondido_id: ESCONDIDO }, ESCONDIDO],
  ["decisao_conteudo", { escondido_id: ESCONDIDO }, ESCONDIDO],
  ["decisao_reanalise", { escondido_id: ESCONDIDO }, ESCONDIDO],
  ["decisao_desfeita", { aviso_id: ESCONDIDO }, ESCONDIDO],
  ["decisao_denuncia", { ocorrencia_id: OCORRENCIA }, OCORRENCIA],
  ["ma_fe", { ocorrencia_id: OCORRENCIA }, OCORRENCIA],
] as const;

Deno.test("decisão: cada pedido manda um e-mail a uma pessoa, registra e arquiva; repetido, não manda de novo", async () => {
  for (const [tipo, corpo, id] of PEDIDOS_DE_DECISAO) {
    const e = espiao([pedido({ mensagem: { tipo, ...corpo, para: "terceiro@frila.test" } })]);
    let pendente = true;
    e.sql.dadosDoEmail = () => { throw new Error("Não deve ler a ocorrência"); };
    e.sql.dadosDaDecisao = (t, i) => {
      assertEquals([t, i], [tipo, id]);
      return Promise.resolve(pendente ? { modelo: "voltou", para: "titular@frila.test", conteudo: "foto_perfil" } : null);
    };
    e.sql.registrarDecisaoEnviada = (t, i) => {
      e.ordem.push(`registrar:${t}:${i}`);
      pendente = false;
      return Promise.resolve();
    };
    const extras = { caixaDaEquipe: EQUIPE, caixaDosCasos: CASOS, caixaResponderPara: RESPONDER };
    assertEquals((await (await chamar(e, sucesso, extras)).json()).relatorio, [{ msg_id: 1, status: "enviado" }]);
    assertEquals(e.enviados.map((m) => [m.para, m.responderPara]), [["titular@frila.test", RESPONDER]]);
    assertEquals(e.ordem, [`registrar:${tipo}:${id}`, "concluir:1"]);
    assertEquals((await (await chamar(e, sucesso, extras)).json()).relatorio[0].detalhe, "nada_pendente");
    assertEquals(e.enviados.length, 1);
  }
});

Deno.test("decisão: 'voltou a aparecer' espera o primeiro aviso, e desiste no teto", async () => {
  for (const [read_ct, status] of [[1, "pendente"], [TETO_DE_LEITURAS, "arquivado"]] as const) {
    const e = espiao([pedido({ read_ct, mensagem: { tipo: "decisao_conteudo", escondido_id: ESCONDIDO } })]);
    e.sql.dadosDaDecisao = () => Promise.resolve({ aguardar: true });
    assertEquals((await (await chamar(e, sucesso)).json()).relatorio[0].status, status);
    assertEquals([e.enviados.length, e.arquivados.length], [0, status === "arquivado" ? 1 : 0]);
  }
});

Deno.test("decisão: pedido sem id certo não consulta o banco, e recusa do provedor não marca como enviado", async () => {
  for (const escondido_id of [undefined, 7, "x", `${ESCONDIDO}'--`]) {
    const e = espiao([pedido({ mensagem: { tipo: "decisao_conteudo", escondido_id } })]);
    e.sql.dadosDaDecisao = () => { throw new Error("Não deve consultar"); };
    assertEquals((await (await chamar(e, sucesso)).json()).relatorio[0].detalhe, "pedido_invalido");
  }
  for (const [read_ct, transitorio, status, rastro] of [
    [1, true, "pendente", []],
    [TETO_DE_LEITURAS, true, "arquivado", ["smtp_450"]],
    [1, false, "arquivado", ["smtp_450"]],
  ] as const) {
    const e = espiao([pedido({ read_ct, mensagem: { tipo: "decisao_denuncia", ocorrencia_id: OCORRENCIA } })]);
    e.sql.dadosDaDecisao = () => Promise.resolve({ modelo: "denuncia_mantido", para: "titular@frila.test", protocolo: OCORRENCIA, motivo: "A foto mostra o salão" });
    e.sql.registrarDecisaoEnviada = () => { throw new Error("Não saiu"); };
    const res = await (await chamar(e, () => Promise.resolve({ ok: false, transitorio, codigo: "smtp_450" }))).json();
    assertEquals(res.relatorio[0].status, status);
    assertEquals([e.falhasOperacionais, e.arquivados], [[...rastro], status === "arquivado" ? [1] : []]);
  }
});

Deno.test("decisão: dado incompleto ou endereço com quebra de linha não sai, e deixa rastro sem dado pessoal", async () => {
  for (const [dados, rastro] of [
    [{ modelo: "retirado", para: "titular@frila.test", conteudo: "foto_perfil", regra: null, motivo: "A foto mostra nudez" }, "modelo_incompleto"],
    [{ modelo: "voltou", para: "titular@frila.test\r\nBcc: x@frila.test", conteudo: "foto_perfil" }, "destinatario_invalido"],
  ] as const) {
    const e = espiao([pedido({ mensagem: { tipo: "decisao_conteudo", escondido_id: ESCONDIDO } })]);
    e.sql.dadosDaDecisao = () => Promise.resolve(dados);
    await chamar(e, sucesso);
    assertEquals([e.enviados.length, e.falhasOperacionais, e.arquivados], [0, [rastro], [1]]);
  }
});

// O assunto e a primeira linha aparecem na tela bloqueada, onde outra pessoa pode ler.
Deno.test("denúncia, para quem denuncia: assunto e primeira linha não dizem que é uma denúncia", () => {
  for (const motivo of ["assedio", "discriminacao", "risco_seguranca", "outro"]) {
    const m = denunciaParaAutor(dados({ motivo }));
    assertEquals(m.assunto, "Recebemos o seu aviso, protocolo 3F2A1B9C");
    assert(m.texto.startsWith(
      "Olá! Este e-mail é da equipe do Frila e trata do protocolo 3F2A1B9C. Se puder, leia os detalhes abaixo em um lugar reservado.\n\nRecebemos sua denúncia",
    ));
    assertStringIncludes(m.texto, OCORRENCIA);
  }
});

Deno.test("alerta: o aviso sem conta com um perfil só diz isso a quem abre", () => {
  const frase = "Há um perfil só com o que foi informado, e nada saiu do ar sozinho. Abra o caso agora.";
  assert(alertaParaEquipe("aviso_um_perfil_0123abcd", 1).texto.includes(frase));
  assert(!alertaParaEquipe("denuncia_urgente_0123abcd", 1).texto.includes(frase));
});

Deno.test("alerta: o aviso sem conta diz que segue no ar, o fato novo e o defeito na página", () => {
  const texto = (codigo: string, valor = 1) => alertaParaEquipe(codigo, valor).texto;
  assert(texto("aviso_segue_no_ar_0123abcd").includes("O conteúdo SEGUE NO AR: o automático não o escondeu."));
  assert(texto("aviso_fato_novo_0123abcd").includes("Fato novo em um aviso sem conta. Abra o caso agora."));
  assert(texto("aviso_possivel_defeito_na_pagina", 9).includes("Pode ser defeito na página"));
  assert(!texto("denuncia_urgente_0123abcd").includes("SEGUE NO AR"));
});

Deno.test("alerta: o teto de recibos cheio diz o que muda para quem avisa", () => {
  const frase = "O teto de recibos por hora encheu. Os avisos continuam entrando, mas quem avisar agora não recebe o recibo por e-mail.";
  assertStringIncludes(alertaParaEquipe("aviso_recibos_no_teto", 30).texto, frase);
  assert(!alertaParaEquipe("avisos_sem_conta", 30).texto.includes(frase));
});

Deno.test("alerta de turno a resolver pede o roteiro e não repete dado da vaga", () => {
  const m = alertaParaEquipe("turno_com_dado_a_resolver_0123abcd");
  assertStringIncludes(m.assunto, "turno_com_dado_a_resolver_0123abcd");
  assertStringIncludes(m.texto, "Há um turno por terminar que pede a equipe antes dele.");
});

Deno.test("alerta: classificado, com o protocolo curto e o prazo, e os dois acréscimos", () => {
  const primeiro = alertaParaEquipe("classificado_sem_analise_0123abcd", undefined, null, { prazo: "14/02 09:00" });
  assertStringIncludes(primeiro.texto, "Protocolo 0123abcd: conteúdo classificado como de criança ou adolescente sem a análise registrada.");
  assertStringIncludes(primeiro.texto, "Prazo: 14/02 09:00.");
  assert(!primeiro.texto.includes("não combinam") && !primeiro.texto.includes("Jurídico"), primeiro.texto);
  const completo = alertaParaEquipe("classificado_sem_analise_0123abcd", undefined, null, { prazo: "x", revisar: true, chamar: true });
  assertStringIncludes(
    completo.texto,
    "Protocolo 0123abcd: a marca e a classificação não combinam. O conteúdo continua guardado. Revise as duas hoje.",
  );
  assertStringIncludes(completo.texto, "Chame também o Jurídico e o Maestro.");
  assert(!completo.texto.includes("Prazo:"), completo.texto);
});

Deno.test("alerta: classificado, vários num aviso só", () => {
  const varios = alertaParaEquipe("classificado_sem_analise_varios", undefined, null, {
    quantidade: 3,
    prazo: "14/02 09:00",
    revisar: ["0123abcd", "texto solto"],
  });
  assertStringIncludes(varios.texto, "3 conteúdos classificados como de criança ou adolescente sem a análise registrada.");
  assertStringIncludes(varios.texto, "Prazo mais curto: 14/02 09:00.");
  assertStringIncludes(varios.texto, "Protocolo 0123abcd: a marca e a classificação não combinam.");
  assert(!varios.texto.includes("texto solto") && !varios.texto.includes("Jurídico"), varios.texto);
});

Deno.test("alerta: o aviso depois da guarda, com o protocolo curto", () => {
  const guarda = alertaParaEquipe(`apagamento_em_7_dias_guarda_${"e".repeat(32)}`, undefined, null, { protocolo: "0123abcd" });
  assertStringIncludes(guarda.assunto, "apagamento_em_7_dias_guarda_0123abcd");
  assert(!guarda.assunto.includes("e".repeat(8)), guarda.assunto);
  assertStringIncludes(guarda.texto, "não se apaga antes de 7 dias deste aviso");
  assert(!guarda.texto.includes("em até 7 dias"), guarda.texto);
});

Deno.test("alerta: o caso separado diz o prazo, sem o motivo no assunto nem no texto", () => {
  const prazo = alertaParaEquipe("caso_separado_prazo_0123abcd", undefined, null, { prazo: "14/02 09:00" });
  assertStringIncludes(prazo.texto, "Caso separado esperando decisão. Prazo: 14/02 09:00.");
  const comunicar = alertaParaEquipe("caso_separado_comunicar_0123abcd", undefined, null, { prazo: "14/02 09:00" });
  assertStringIncludes(comunicar.texto, "Caso separado esperando comunicação. Prazo: 14/02 09:00.");
  const semMarca = alertaParaEquipe("caso_separado_sem_marca", 2);
  assertStringIncludes(semMarca.texto, "Há caso separado sem marca. Uma pessoa precisa olhar.");
  const baixado = alertaParaEquipe("caso_separado_baixado_0123abcd", 1);
  assertStringIncludes(baixado.texto, "Caso separado: a marca de indício foi baixada. Confira.");
  const falhou = alertaParaEquipe("caso_separado_guarda_falhou", 1);
  assertStringIncludes(falhou.texto, "A guarda do caso separado falhou na rotina. Olhe hoje.");
  const menor = alertaParaEquipe("caso_separado_prazo_menor_0123abcd", 1);
  assertStringIncludes(menor.texto, "Caso separado: o fim da guarda diminuiu com a correção da data. Confira.");
  assert(!menor.texto.includes("Prazo:"));
  const ficou = alertaParaEquipe("caso_separado_arquivo_ficou_0123abcd", 1);
  assertStringIncludes(ficou.texto, "o arquivo original ainda existe");
  assertStringIncludes(alertaParaEquipe("ordem_sem_juiz_0123abcd", 1).texto, "sem ordem judicial há 60 dias");
  assertStringIncludes(alertaParaEquipe("ordem_sem_data_0123abcd", 1).texto, "revisão de 6 meses");
  assertStringIncludes(alertaParaEquipe("contestacao_vencida_0123abcd", 1).texto, "não se apaga");
  assertStringIncludes(alertaParaEquipe("apagamento_em_7_dias_0123abcd", 1).texto, "contestação sem resposta no e-mail");
  assertStringIncludes(alertaParaEquipe("apagamento_em_7_dias_turno_0123abcd", 1).texto, "avise quem tem o turno");
  assert(!alertaParaEquipe("apagamento_em_7_dias_0123abcd", 1).texto.includes("avise quem tem o turno"));
  const parecida = alertaParaEquipe("foto_parecida_sem_comparar_0123abcd", 1);
  assertStringIncludes(parecida.texto, "há mais de 24 horas sem comparação. Compare hoje (moderar.sh parecidas).");
  assert(!/crian|adolescente|menor/i.test(parecida.assunto + parecida.texto), parecida.texto);
  for (const m of [prazo, comunicar, semMarca, baixado, falhou, ficou]) assert(!/crian|adolescente|menor/i.test(m.assunto + m.texto), m.texto);
  assert(!alertaParaEquipe("caso_separado_prazo_0123abcd", undefined, null, { prazo: "texto livre" }).texto.includes("Prazo:"));
});

Deno.test("alerta: o junto diz quantos, quantos no ar e o prazo mais próximo, e não aceita texto livre", () => {
  const texto = (detalhes: Record<string, unknown>) => alertaParaEquipe("avisos_sem_conta", 5, null, detalhes).texto;
  const cheio = texto({ valor: 5, no_ar: 2, prazo: "11/02 14:00" });
  assert(cheio.includes("Avisos sem conta esperando uma pessoa: 5."), cheio);
  assert(cheio.includes("Destes, 2 com o conteúdo SEGUINDO NO AR."));
  assert(cheio.includes("Prazo mais próximo: 11/02 14:00."));
  assert(!texto({ valor: 5, no_ar: 0, prazo: "11/02 14:00" }).includes("SEGUINDO NO AR"));
  assert(!texto({ valor: 5, no_ar: "dois", prazo: "escreva para alguem@exemplo.invalid" }).includes("@"));
});

Deno.test("alerta: os avisos de vítima que passam do teto dizem quantos e o prazo, sem texto livre", () => {
  const texto = (detalhes: Record<string, unknown>) => alertaParaEquipe("avisos_de_vitimas", 3, null, detalhes).texto;
  const cheio = texto({ valor: 3, prazo: "11/02 14:00" });
  assert(cheio.includes("Há mais avisos de vítima do que cabe em um alerta para cada um."), cheio);
  assert(cheio.includes("Avisos de vítima ou representante, com o conteúdo NO AR: 3."));
  assert(cheio.includes("Prazo mais próximo: 11/02 14:00."));
  assert(!texto({ valor: "três", prazo: "escreva para alguem@exemplo.invalid" }).includes("@"));
});

Deno.test("alerta: o junto diz quantos são de vítima", () => {
  const texto = alertaParaEquipe("avisos_sem_conta", 5, null, { valor: 5, no_ar: 2, vitimas: 1 }).texto;
  assert(texto.includes("De quem é a vítima ou a representa, no ar: 1."), texto);
});

Deno.test("decisão: quando uma pessoa escondeu, o primeiro aviso não diz que foi automático", () => {
  for (const regra of ["conteudo_intimo", "outro"]) {
    const texto = (por_pessoa?: boolean) => decisaoSobreConteudo({ modelo: "escondido", para: "x@frila.test", conteudo: "foto_perfil", regra, por_pessoa })!.texto;
    assertStringIncludes(texto(true), "Escondemos a sua foto de perfil no Frila, de forma provisória, enquanto");
    assert(!texto(true).includes("automática"), regra);
    assertStringIncludes(texto(), "de forma automática e provisória");
  }
});


Deno.test("alerta: o junto diz quantos são de criança e traz o roteiro do caso separado", () => {
  for (const codigo of ["avisos_sem_conta", "avisos_de_vitimas"]) {
    const texto = (criancas: unknown) => alertaParaEquipe(codigo, 3, null, { valor: 3, criancas }).texto;
    assertStringIncludes(texto(2), "De criança ou adolescente: 2.");
    assertStringIncludes(texto(2), "Este caso segue o roteiro próprio. Chame agora o Jurídico e um dos sócios.");
    for (const nenhum of [0, undefined, "um"]) assert(!texto(nenhum).includes("Jurídico"), `${codigo} ${nenhum}`);
  }
});

Deno.test("alerta: o junto e o das vítimas trazem todos os protocolos, e nada que não seja protocolo", () => {
  const muitos = Array.from({ length: 300 }, (_, i) => i.toString(16).padStart(8, "0"));
  for (const codigo of ["avisos_sem_conta", "avisos_de_vitimas"]) {
    const texto = (protocolos: unknown) => alertaParaEquipe(codigo, 3, null, { valor: 3, protocolos }).texto;
    for (const p of muitos) assertStringIncludes(texto(muitos), p);
    assert(!texto(["alguem@exemplo.invalid", 7]).includes("@"));
    for (const nada of [[], undefined, "0123abcd"]) assert(!texto(nada).includes("Protocolos"), `${codigo} ${nada}`);
  }
});

Deno.test("alerta: o toque parado diz o que falta e quem espera, sem texto livre", () => {
  const texto = (detalhes: Record<string, unknown>) => alertaParaEquipe("toque_falhou", 3, null, detalhes).texto;
  assertStringIncludes(texto({ falta: "canal", protocolos: ["0123abcd", "0123abce"] }), "Falta o canal.\nCasos urgentes sem dono: 0123abcd, 0123abce.");
  assertStringIncludes(texto({ falta: "destinatario" }), "Falta quem marcar.");
  assertStringIncludes(texto({ falta: "chave" }), "Falta a chave do robô");
  assertStringIncludes(texto({ falta: "endereco" }), "Falta o endereço da função");
  const sem = texto({ falta: "alguem@exemplo.invalid", protocolos: null });
  assertStringIncludes(sem, "NÃO está chegando ao Slack");
  assert(!sem.includes("@") && !sem.includes("Falta") && !texto({ falta: "toString" }).includes("Falta"));
});

// O que o servidor achou muda estes campos; o que a pessoa escolheu, não.
const SEM_CONTA = { motivo: "conteudo_intimo", sem_conta: { falta_dado: false, recibo: true, menor: false } };
const RESULTADOS: Array<[string, Record<string, unknown>]> = [
  ["achado e escondido", { alvo_tipo: "profissional", decidir_ate: "2026-09-30T14:00:00+00:00", conteudo_oculto: true }],
  ["não existe", { alvo_tipo: null, decidir_ate: "2026-09-29T16:00:00+00:00", conteudo_oculto: false, sem_conta: { falta_dado: true, recibo: true, menor: false } }],
  ["ambíguo", { alvo_tipo: null, conteudo_oculto: false, sem_conta: { falta_dado: true, recibo: true, menor: false } }],
  ["já mantido antes", { alvo_tipo: "profissional", conteudo_oculto: false, mantido_antes: true, resposta_pronta: null }],
  ["já mantido, com motivo", { mantido_antes: true, resposta_pronta: "A foto mostra o salão vazio" }],
  ["separado pela equipe", { separada: true }],
  ["casa com vaga", { alvo_tipo: "estabelecimento", casa_id: "c0000000-0000-4000-8000-000000000030" }],
];

Deno.test("aviso sem conta: o recibo é o mesmo e-mail, letra por letra, ache o servidor o que achar", () => {
  for (const motivo of ["conteudo_intimo", "violencia_mulher"]) {
    const base = denunciaParaAutor(dados({ ...SEM_CONTA, motivo }));
    assertEquals(base.assunto, "Recebemos o seu aviso, protocolo 3F2A1B9C");
    for (const [caso, extra] of RESULTADOS) assertEquals(denunciaParaAutor(dados({ ...SEM_CONTA, motivo, ...extra })), base, `${motivo}: ${caso}`);
    assert(!/já saiu do ar|já tinha analisado|não conseguimos saber/.test(base.texto), base.texto);
  }
});

Deno.test("aviso sem conta: o texto aprovado do recibo, com o prazo de cada motivo, e o da criança", () => {
  const corpo = (prazo: string) =>
    `${ABERTURA_PROTOCOLO}\n\nRecebemos o seu aviso, protocolo 3F2A1B9C. Por segurança, este e-mail não diz se o conteúdo foi localizado.\n\n${prazo}\n\nPara saber do caso, mandar o link ou contar outro detalhe que ajude a achar o conteúdo, responda a este e-mail, sem mandar a imagem.\n\nNão contamos a quem publicou quem fez o aviso.\n\nEm perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.${FIM}`;
  assertEquals(
    denunciaParaAutor(dados(SEM_CONTA)).texto,
    corpo("Conteúdo íntimo publicado sem autorização sai do ar em até 2 horas, contadas do aviso que permita identificá-lo. Em até 24 horas, você recebe por e-mail a decisão ou o pedido do dado que falta."),
  );
  assertEquals(
    denunciaParaAutor(dados({ ...SEM_CONTA, motivo: "violencia_mulher" })).texto,
    corpo("Quando o aviso permite identificar o conteúdo, ele sai do ar, ou explicamos por que fica, em até 6 horas se a ilegalidade for evidente e em até 24 horas nos demais casos. Se faltar algum dado, pedimos por e-mail em até 24 horas."),
  );
  assertEquals(
    denunciaParaAutor(dados({ ...SEM_CONTA, sem_conta: { recibo: true, menor: true } })).texto,
    `${ABERTURA_PROTOCOLO}\n\nRecebemos o seu aviso, protocolo 3F2A1B9C. Uma pessoa da equipe vai olhar com prioridade. Guarde este número.${FIM}`,
  );
});

Deno.test("aviso sem conta: a equipe lê que não localizou, que o recibo não saiu e que já houve decisão", () => {
  const equipe = denunciaParaEquipe(dados({ ...SEM_CONTA, alvo_tipo: null, mantido_antes: true, resposta_pronta: null, sem_conta: { falta_dado: true, recibo: false } })).texto;
  assertStringIncludes(equipe, "Um aviso de quem não tem conta foi registrado contra um perfil não localizado.");
  assertStringIncludes(equipe, "Não deu para saber qual é o conteúdo com o que foi informado.");
  assertStringIncludes(equipe, "O recibo por e-mail não saiu para quem avisou.");
  assertStringIncludes(equipe, "quem denunciou ainda não recebeu resposta");
  assert(!denunciaParaEquipe(dados(SEM_CONTA)).texto.includes("não saiu para quem avisou"));
  assert(!denunciaParaEquipe(dados()).texto.includes("não tem conta"));
  assertStringIncludes(alertaParaEquipe("avisos_sem_conta", 3, null, { valor: 3, sem_recibo: 2 }).texto, "Sem recibo por e-mail: 2.");
});

Deno.test("aviso sem conta: o recibo sai antes do e-mail da equipe, para a hora dele não depender do caso", async () => {
  for (const equipe_pendente of [true, false]) {
    const e = espiao([pedido()], dados({ ...SEM_CONTA, equipe_pendente }));
    assertEquals((await chamar(e, sucesso)).status, 200);
    assertEquals(e.enviados[0].assunto, "Recebemos o seu aviso, protocolo 3F2A1B9C");
    assertEquals(e.enviados.length, equipe_pendente ? 2 : 1);
  }
});

Deno.test("pedido do dado: só quando a equipe manda, pela fila, o T14 para quem avisou", async () => {
  const e = espiao([pedido({ mensagem: { tipo: "pedido_de_dado", ocorrencia_id: OCORRENCIA } })]);
  e.sql.dadosDaDecisao = (t, i) => {
    assertEquals([t, i], ["pedido_de_dado", OCORRENCIA]);
    return Promise.resolve({ modelo: "pedido_de_dado", para: "avisa@frila.test", protocolo: OCORRENCIA });
  };
  assertEquals((await (await chamar(e, sucesso, { caixaResponderPara: RESPONDER })).json()).relatorio, [{ msg_id: 1, status: "enviado" }]);
  assertEquals(e.enviados.map((m) => [m.para, m.responderPara, m.assunto]), [["avisa@frila.test", RESPONDER, "Falta um dado no seu aviso, protocolo 3F2A1B9C"]]);
});

Deno.test("decisão já avisada ao mesmo endereço: registra e arquiva, sem segundo e-mail", async () => {
  const e = espiao([pedido({ mensagem: { tipo: "decisao_denuncia", ocorrencia_id: OCORRENCIA } })]);
  e.sql.dadosDaDecisao = () => Promise.resolve({ ja_enviada: true });
  e.sql.registrarDecisaoEnviada = (t, i) => {
    e.ordem.push(`registrar:${t}:${i}`);
    return Promise.resolve();
  };
  assertEquals((await (await chamar(e, sucesso)).json()).relatorio[0].detalhe, "ja_avisado");
  assertEquals([e.enviados.length, e.ordem], [0, [`registrar:decisao_denuncia:${OCORRENCIA}`, "concluir:1"]]);
});

Deno.test("alerta de apagamento: o e-mail mostra o começo do protocolo, e não o inteiro", () => {
  for (const turno of ["", "turno_"]) {
    const m = alertaParaEquipe(`apagamento_em_7_dias_${turno}0123abcd4567ef890123abcd4567ef89`, 1);
    assertEquals(m.assunto, `[Frila] Alerta: apagamento_em_7_dias_${turno}0123abcd`);
    assertStringIncludes(m.texto, `Código: apagamento_em_7_dias_${turno}0123abcd\n`);
    assert(!m.texto.includes("4567ef89"));
  }
});

Deno.test("alerta de apagamento: o banco só ouve a confirmação quando o e-mail saiu", async () => {
  // O protocolo inteiro, como o banco enfileira: é ele que volta na confirmação.
  const codigo = "apagamento_em_7_dias_turno_0123abcd4567ef890123abcd4567ef89";
  const pedidoDoAlerta = () => pedido({ mensagem: { tipo: "alerta", codigo, valor: 1 } });
  const extras = { caixaDaEquipe: EQUIPE, caixaDosCasos: CASOS, caixaResponderPara: RESPONDER };

  const saiu = espiao([pedidoDoAlerta()]);
  await chamar(saiu, sucesso, extras);
  assertEquals(saiu.ordem, [`confirmar:${codigo}`, "concluir:1"]);

  for (const transitorio of [true, false]) {
    const falhou = espiao([pedidoDoAlerta()]);
    await chamar(falhou, () => Promise.resolve<ResultadoEnvio>({ ok: false, transitorio, codigo: "smtp_550" }), extras);
    assert(!falhou.ordem.some((o) => o.startsWith("confirmar:")), String(transitorio));
  }

  const outro = espiao([pedido({ mensagem: { tipo: "alerta", codigo: "fila_despacho_parada", valor: 7 } })]);
  await chamar(outro, sucesso, extras);
  assertEquals(outro.ordem, ["concluir:1"]);
});

Deno.test("decisão revista na reanálise: diz que o conteúdo já tinha saído, sem dizer quem apagou nem quem pediu", () => {
  for (const [conteudo, inicio_em, sobre] of [
    ["foto_perfil", undefined, "uma foto de perfil sua"],
    ["texto_perfil", undefined, "um texto do seu perfil"],
    ["texto_vaga", "2027-01-12T21:00:00+00:00", "um texto da sua vaga de 12/01/2027"],
    ["texto_vaga", undefined, "um texto da sua vaga"],
    ["recado_chamada", undefined, "um texto seu no Frila"],
    ["motivo_cancelamento", undefined, "um texto seu no Frila"],
  ] as const) {
    const m = decisaoSobreConteudo({ modelo: "revisto", para: "titular@frila.test", conteudo, inicio_em, regra: "ofensa", motivo: "O texto ofende" })!;
    assertEquals(m.assunto, "Decisão sobre um conteúdo seu no Frila");
    assertStringIncludes(m.texto, `Revimos a decisão sobre ${sobre} e concluímos que houve violação`);
    assertStringIncludes(m.texto, "Motivo: O texto ofende. Pelas Regras da Comunidade, é proibido ofender");
    assertStringIncludes(m.texto, "já tinha sido apagado ou trocado antes desta decisão");
    assertStringIncludes(m.texto, "conteste em até 5 dias úteis");
    assert(!/retirou do ar|denúncia|denunciou|contestou/.test(m.texto));
  }
});
