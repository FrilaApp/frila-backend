// Testes Deno da Edge Function enviar-push com simulação do FCM HTTP v1.
// Cartão 36fU0CEO: Envio de push pelo FCM, registro do aparelho e estado de entrega.
//
// Critérios testados:
// 1. Falha fechada sem AGENDADOR_SECRET e recusa de service_role como segredo do agendador.
// 2. Whitelist de payload (RN15): apenas reaberta (booleano) e UUIDs específicos no message.data.
// 3. Backoff exponencial com proxima_tentativa_em e worker não reenvia antes do vencimento.
// 4. Instante real de envio ao FCM gravado em enviada_em e aceita_em medidos no RNF02.

import "./test_setup.ts";
import { assertEquals, assert, assertMatch, assertRejects } from "jsr:@std/assert@1.0.19";
import {
  processarEnvioPush,
  carregarContaDeServico,
  titulosECorposPorTipo,
  filtrarDataPayloadFcm,
  calcularProximaTentativa,
  formatarHorario,
  buscarVariaveisDoTexto,
  capitalizar,
  criarSqlClient,
  SqlClient,
  GravarFalhaPushParams,
  GravarAceitePushParams,
  VariaveisDoTexto,
} from "./index.ts";
import {
  FcmServiceAccount,
  FcmMessagePayload,
  sendFcmMessage,
  getAccessToken,
  obterTokenDeAcesso,
  reiniciarCacheDeToken,
} from "./fcm.ts";
import * as fcm from "./fcm.ts";

const SEGREDO_TESTE = "frila-teste-segredo-agendador-local";

interface MockSqlOpcoes {
  notificacaoExpirada?: boolean | ((id: string) => boolean | Promise<boolean>);
  chamadasFalha?: Array<GravarFalhaPushParams>;
  chamadasAceite?: Array<GravarAceitePushParams>;
  tokensRemovidos?: string[];
  contextoDoPush?: (id: string) => Record<string, unknown> | Promise<Record<string, unknown>>;
  obterConteudoPushLembrete?: (
    turnoId: string,
    usuarioId: string,
    tipo: string,
  ) => Promise<{ title: string; body: string } | null>;
}

function criarMockSqlClient(opcoes: MockSqlOpcoes = {}): SqlClient {
  return {
    notificacaoExpirada: (id: string) => {
      if (typeof opcoes.notificacaoExpirada === "function") {
        return Promise.resolve(opcoes.notificacaoExpirada(id));
      }
      return Promise.resolve(opcoes.notificacaoExpirada ?? false);
    },
    gravarFalhaPush: (params: GravarFalhaPushParams) => {
      opcoes.chamadasFalha?.push(params);
      return Promise.resolve();
    },
    gravarAceitePush: (params: GravarAceitePushParams) => {
      opcoes.chamadasAceite?.push(params);
      return Promise.resolve();
    },
    removerTokenFcm: (token: string) => {
      opcoes.tokensRemovidos?.push(token);
      return Promise.resolve(1);
    },
    contextoDoPush: (id: string) => {
      if (typeof opcoes.contextoDoPush === "function") {
        return Promise.resolve(opcoes.contextoDoPush(id));
      }
      return Promise.resolve({});
    },
    obterConteudoPushLembrete: opcoes.obterConteudoPushLembrete
      ? opcoes.obterConteudoPushLembrete
      : () => Promise.resolve(null),
  };
}

// Helper para gerar par de chaves RSA em memória para os testes
async function gerarContaDeServicoTeste(): Promise<FcmServiceAccount> {
  const keyPair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );

  const pkcs8 = await crypto.subtle.exportKey("pkcs8", keyPair.privateKey);
  const binary = String.fromCharCode(...new Uint8Array(pkcs8));
  const b64 = btoa(binary);
  const pem = `-----BEGIN PRIVATE KEY-----\n${b64}\n-----END PRIVATE KEY-----\n`;

  return {
    project_id: "frila-test-project",
    client_email: "firebase-adminsdk@frila-test-project.iam.gserviceaccount.com",
    private_key: pem,
    token_uri: "http://mock-oauth/token",
  };
}

Deno.test("FCM client: envia android por tipo com TTL, data e apns intactos (200)", async () => {
  const sa = await gerarContaDeServicoTeste();

  let corpoFCM: any = null;
  const mockFetch: typeof fetch = (input: RequestInfo | URL, _init?: RequestInit) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(
        new Response(
          JSON.stringify({
            access_token: "mock-google-access-token-12345",
            token_type: "Bearer",
            expires_in: 3600,
          }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send")) {
      corpoFCM = JSON.parse(String(_init?.body ?? "{}"));
      return Promise.resolve(
        new Response(
          JSON.stringify({
            name: "projects/frila-test-project/messages/msg_987654321",
          }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    return Promise.reject(new Error(`URL não tratada no mock: ${url}`));
  };

  const token = await getAccessToken(sa, mockFetch);
  assertEquals(token, "mock-google-access-token-12345");

  const tipos: Array<string | undefined> = [
    "vaga",
    "vagas_agrupadas",
    "confirmacao",
    "lembrete_24h",
    "lembrete_3h",
    "inicio_sem_checkin",
    "atraso_15min",
    "fim_sem_checkout",
    "vaga_vazia",
    "checkin",
    "checkin_manual_pendente",
    "cancelamento",
    "avaliacao_disponivel",
    "suspensao",
    "reativacao",
    "tipo_futuro",
    undefined,
  ];

  for (const tipo of tipos) {
    const data = tipo === undefined ? undefined : {
      tipo,
      vinculo_id: "11111111-1111-4000-8000-000000000001",
      vaga_id: "d0000000-0000-4000-8000-000000000001",
    };
    const sendRes = await sendFcmMessage(
      sa.project_id,
      token,
      {
        token: "fcm_device_token_teste_1234567890",
        title: "Nova vaga disponível",
        body: "Você tem um novo turno compatível",
        data,
      },
      { apiUrl: "http://mock-fcm/messages:send", fetchFn: mockFetch },
    );

    assertEquals(sendRes.ok, true);
    assertEquals(sendRes.status, 200);
    assertEquals(sendRes.messageId, "projects/frila-test-project/messages/msg_987654321");
    // RN15: Sem bloco notification na raiz da mensagem FCM (Android não pode pular onMessageReceived)
    assertEquals(corpoFCM?.message?.notification, undefined);
    // Android data-only: sem bloco notification interno (sem channel_id), mantendo prioridade alta e TTL
    assertEquals(corpoFCM?.message?.android, {
      priority: "high",
      ttl: "86400s",
    }, `Configuração Android para ${tipo ?? "tipo ausente"}`);
    assertEquals(corpoFCM?.message?.data, data ?? {});
    // iOS: alerta segue estruturado em apns.payload.aps.alert com mutable-content, e os
    // cabeçalhos do APNs pedem entrega imediata: sem apns-priority 10 e apns-push-type alert,
    // o aparelho em repouso recebe o push sem acender a tela (hQDlvpHi).
    assertEquals(corpoFCM?.message?.apns, {
      headers: {
        "apns-priority": "10",
        "apns-push-type": "alert",
      },
      payload: {
        aps: {
          alert: {
            title: "Nova vaga disponível",
            body: "Você tem um novo turno compatível",
          },
          sound: "default",
          badge: 1,
          "mutable-content": 1,
        },
        ...(data?.vinculo_id ? { vinculo_id: data.vinculo_id } : {}),
      },
    });
  }
});

// ── Bloqueio 1: Autenticação estrita do agendador ─────────────────────────────

Deno.test("Bloqueio 1: falha fechado na inicialização sem AGENDADOR_SECRET", async () => {
  // Caminho absoluto a partir deste arquivo: o teste não pode depender do diretório de onde o deno test roda.
  const modulo = new URL("./index.ts", import.meta.url).href;
  const cmd = new Deno.Command(Deno.execPath(), {
    args: ["eval", `await import(${JSON.stringify(modulo)});`],
    env: { AGENDADOR_SECRET: "" },
    clearEnv: true,
  });
  const output = await cmd.output();
  assertEquals(output.success, false);
  const stderr = new TextDecoder().decode(output.stderr);
  assert(stderr.includes("AGENDADOR_SECRET é obrigatório"), "Deve lançar erro de inicialização");
});

Deno.test("Bloqueio 1: recusa chamada sem segredo ou com segredo errado (401)", async () => {
  const sa = await gerarContaDeServicoTeste();

  const reqSemAuth = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({}),
  });

  const resSemAuth = await processarEnvioPush(reqSemAuth, { serviceAccount: sa });
  assertEquals(resSemAuth.status, 401);

  const reqErrado = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": "segredo-incorreto",
    },
    body: JSON.stringify({}),
  });

  const resErrado = await processarEnvioPush(reqErrado, { serviceAccount: sa });
  assertEquals(resErrado.status, 401);
});

Deno.test("Bloqueio 1: não aceita SUPABASE_SERVICE_ROLE_KEY como substituto do segredo", async () => {
  const sa = await gerarContaDeServicoTeste();
  const serviceKey = "service-role-key-xyz-123";

  const reqServiceRole = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": serviceKey,
    },
    body: JSON.stringify({}),
  });

  const res = await processarEnvioPush(reqServiceRole, {
    serviceAccount: sa,
    serviceRoleKey: serviceKey,
  });
  assertEquals(res.status, 401);
});

Deno.test("Bloqueio 1: aceita AGENDADOR_SECRET via x-agendador-secret e recusa apenas Bearer (BE-03)", async () => {
  const sa = await gerarContaDeServicoTeste();

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(new Response(JSON.stringify([]), { status: 200 }));
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const reqHeader = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({}),
  });

  const resHeader = await processarEnvioPush(reqHeader, {
    serviceAccount: sa,
    fetchFn: mockFetch,
  });
  assertEquals(resHeader.status, 200);

  const reqBearer = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${SEGREDO_TESTE}`,
    },
    body: JSON.stringify({}),
  });

  const resBearer = await processarEnvioPush(reqBearer, {
    serviceAccount: sa,
    fetchFn: mockFetch,
  });
  assertEquals(resBearer.status, 401);
});

// ── Bloqueio 2: Whitelist de payload do FCM (RN15) ─────────────────────────────

Deno.test("Bloqueio 2: filtrarDataPayloadFcm só permite chaves autorizadas e tipos corretos", () => {
  const payloadBruto = {
    // Permitidos
    vaga_id: "d0000000-0000-4000-8000-000000000001",
    posicao_id: "e0000000-0000-4000-8000-000000000002",
    turno_id: "f0000000-0000-4000-8000-000000000003",
    estabelecimento_id: "c0000000-0000-4000-8000-000000000004",
    reaberta: true,
    // Proibidos / dados pessoais (RN15)
    nome: "João da Silva",
    telefone: "+556199999999",
    cpf: "123.456.789-00",
    email: "joao@example.com",
    valor_centavos: 15000,
    referencia_id: "qualquer_coisa",
    // Chave UUID permitida mas com formato inválido -> descartada
    fake_vaga_id: "123-abc",
  };

  const filtrado = filtrarDataPayloadFcm("vaga", payloadBruto);

  assertEquals(filtrado.tipo, "vaga");
  assertEquals(filtrado.vaga_id, "d0000000-0000-4000-8000-000000000001");
  assertEquals(filtrado.posicao_id, "e0000000-0000-4000-8000-000000000002");
  assertEquals(filtrado.turno_id, "f0000000-0000-4000-8000-000000000003");
  assertEquals(filtrado.estabelecimento_id, "c0000000-0000-4000-8000-000000000004");
  assertEquals(filtrado.reaberta, "true");

  // Assegura que nenhum dado pessoal ou chave não listada entrou
  assertEquals((filtrado as Record<string, string>).nome, undefined);
  assertEquals((filtrado as Record<string, string>).telefone, undefined);
  assertEquals((filtrado as Record<string, string>).cpf, undefined);
  assertEquals((filtrado as Record<string, string>).email, undefined);
  assertEquals((filtrado as Record<string, string>).valor_centavos, undefined);
  assertEquals((filtrado as Record<string, string>).referencia_id, undefined);
});

Deno.test("Bloqueio 2: reaberta não-booleana ou UUID inválido são descartados", () => {
  const payloadInvalido = {
    reaberta: "true", // string, não booleano -> descarta
    vaga_id: "nao-eh-uuid",
    posicao_id: 12345,
  };

  const filtrado = filtrarDataPayloadFcm("vagas_agrupadas", payloadInvalido as Record<string, unknown>);
  assertEquals(filtrado.tipo, "vagas_agrupadas");
  assertEquals(filtrado.reaberta, undefined);
  assertEquals(filtrado.vaga_id, undefined);
  assertEquals(filtrado.posicao_id, undefined);
});

// ── Bloqueio 3: Backoff exponencial e proxima_tentativa_em ────────────────────

Deno.test("Bloqueio 3: calcularProximaTentativa segue backoff exponencial", () => {
  const agora = new Date("2026-09-26T10:00:00.000Z");

  // tentativa 1: 10 * 2^0 = 10s
  const p1 = calcularProximaTentativa(1, 10, agora);
  assertEquals(p1.toISOString(), "2026-09-26T10:00:10.000Z");

  // tentativa 2: 10 * 2^1 = 20s
  const p2 = calcularProximaTentativa(2, 10, agora);
  assertEquals(p2.toISOString(), "2026-09-26T10:00:20.000Z");

  // tentativa 3: 10 * 2^2 = 40s
  const p3 = calcularProximaTentativa(3, 10, agora);
  assertEquals(p3.toISOString(), "2026-09-26T10:00:40.000Z");

  // tentativa 4: 10 * 2^3 = 80s
  const p4 = calcularProximaTentativa(4, 10, agora);
  assertEquals(p4.toISOString(), "2026-09-26T10:01:20.000Z");
});

Deno.test("Bloqueio 3: worker não reenvia notificação antes do vencimento de proxima_tentativa_em", async () => {
  const sa = await gerarContaDeServicoTeste();
  let fcmDisparado = false;

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      // Notificação com proxima_tentativa_em daqui a 10 minutos
      const futuro = new Date(Date.now() + 600000).toISOString();
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "a1000000-0000-4000-8000-000000000001",
              usuario_id: "u1000000-0000-4000-8000-000000000001",
              tipo: "vaga",
              referencia_id: "v1000000-0000-4000-8000-000000000001",
              payload: {},
              tentativas: 1,
              estado_entrega: "pendente",
              proxima_tentativa_em: futuro,
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send")) {
      fcmDisparado = true;
      return Promise.resolve(new Response("{}", { status: 200 }));
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ notificacao_id: "a1000000-0000-4000-8000-000000000001" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
  });

  assertEquals(res.status, 200);
  const data = await res.json();
  assertEquals(data.relatorio[0].status, "pendente");
  assertEquals(data.relatorio[0].detalhe, "aguardando_backoff");
  assertEquals(fcmDisparado, false, "FCM não deve ser chamado antes do vencimento do backoff");
});

Deno.test("Lote reivindicado: o lease recém-gravado em proxima_tentativa_em não é lido como backoff (hQDlvpHi)", async () => {
  // Medido no Prod: reivindicar_lote_push devolvia a proxima_tentativa_em NOVA (agora + 5 min)
  // e o laço pulava todo item do lote como aguardando_backoff; o lote nunca enviava nada.
  // O item vem do lote reivindicado, que o banco já filtrou por proxima_tentativa_em <= agora:
  // o laço não reavalia o backoff nele.
  const sa = await gerarContaDeServicoTeste();
  const chamadasAceite: GravarAceitePushParams[] = [];
  const lease = new Date(Date.now() + 300000).toISOString();
  const sqlClient: SqlClient = {
    ...criarMockSqlClient({ chamadasAceite }),
    reivindicarLotePendentes: () =>
      Promise.resolve([
        {
          id: "a1000000-0000-4000-8000-000000000001",
          usuario_id: "u1000000-0000-4000-8000-000000000001",
          tipo: "vaga",
          referencia_id: "v1000000-0000-4000-8000-000000000001",
          payload: {},
          tentativas: 0,
          estado_entrega: "pendente",
          proxima_tentativa_em: lease,
          urgente: false,
        },
      ]),
  };

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();
    if (url === "http://mock-oauth/token") {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([{ id: "disp-1", token_fcm: "fcm_token_device_1", plataforma: "ios" }]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/messages:send")) {
      return Promise.resolve(
        new Response(
          JSON.stringify({ name: "projects/frila-test-project/messages/msg_lote" }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
    body: JSON.stringify({ origem: "fila" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient,
  });

  assertEquals(res.status, 200);
  const data = await res.json();
  assertEquals(data.relatorio[0].status, "enviada", "o item reivindicado deve ser enviado, não pulado");
  assertEquals(chamadasAceite.length, 1, "o aceite do FCM deve ser gravado");
});

Deno.test("Bloqueio 3: erro transitório agenda proxima_tentativa_em no banco", async () => {
  const sa = await gerarContaDeServicoTeste();
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const sqlClient = criarMockSqlClient({ chamadasFalha });

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "a3000000-0000-4000-8000-000000000003",
              usuario_id: "u3000000-0000-4000-8000-000000000003",
              tipo: "vaga",
              referencia_id: "v3000000-0000-4000-8000-000000000003",
              payload: {},
              tentativas: 1,
              estado_entrega: "pendente",
              proxima_tentativa_em: null,
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            { id: "d3", token_fcm: "fcm_token_3", plataforma: "android" },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send")) {
      // Retorna 503 Service Unavailable (erro transitório)
      return Promise.resolve(
        new Response(
          JSON.stringify({ error: { code: 503, message: "Server Unavailable", status: "UNAVAILABLE" } }),
          { status: 503, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ notificacao_id: "a3000000-0000-4000-8000-000000000003" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient,
  });

  assertEquals(res.status, 200);
  const data = await res.json();
  assertEquals(data.relatorio[0].status, "pendente");

  const rpcFalha = chamadasFalha[0];
  assert(rpcFalha !== undefined, "gravar_falha_push deve ser chamada");
  assertEquals(rpcFalha.permanente, false);
  assertEquals(rpcFalha.teto, 5);
  assert(rpcFalha.proximaTentativaEm !== null, "proxima_tentativa_em deve ser preenchido");
  assert(rpcFalha.enviadaEm !== null, "enviada_em deve ser registrado com o instante do envio");
});

// ── Bloqueio 4: Instante real de envio ao FCM e medição RNF02 ────────────────

Deno.test("Bloqueio 4: 200 grava instante real de envio e aceite para medir RNF02", async () => {
  const sa = await gerarContaDeServicoTeste();
  const chamadasAceite: GravarAceitePushParams[] = [];
  const sqlClient = criarMockSqlClient({ chamadasAceite });

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "a1000000-0000-4000-8000-000000000001",
              usuario_id: "u1000000-0000-4000-8000-000000000001",
              tipo: "vaga",
              referencia_id: "v1000000-0000-4000-8000-000000000001",
              payload: {
                vaga_id: "d0000000-0000-4000-8000-000000000001",
                reaberta: true,
                dado_vazado: "nao_deve_aparecer",
              },
              tentativas: 0,
              estado_entrega: "pendente",
              proxima_tentativa_em: null,
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            { id: "disp-1", token_fcm: "fcm_token_device_1", plataforma: "ios" },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send")) {
      return Promise.resolve(
        new Response(
          JSON.stringify({ name: "projects/frila-test-project/messages/msg_1" }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ notificacao_id: "a1000000-0000-4000-8000-000000000001" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient,
  });

  assertEquals(res.status, 200);
  const data = await res.json();
  assertEquals(data.relatorio[0].status, "enviada");

  const rpcAceite = chamadasAceite[0];
  assert(rpcAceite !== undefined, "gravar_aceite_push deve ter sido invocada");
  assert(typeof rpcAceite.enviadaEm === "string", "p_enviada_em deve ser registrado com timestamp real");
  assert(typeof rpcAceite.aceitaEm === "string", "p_aceita_em deve ser registrado com timestamp de aceite");

  // Valida que o intervalo medido entre o disparo e o aceite é inferior a 60 segundos
  const tEnvio = new Date(rpcAceite.enviadaEm as string).getTime();
  const tAceite = new Date(rpcAceite.aceitaEm as string).getTime();
  const diferencaSegundos = (tAceite - tEnvio) / 1000;
  assert(diferencaSegundos <= 60, "Tempo do envio até aceite deve cumprir RNF02 (<= 60 s)");
});

// ── Casos de borda adicionais ──────────────────────────────────────────────────

Deno.test("Edge Function: 404/410 UNREGISTERED remove o token do aparelho", async () => {
  const sa = await gerarContaDeServicoTeste();
  const tokensRemovidos: string[] = [];
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const sqlClient = criarMockSqlClient({ tokensRemovidos, chamadasFalha });

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "a2000000-0000-4000-8000-000000000002",
              usuario_id: "u2000000-0000-4000-8000-000000000002",
              tipo: "vaga",
              referencia_id: "v2000000-0000-4000-8000-000000000002",
              payload: {},
              tentativas: 0,
              estado_entrega: "pendente",
              proxima_tentativa_em: null,
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            { id: "d2", token_fcm: "fcm_token_invalido_unregistered", plataforma: "ios" },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send")) {
      return Promise.resolve(
        new Response(
          JSON.stringify({
            error: {
              code: 404,
              message: "Requested entity was not found.",
              status: "NOT_FOUND",
              details: [{ "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", errorCode: "UNREGISTERED" }],
            },
          }),
          { status: 404, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ notificacao_id: "a2000000-0000-4000-8000-000000000002" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient,
  });

  assertEquals(res.status, 200);
  const data = await res.json();
  assertEquals(data.relatorio[0].status, "falhou");
  assertEquals(data.relatorio[0].detalhe, "UNREGISTERED");

  assert(tokensRemovidos.includes("fcm_token_invalido_unregistered"), "remover_token_fcm deve ser chamada");
  assertEquals(chamadasFalha[0]?.motivo, "UNREGISTERED");
  assertEquals(chamadasFalha[0]?.permanente, true);
});

Deno.test("Edge Function: não reenvia se início da vaga ou turno já passou", async () => {
  const sa = await gerarContaDeServicoTeste();
  let fcmChamado = false;
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const sqlClient = criarMockSqlClient({
    notificacaoExpirada: true,
    chamadasFalha,
  });

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "a4000000-0000-4000-8000-000000000004",
              usuario_id: "u4000000-0000-4000-8000-000000000004",
              tipo: "vaga",
              referencia_id: "v4000000-0000-4000-8000-000000000004",
              payload: {},
              tentativas: 1,
              estado_entrega: "pendente",
              proxima_tentativa_em: null,
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send")) {
      fcmChamado = true;
      return Promise.resolve(new Response("{}", { status: 200 }));
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ notificacao_id: "a4000000-0000-4000-8000-000000000004" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient,
  });

  assertEquals(res.status, 200);
  const data = await res.json();
  assertEquals(data.relatorio[0].status, "falhou");
  assertEquals(data.relatorio[0].detalhe, "vaga_ou_turno_ja_iniciado");
  assertEquals(fcmChamado, false, "FCM não deve ser chamado para notificação de turno/vaga já iniciado");
  assertEquals(chamadasFalha[0]?.motivo, "vaga_ou_turno_ja_iniciado");
  assertEquals(chamadasFalha[0]?.permanente, true);
});

Deno.test("Segurança e Privacidade: títulos e corpos não contêm dados pessoais (RN15)", () => {
  const tipos = [
    "vaga",
    "vagas_agrupadas",
    "confirmacao",
    "lembrete_24h",
    "lembrete_3h",
    "inicio_sem_checkin",
    "atraso_15min",
    "fim_sem_checkout",
    "vaga_vazia",
    "checkin",
    "cancelamento",
    "avaliacao_disponivel",
  ];

  for (const tipo of tipos) {
    const { title, body } = titulosECorposPorTipo(tipo, {});
    assert(title.length > 0, `Título não pode ser vazio para ${tipo}`);
    assert(body.length > 0, `Corpo não pode ser vazio para ${tipo}`);
    assert(!body.includes("@"), `Corpo não pode conter e-mail (${tipo})`);
    assert(!body.includes("+55"), `Corpo não pode conter telefone (${tipo})`);
  }
});

// ── Atraso e reabertura (cartão e8XpOZJN) ─────────────────────────────────────
//
// Título e corpo copiados da planilha de notificações (casos 13, 16 e 17), e nenhum
// texto fora dela.

Deno.test("Planilha: início sem check-in (caso 13) e atraso de 15 min (caso 16)", () => {
  assertEquals(titulosECorposPorTipo("inicio_sem_checkin", {}), {
    title: "Horário de início do turno",
    body: "O horário de início chegou. Faça seu check-in ao chegar ao local.",
  });
  assertEquals(titulosECorposPorTipo("atraso_15min", {}), {
    title: "Check-in pendente há 15 min",
    body: "O profissional ainda não registrou presença. Você pode aguardar ou reabrir a vaga.",
  });
});

Deno.test("Planilha: cancelamento por reabertura por atraso (caso 17 / Regra 4) distingue falta por posicao.falta", () => {
  assertEquals(
    titulosECorposPorTipo("cancelamento", {}, { reaberturaPorAtraso: true, falta: true }),
    {
      title: "Participação cancelada por atraso",
      body: "O estabelecimento cancelou a sua participação neste turno por atraso. Isso conta como falta.",
    },
  );
  assertEquals(
    titulosECorposPorTipo("cancelamento", {}, { reaberturaPorAtraso: true, falta: false }),
    {
      title: "Participação cancelada por atraso",
      body: "O estabelecimento cancelou a sua participação neste turno por atraso. Isso não conta como falta.",
    },
  );
  assertEquals(
    titulosECorposPorTipo("cancelamento", {}, { reaberturaPorAtraso: true }),
    {
      title: "Aviso de cancelamento",
      body: "Houve um cancelamento relacionado ao seu turno ou vaga.",
    },
  );
  const generico = titulosECorposPorTipo("cancelamento", {});
  assert(
    generico.title !== "Participação cancelada por atraso",
    "cancelamento comum não pode dizer que foi atraso",
  );
});

async function executarPushCancelamento(opcoes: {
  ocorrenciaResposta?: { status: number; body: unknown };
  posicaoResposta?: { status: number; body: unknown } | Error;
}) {
  const sa = await gerarContaDeServicoTeste();
  const posicao = "e8a00000-0000-4000-8000-00000000aaaa";
  let enviado: { title?: string; body?: string } = {};
  let urlOcorrencia = "";
  let urlPosicao = "";

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    const json = (corpo: unknown, status = 200) =>
      Promise.resolve(new Response(JSON.stringify(corpo), {
        status,
        headers: { "Content-Type": "application/json" },
      }));

    if (url === "http://mock-oauth/token") {
      return json({ access_token: "token-ok", token_type: "Bearer", expires_in: 3600 });
    }
    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return json([{
        id: "e8a00000-0000-4000-8000-00000000bbbb",
        usuario_id: "e8a00000-0000-4000-8000-0000000000e1",
        tipo: "cancelamento",
        referencia_id: posicao,
        payload: { tipo: "cancelamento", posicao_id: posicao, reaberta: true },
        tentativas: 0,
        estado_entrega: "pendente",
      }]);
    }
    if (url.includes("/rest/v1/rpc/notificacao_expirada")) return json(false);
    if (url.includes("/rest/v1/ocorrencia?")) {
      urlOcorrencia = url;
      const resp = opcoes.ocorrenciaResposta ??
        { status: 200, body: [{ id: "e8a00000-0000-4000-8000-00000000cccc" }] };
      return json(resp.body, resp.status);
    }
    if (url.includes("/rest/v1/posicao?")) {
      urlPosicao = url;
      if (opcoes.posicaoResposta instanceof Error) {
        return Promise.reject(opcoes.posicaoResposta);
      }
      const resp = opcoes.posicaoResposta ?? { status: 200, body: [{ falta: true }] };
      return json(resp.body, resp.status);
    }
    if (url.includes("/rest/v1/dispositivo?")) {
      return json([{ id: "d1", token_fcm: "token-e1", plataforma: "ios" }]);
    }
    if (url.includes("/messages:send")) {
      const corpo = JSON.parse(String(init?.body));
      assertEquals(corpo.message.notification, undefined);
      enviado = corpo.message.apns?.payload?.aps?.alert;
      return json({ name: "projects/frila-test-project/messages/1" });
    }
    if (url.includes("/rest/v1/rpc/")) return json(null);
    throw new Error(`URL não tratada no mock: ${url}`);
  };

  const req = new Request("http://localhost/enviar-push", {
    method: "POST",
    headers: { "x-agendador-secret": SEGREDO_TESTE, "Content-Type": "application/json" },
    body: JSON.stringify({ notificacao_id: "e8a00000-0000-4000-8000-00000000bbbb" }),
  });

  const res = await processarEnvioPush(req, {
    supabaseUrl: "http://mock-supabase",
    serviceRoleKey: "service-role-de-teste",
    agendadorSecret: SEGREDO_TESTE,
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient({ notificacaoExpirada: false }),
  });

  return { res, enviado, urlOcorrencia, urlPosicao, posicao };
}

Deno.test("Envio: cancelamento por reabertura com posicao.falta=true consulta select=falta e envia 'conta como falta'", async () => {
  const { res, enviado, urlOcorrencia, urlPosicao, posicao } = await executarPushCancelamento({
    posicaoResposta: { status: 200, body: [{ falta: true }] },
  });

  assertEquals(res.status, 200);
  assert(urlOcorrencia.includes(`posicao_id=eq.${posicao}`));
  assert(urlOcorrencia.includes("motivo=eq.reabertura_por_atraso"));
  assert(urlPosicao.includes(`posicao?id=eq.${posicao}`), "deve consultar posicao?id=eq.<id>");
  assert(urlPosicao.includes("select=falta"), "consulta à posição deve pedir select=falta");
  assertEquals(enviado.title, "Participação cancelada por atraso");
  assertEquals(
    enviado.body,
    "O estabelecimento cancelou a sua participação neste turno por atraso. Isso conta como falta.",
  );
});

Deno.test("Envio: cancelamento por reabertura com posicao.falta=false (aceite tardio) envia 'não conta como falta'", async () => {
  const { res, enviado, urlPosicao, posicao } = await executarPushCancelamento({
    posicaoResposta: { status: 200, body: [{ falta: false }] },
  });

  assertEquals(res.status, 200);
  assert(urlPosicao.includes(`posicao?id=eq.${posicao}`));
  assert(urlPosicao.includes("select=falta"));
  assertEquals(enviado.title, "Participação cancelada por atraso");
  assertEquals(
    enviado.body,
    "O estabelecimento cancelou a sua participação neste turno por atraso. Isso não conta como falta.",
  );
});

Deno.test("Envio: cancelamento com ocorrência lida mas falha ao ler posição cai no texto genérico", async () => {
  const { res, enviado, urlOcorrencia, urlPosicao } = await executarPushCancelamento({
    posicaoResposta: { status: 500, body: { erro: "falha_interna" } },
  });

  assertEquals(res.status, 200);
  assert(urlOcorrencia.length > 0);
  assert(urlPosicao.length > 0);
  assertEquals(enviado.title, "Aviso de cancelamento");
  assertEquals(enviado.body, "Houve um cancelamento relacionado ao seu turno ou vaga.");
});

Deno.test("Envio: cancelamento sem ocorrência reabertura_por_atraso cai no texto genérico", async () => {
  const { res, enviado, urlOcorrencia, urlPosicao } = await executarPushCancelamento({
    ocorrenciaResposta: { status: 200, body: [] },
  });

  assertEquals(res.status, 200);
  assert(urlOcorrencia.length > 0);
  assertEquals(urlPosicao, "", "sem ocorrência de reabertura não precisa consultar posicao.falta");
  assertEquals(enviado.title, "Aviso de cancelamento");
  assertEquals(enviado.body, "Houve um cancelamento relacionado ao seu turno ou vaga.");
});

// D30: a vaga que nasceu de chamada direta reabre sem ser oferecida a ninguém (RN35). A casa precisa saber disso.
const PESSOA_D30 = "e8a00000-0000-4000-8000-0000000000d1";
const CASA_D30 = "e8a00000-0000-4000-8000-0000000000d2";
async function textoDoCancelamento(caso: {
  reaberta?: boolean;
  autor?: string;
  origem?: string;
  falha?: "ocorrencia" | "posicao";
}) {
  const posicao = "e8a00000-0000-4000-8000-00000000aaaa";
  const payload = { tipo: "cancelamento", posicao_id: posicao, reaberta: caso.reaberta ?? true };
  const consultas: string[] = [];
  const responder = (corpo: unknown, status = 200) => Promise.resolve(new Response(JSON.stringify(corpo), { status }));
  const variaveis = await buscarVariaveisDoTexto("cancelamento", payload, (caminho) => {
    consultas.push(caminho);
    if (caminho.includes("motivo=eq.reabertura_por_atraso") || caminho.includes("motivo=eq.vaga%20retirada")) {
      return responder([]);
    }
    if (caminho.startsWith("ocorrencia?")) {
      return caso.falha === "ocorrencia"
        ? responder({}, 500)
        : responder([{ autor_id: caso.autor ?? PESSOA_D30, usuario_id: PESSOA_D30 }]);
    }
    return caso.falha === "posicao" ? responder({}, 500) : responder([{ vaga: { origem: caso.origem ?? "chamada_direta" } }]);
  });
  return { consultas, ...titulosECorposPorTipo("cancelamento", payload, variaveis) };
}

Deno.test("Cancelamento: a pessoa chamada direto saiu, e a casa lê que ninguém vê a vaga", async () => {
  const { title, body } = await textoDoCancelamento({});
  assertEquals(title, "A pessoa saiu do turno");
  assertEquals(body, "Ninguém está vendo esta vaga. Chame outra pessoa ou publique para todos.");
});

Deno.test("Cancelamento: fora desse caso, ou sem conseguir ler, o texto é o genérico", async () => {
  const casos = {
    "a casa tirou a pessoa, e quem lê é ela": { autor: CASA_D30 },
    "a vaga foi publicada para todos": { origem: "publicacao" },
    "o lugar não reabriu": { reaberta: false },
    "a ocorrência não foi lida": { falha: "ocorrencia" as const },
    "a posição não foi lida": { falha: "posicao" as const },
  };
  for (const [nome, caso] of Object.entries(casos)) {
    const { title } = await textoDoCancelamento(caso);
    assertEquals(title, "Aviso de cancelamento", nome);
  }
  const { consultas } = await textoDoCancelamento({ reaberta: false });
  assertEquals(consultas.length, 2, "sem lugar reaberto, só a leitura do motivo da equipe a mais");
});

// O turno cancelado pela equipe, com a retirada do texto da vaga: um texto para cada lado, com o dia e o horário de Brasília.
async function textoDaEquipe(lado: "profissional" | "contratante" | undefined, falha?: "motivo" | "horario") {
  const posicao = "e8a00000-0000-4000-8000-00000000aaaa";
  const payload = { tipo: "cancelamento", posicao_id: posicao, reaberta: false };
  const responder = (corpo: unknown, status = 200) => Promise.resolve(new Response(JSON.stringify(corpo), { status }));
  const variaveis = await buscarVariaveisDoTexto("cancelamento", payload, (caminho) => {
    if (caminho.includes("motivo=eq.reabertura_por_atraso")) return responder([]);
    if (caminho.includes("motivo=eq.vaga%20retirada%20pela%20equipe")) {
      return falha === "motivo" ? responder({}, 500) : responder([{ id: "1" }]);
    }
    if (caminho.startsWith("ocorrencia?")) return responder([]);
    return falha === "horario" ? responder({}, 500) : responder([{ inicio_em: "2027-01-13T01:00:00+00:00" }]);
  });
  return titulosECorposPorTipo("cancelamento", payload, { ...variaveis, lado });
}

Deno.test("Cancelamento pela equipe: o texto de cada lado, com o dia e o horário do turno", async () => {
  assertEquals(await textoDaEquipe("profissional"), {
    title: "Turno cancelado",
    body: "O seu turno de 12/01, às 22:00, foi cancelado pela equipe do Frila. Você não precisa ir, e isso não conta como falta. " +
      "Se tiver dúvida, fale com o suporte.",
  });
  assertEquals(await textoDaEquipe("contratante"), {
    title: "Turno cancelado",
    body: "O turno de 12/01, às 22:00, foi cancelado pela equipe do Frila, sem falta para ninguém. O profissional também recebe um " +
      "aviso. Se ainda precisar de alguém, publique uma nova vaga, de acordo com as Regras da Comunidade.",
  });
});

Deno.test("Cancelamento pela equipe: sem o lado, o motivo ou o horário, o texto é o genérico", async () => {
  for (const texto of [await textoDaEquipe(undefined), await textoDaEquipe("profissional", "motivo"), await textoDaEquipe("profissional", "horario")]) {
    assertEquals(texto.title, "Aviso de cancelamento");
  }
});

Deno.test("Envio: leitura de cancelamento/posição não vaza dado pessoal no log mesmo em erro", async () => {
  const logs: string[] = [];
  const origLog = console.log;
  const origWarn = console.warn;
  const origError = console.error;
  const capturar = (...args: unknown[]) => {
    logs.push(args.map((a) => (typeof a === "string" ? a : JSON.stringify(a))).join(" "));
  };
  console.log = capturar;
  console.warn = capturar;
  console.error = capturar;

  try {
    const { res, enviado } = await executarPushCancelamento({
      posicaoResposta: new Error("CPF 012.345.678-90 Maria Teste +5561999998888"),
    });
    assertEquals(res.status, 200);
    assertEquals(enviado.title, "Aviso de cancelamento");
  } finally {
    console.log = origLog;
    console.warn = origWarn;
    console.error = origError;
  }

  const tudoLogado = logs.join("\n");
  assert(!tudoLogado.includes("012.345.678-90"), "log não pode conter CPF");
  assert(!tudoLogado.includes("Maria Teste"), "log não pode conter nome");
  assert(!tudoLogado.includes("999998888"), "log não pode conter telefone");
});

Deno.test("Lembretes 24h e 3h: interpolação Opção A homologada (k5R4tzjC)", async () => {
  const sa = await gerarContaDeServicoTeste();

  const notificacaoLembrete = {
    id: "e4000000-0000-4000-8000-000000000001",
    usuario_id: "a3000000-0000-4000-8000-000000000001",
    tipo: "lembrete_24h",
    referencia_id: "f4000000-0000-4000-8000-000000000001",
    payload: { turno_id: "f4000000-0000-4000-8000-000000000001" },
    tentativas: 0,
    estado_entrega: "pendente",
  };

  // deno-lint-ignore no-explicit-any
  let fcmEnviado: any = null;

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(new Response(JSON.stringify({ access_token: "token-123" }), { status: 200 }));
    }
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(new Response(JSON.stringify([notificacaoLembrete]), { status: 200 }));
    }
    if (url.includes("/rest/v1/dispositivo")) {
      return Promise.resolve(new Response(JSON.stringify([{ id: "disp-1", token_fcm: "fcm-tok-1", plataforma: "ios" }]), { status: 200 }));
    }
    if (url.includes("/messages:send")) {
      fcmEnviado = JSON.parse(init?.body as string);
      return Promise.resolve(new Response(JSON.stringify({ name: "msg-123" }), { status: 200 }));
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "x-agendador-secret": SEGREDO_TESTE,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({}),
  });

  const res = await processarEnvioPush(req, {
    agendadorSecret: SEGREDO_TESTE,
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient({
      notificacaoExpirada: false,
      obterConteudoPushLembrete: () => Promise.resolve({
        title: "Lembrete de turno amanhã",
        body: "Garçom em Bar Beirute amanhã às 11:00.",
      }),
    }),
  });

  assertEquals(res.status, 200);
  if (!fcmEnviado) {
    throw new Error("fcmEnviado não deveria ser nulo");
  }
  assertEquals(fcmEnviado.message.notification, undefined);
  assertEquals(fcmEnviado.message.apns?.payload?.aps?.alert?.title, "Lembrete de turno amanhã");
  assertEquals(fcmEnviado.message.apns?.payload?.aps?.alert?.body, "Garçom em Bar Beirute amanhã às 11:00.");
});

Deno.test("Lembretes 24h e 3h: caminho de reserva (Opção B) para profissional e contratante", () => {
  // Profissional: usa textos direcionados à pessoa do profissional (Opção B da proposta-textos.md)
  const p24 = titulosECorposPorTipo("lembrete_24h", { turno_id: "f4000000-0000-4000-8000-000000000001" });
  assertEquals(p24.title, "Lembrete de turno amanhã");
  assertEquals(p24.body, "Você tem um turno confirmado para amanhã. Confira os detalhes.");

  const p3 = titulosECorposPorTipo("lembrete_3h", { turno_id: "f4000000-0000-4000-8000-000000000001" });
  assertEquals(p3.title, "Seu turno começa em 3 horas");
  assertEquals(p3.body, "Seu turno começa em 3 horas. Toque para ver horário e local.");
  assert(!p3.body.toLowerCase().includes("contato"), "lembrete_3h não deve mencionar contato");

  // Contratante: usa textos direcionados à casa/painel (Opção B da proposta-textos.md), sem dizer "Seu turno"
  const c24 = titulosECorposPorTipo("lembrete_24h", {
    turno_id: "f4000000-0000-4000-8000-000000000001",
    estabelecimento_id: "e4000000-0000-4000-8000-000000000001",
  });
  assertEquals(c24.title, "Turno agendado para amanhã");
  assertEquals(c24.body, "Você tem turno confirmado para amanhã. Confira no painel.");

  const c3 = titulosECorposPorTipo("lembrete_3h", {
    turno_id: "f4000000-0000-4000-8000-000000000001",
    estabelecimento_id: "e4000000-0000-4000-8000-000000000001",
  });
  assertEquals(c3.title, "Turno em 3 horas");
  assertEquals(c3.body, "Turno confirmado começa em 3 horas. Acompanhe pelo app.");
});

Deno.test("Lembretes 24h e 3h: envio com fallback para contratante usa textos da casa (Opção B)", async () => {
  const sa = await gerarContaDeServicoTeste();

  const notificacaoLembreteContratante = {
    id: "e4000000-0000-4000-8000-000000000002",
    usuario_id: "a3000000-0000-4000-8000-000000000002",
    tipo: "lembrete_3h",
    referencia_id: "f4000000-0000-4000-8000-000000000001",
    payload: {
      turno_id: "f4000000-0000-4000-8000-000000000001",
      estabelecimento_id: "e4000000-0000-4000-8000-000000000001",
    },
    tentativas: 0,
    estado_entrega: "pendente",
  };

  // deno-lint-ignore no-explicit-any
  let fcmEnviado: any = null;

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(new Response(JSON.stringify({ access_token: "token-123" }), { status: 200 }));
    }
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(new Response(JSON.stringify([notificacaoLembreteContratante]), { status: 200 }));
    }
    if (url.includes("/rest/v1/dispositivo")) {
      return Promise.resolve(new Response(JSON.stringify([{ id: "disp-2", token_fcm: "fcm-tok-2", plataforma: "ios" }]), { status: 200 }));
    }
    if (url.includes("/messages:send")) {
      fcmEnviado = JSON.parse(init?.body as string);
      return Promise.resolve(new Response(JSON.stringify({ name: "msg-456" }), { status: 200 }));
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "x-agendador-secret": SEGREDO_TESTE,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({}),
  });

  const res = await processarEnvioPush(req, {
    agendadorSecret: SEGREDO_TESTE,
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient({
      notificacaoExpirada: false,
      obterConteudoPushLembrete: () => Promise.resolve(null),
    }),
  });

  assertEquals(res.status, 200);
  if (!fcmEnviado) {
    throw new Error("fcmEnviado não deveria ser nulo");
  }
  // Garante que contratante recebe "Turno em 3 horas" e NÃO "Seu turno começa em 3 horas"
  assertEquals(fcmEnviado.message.notification, undefined);
  assertEquals(fcmEnviado.message.apns?.payload?.aps?.alert?.title, "Turno em 3 horas");
  assertEquals(fcmEnviado.message.apns?.payload?.aps?.alert?.body, "Turno confirmado começa em 3 horas. Acompanhe pelo app.");
});

// ── Ciclo de vida do token (cartão wpNabtCO) ──────────────────────────────────
//
// A tabela `dispositivo` simulada em memória é o estado que o banco deixa depois de
// cada passo, provado no pgTAP 300: na troca de conta o token passa para B, e na saída
// `remover_dispositivo` apaga a linha. Aqui se prova o outro lado — que a Edge Function
// só manda para os aparelhos da conta destinatária, lidos por `usuario_id`.

const CONTA_A = "a3000000-0000-4000-8000-000000000001";
const CONTA_B = "b3000000-0000-4000-8000-000000000002";
const TOKEN_COMPARTILHADO = "fcm_token_aparelho_compartilhado_0001";

function mockCicloDoToken(
  dispositivos: Array<{ usuario_id: string; token_fcm: string }>,
  notificacoes: Record<string, string>,
  enviados: string[],
): typeof fetch {
  return (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    const json = (corpo: unknown) =>
      Promise.resolve(
        new Response(JSON.stringify(corpo), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        }),
      );

    if (url === "http://mock-oauth/token") {
      return json({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 });
    }

    const notif = url.match(/\/rest\/v1\/notificacao\?id=eq\.([^&]+)/);
    if (notif) {
      return json([
        {
          id: notif[1],
          usuario_id: notificacoes[notif[1]],
          tipo: "vaga",
          referencia_id: "v3000000-0000-4000-8000-000000000001",
          payload: {},
          tentativas: 0,
          estado_entrega: "pendente",
          proxima_tentativa_em: null,
        },
      ]);
    }

    const disp = url.match(/\/rest\/v1\/dispositivo\?usuario_id=eq\.([^&]+)/);
    if (disp) {
      return json(
        dispositivos
          .filter((d) => d.usuario_id === disp[1])
          .map((d, i) => ({ id: `d${i}`, token_fcm: d.token_fcm, plataforma: "ios" })),
      );
    }

    if (url.includes("/messages:send") && init?.body) {
      const corpo = JSON.parse(init.body as string);
      enviados.push(corpo.message.token);
      return json({ name: "projects/frila-test-project/messages/msg_ciclo" });
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };
}

async function enviarNotificacao(
  notificacaoId: string,
  fetchFn: typeof fetch,
  sqlClient?: SqlClient,
): Promise<{ status: string; detalhe?: string }> {
  const sa = await gerarContaDeServicoTeste();
  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
    body: JSON.stringify({ notificacao_id: notificacaoId }),
  });
  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: sqlClient ?? criarMockSqlClient(),
  });
  assertEquals(res.status, 200);
  return (await res.json()).relatorio[0];
}

Deno.test("Ciclo do token: depois da troca de conta, só a conta B recebe push no aparelho", async () => {
  // Estado depois de A e em seguida B registrarem o mesmo token (troca de dono).
  const dispositivos = [{ usuario_id: CONTA_B, token_fcm: TOKEN_COMPARTILHADO }];
  const notificacoes = {
    "a3000000-0000-4000-8000-00000000000a": CONTA_A,
    "a3000000-0000-4000-8000-00000000000b": CONTA_B,
  };
  const enviados: string[] = [];
  const fetchFn = mockCicloDoToken(dispositivos, notificacoes, enviados);

  const paraA = await enviarNotificacao("a3000000-0000-4000-8000-00000000000a", fetchFn);
  assertEquals(paraA.status, "falhou");
  assertEquals(paraA.detalhe, "sem_dispositivo");
  assertEquals(enviados, [], "O push da conta A não pode sair para o aparelho que passou para B");

  const paraB = await enviarNotificacao("a3000000-0000-4000-8000-00000000000b", fetchFn);
  assertEquals(paraB.status, "enviada");
  assertEquals(enviados, [TOKEN_COMPARTILHADO]);
});

Deno.test("Ciclo do token: depois de sair da conta, nenhuma notificação sai para o aparelho", async () => {
  // Estado depois de remover_dispositivo: a linha do aparelho não existe mais.
  const dispositivos: Array<{ usuario_id: string; token_fcm: string }> = [];
  const notificacoes = { "a3000000-0000-4000-8000-00000000000c": CONTA_B };
  const enviados: string[] = [];

  const relatorio = await enviarNotificacao(
    "a3000000-0000-4000-8000-00000000000c",
    mockCicloDoToken(dispositivos, notificacoes, enviados),
  );

  assertEquals(relatorio.status, "falhou");
  assertEquals(relatorio.detalhe, "sem_dispositivo");
  assertEquals(enviados, [], "Aparelho que saiu da conta não recebe push");
});

// ── D-19: a leitura dos aparelhos falhou não é "sem aparelho" ─────────────────
//
// No frila-dev (13/11, 01:30), o avaliacao_disponivel da casa falhou como sem_dispositivo,
// permanente, com 1 aparelho registrado: a leitura de `dispositivo` falhou e a função seguiu com a
// lista vazia. Falha da leitura é erro passageiro: nada sai agora e o aviso volta com backoff.

function mockLeituraDeAparelhoFalha(
  modo: "http_503" | "rede",
  enviados: string[],
): typeof fetch {
  const base = mockCicloDoToken(
    [{ usuario_id: CONTA_A, token_fcm: TOKEN_COMPARTILHADO }],
    { "a3000000-0000-4000-8000-0000000000d1": CONTA_A },
    enviados,
  );
  return (input: RequestInfo | URL, init?: RequestInit) => {
    if (input.toString().includes("/rest/v1/dispositivo?")) {
      return modo === "rede"
        ? Promise.reject(new TypeError("error sending request: connection reset"))
        : Promise.resolve(new Response('{"message":"upstream"}', { status: 503 }));
    }
    return base(input, init);
  };
}

for (const modo of ["http_503", "rede"] as const) {
  Deno.test(`D-19: leitura de aparelhos falhou (${modo}): nada sai e o aviso volta como erro transitório`, async () => {
    const enviados: string[] = [];
    const chamadasFalha: GravarFalhaPushParams[] = [];
    const item = await enviarNotificacao(
      "a3000000-0000-4000-8000-0000000000d1",
      mockLeituraDeAparelhoFalha(modo, enviados),
      criarMockSqlClient({ chamadasFalha }),
    );
    assertEquals(item.status, "pendente");
    assertEquals(item.detalhe, "erro_transitorio: leitura_de_aparelho");
    assertEquals(enviados, []);
    assertEquals(chamadasFalha.length, 1);
    assertEquals(chamadasFalha[0].permanente, false, "não vira sem_dispositivo permanente");
    assertEquals(chamadasFalha[0].motivo, "erro_transitorio: leitura_de_aparelho");
    assert(typeof chamadasFalha[0].proximaTentativaEm === "string", "volta com backoff");
  });
}

Deno.test("D-19: a leitura que responde lista vazia continua sendo sem_dispositivo permanente", async () => {
  const enviados: string[] = [];
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const item = await enviarNotificacao(
    "a3000000-0000-4000-8000-0000000000d2",
    mockCicloDoToken([], { "a3000000-0000-4000-8000-0000000000d2": CONTA_B }, enviados),
    criarMockSqlClient({ chamadasFalha }),
  );
  assertEquals(item.detalhe, "sem_dispositivo");
  assertEquals(chamadasFalha[0]?.permanente, true);
});

// ── Textos de vaga e teto da RN23 (cartão ee3MT3fH) ───────────────────────────
//
// Os textos saem da planilha de notificações do design (proposta aprovada em 28/09):
// vaga única, urgente e reaberta na Opção B (o banco ainda não tem a região), e a
// agrupada na Opção A, com a quantidade interpolada no envio.

Deno.test("candidatura_recusada: texto aprovado cabe no push e não interpola nomes", () => {
  for (const [payload, variaveis] of [
    [{}, {}],
    [
      { estabelecimento_id: "x", estabelecimento: "Casa de teste", vaga: "Vaga de teste" },
      { estabelecimento: "Casa de teste", funcao: "garçom", regiao: "Região de teste" },
    ],
  ] as Array<[Record<string, unknown>, VariaveisDoTexto]>) {
    const texto = titulosECorposPorTipo("candidatura_recusada", payload, variaveis);
    assertEquals(texto, {
      title: "Vaga preenchida",
      body: "A vaga foi preenchida com outro profissional. Você está livre para novas vagas.",
    });
    assert(texto.body.length <= 110, `corpo longo: ${texto.body}`);
  }
});

Deno.test("RN23: textos de vaga seguem a planilha (casos 01, 02 e 04)", () => {
  assertEquals(titulosECorposPorTipo("vaga", { vaga_id: "x" }), {
    title: "Nova vaga no Frila",
    body: "Nova vaga compatível com seu perfil. Toque para ver detalhes.",
  });
  assertEquals(titulosECorposPorTipo("vaga", {}, { urgente: true }), {
    title: "Vaga urgente no Frila",
    body: "Vaga com início nas próximas 2 horas. Confira agora.",
  });
  assertEquals(titulosECorposPorTipo("vaga", { reaberta: true }, { urgente: true }), {
    title: "Vaga reaberta",
    body: "Uma vaga recente está aberta novamente para candidatura.",
  });
});

Deno.test("RN23: a agrupada interpola a quantidade (caso 03) e cai na Opção B sem ela", () => {
  assertEquals(titulosECorposPorTipo("vagas_agrupadas", {}, { quantidade: 3 }), {
    title: "Vagas disponíveis",
    body: "3 vagas novas perto de você. Toque para conferir.",
  });
  assertEquals(titulosECorposPorTipo("vagas_agrupadas", {}, {}), {
    title: "Vagas disponíveis",
    body: "Novas vagas compatíveis perto de você. Toque para conferir.",
  });
  assertEquals(
    titulosECorposPorTipo("vagas_agrupadas", {}, { quantidade: 1 }).body,
    "Novas vagas compatíveis perto de você. Toque para conferir.",
  );
});

Deno.test("RN23: títulos e corpos de vaga cabem na tela bloqueada do iPhone SE", () => {
  const casos = [
    titulosECorposPorTipo("vaga", {}),
    titulosECorposPorTipo("vaga", {}, { urgente: true }),
    titulosECorposPorTipo("vaga", { reaberta: true }),
    titulosECorposPorTipo("vagas_agrupadas", {}, { quantidade: 200 }),
    titulosECorposPorTipo("vagas_agrupadas", {}, {}),
  ];
  for (const { title, body } of casos) {
    assert(title.length <= 32, `título longo: ${title}`);
    assert(body.length <= 85, `corpo longo: ${body}`);
  }
});

Deno.test("RN23: o envio da agrupada lê a contagem e usa no corpo do push", async () => {
  const corpos: string[] = [];
  const chamadas: string[] = [];
  const sa = await gerarContaDeServicoTeste();
  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    const json = (corpo: unknown) =>
      Promise.resolve(
        new Response(JSON.stringify(corpo), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        }),
      );
    if (url.includes("oauth2") || url.includes("/token")) {
      return json({ access_token: "tok", expires_in: 3600, token_type: "Bearer" });
    }
    if (url.includes("/rest/v1/notificacao?")) {
      assert(url.includes("urgente"), "a leitura da fila traz a coluna urgente");
      return json([{
        id: "a3300000-0000-4000-8000-000000000001",
        usuario_id: "a3300000-0000-4000-8000-000000000002",
        tipo: "vagas_agrupadas",
        referencia_id: "a3300000-0000-4000-8000-000000000003",
        payload: { tipo: "vagas_agrupadas" },
        tentativas: 0,
        estado_entrega: "pendente",
        proxima_tentativa_em: null,
        urgente: false,
      }]);
    }
    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return json([{ id: "d1", token_fcm: "fcm_token_agrupada_000000001", plataforma: "ios" }]);
    }
    if (url.includes("/messages:send")) {
      const msg = JSON.parse(String(init?.body ?? "{}"));
      assertEquals(msg?.message?.notification, undefined);
      corpos.push(msg?.message?.apns?.payload?.aps?.alert?.body ?? "");
      return json({ name: "projects/p/messages/1" });
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const sqlClient = criarMockSqlClient({
    contextoDoPush: () => {
      chamadas.push("contexto_do_push");
      return { quantidade: 4 };
    },
  });

  const res = await processarEnvioPush(
    new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
      body: JSON.stringify({}),
    }),
    {
      supabaseUrl: "http://mock-db",
      serviceRoleKey: "srk",
      agendadorSecret: SEGREDO_TESTE,
      serviceAccount: sa,
      fetchFn: mockFetch,
      fcmApiUrl: "http://mock-fcm/messages:send",
      sqlClient,
    },
  );

  assertEquals(res.status, 200);
  assertEquals(chamadas, ["contexto_do_push"]);
  assertEquals(corpos, ["4 vagas novas perto de você. Toque para conferir."]);
});

// ── Alerta de vaga vazia na janela crítica (cartão vUR0Ltkb) ──────────────────
//
// Texto da planilha de notificações, push 06, Op. A aprovada em 28/09: a função e o
// horário são lidos no banco na hora do envio. Sem as duas variáveis, sai a Op. B da
// mesma planilha — nunca um texto inventado aqui.

Deno.test("vaga_vazia: Op. A com função e horário interpolados", () => {
  const { title, body } = titulosECorposPorTipo("vaga_vazia", {}, {
    funcao: "Garçom",
    horario: "18:00",
  });
  assertEquals(title, "Vaga ainda em aberto");
  assertEquals(body, "A posição de Garçom das 18:00 ainda não foi preenchida.");
  assert(title.length <= 32, "título cabe na tela bloqueada do iPhone SE");
  assert(body.length <= 85, "corpo cabe na tela bloqueada do iPhone SE");
});

Deno.test("vaga_vazia: sem as variáveis, cai na Op. B da planilha", () => {
  const { title, body } = titulosECorposPorTipo("vaga_vazia", {});
  assertEquals(title, "Vaga ainda em aberto");
  assertEquals(body, "Sua vaga ainda possui posição em aberto próxima ao horário.");
});

Deno.test("formatarHorario: horário de Brasília, 24 h", () => {
  assertEquals(formatarHorario("2026-10-03T21:00:00+00:00"), "18:00");
  assertEquals(formatarHorario("2026-10-03T22:30:00Z"), "19:30");
  assertEquals(formatarHorario("não é data"), undefined);
});

Deno.test("vaga_vazia: a enviar-push lê função e horário da posição e manda a Op. A", async () => {
  const sa = await gerarContaDeServicoTeste();
  const POSICAO = "c3400000-0000-4000-8000-000000000041";
  const VAGA = "c3400000-0000-4000-8000-000000000031";
  // deno-lint-ignore no-explicit-any
  const enviado: { mensagem?: any } = {};
  let consultaPosicao = "";

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(new Response(
        JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
        { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(new Response(JSON.stringify([{
        id: "c3400000-0000-4000-8000-0000000000a1",
        usuario_id: "c3400000-0000-4000-8000-000000000001",
        tipo: "vaga_vazia",
        referencia_id: POSICAO,
        payload: { tipo: "vaga_vazia", vaga_id: VAGA, posicao_id: POSICAO },
        tentativas: 0,
        estado_entrega: "pendente",
        proxima_tentativa_em: null,
      }]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/rest/v1/posicao?")) {
      consultaPosicao = url;
      return Promise.resolve(new Response(JSON.stringify([{
        inicio_em: "2026-10-03T21:00:00+00:00",
        vaga: { funcao: { nome: "Garçom" } },
      }]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(new Response(
        JSON.stringify([{ id: "disp-1", token_fcm: "fcm_token_casa", plataforma: "ios" }]),
        { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/messages:send")) {
      enviado.mensagem = JSON.parse(init?.body as string).message;
      return Promise.resolve(new Response(
        JSON.stringify({ name: "projects/frila-test-project/messages/msg_vv" }),
        { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const res = await processarEnvioPush(
    new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
      body: JSON.stringify({ notificacao_id: "c3400000-0000-4000-8000-0000000000a1" }),
    }),
    { serviceAccount: sa, fetchFn: mockFetch, fcmApiUrl: "http://mock-fcm/messages:send", sqlClient: criarMockSqlClient() },
  );

  assertEquals(res.status, 200);
  assertMatch(consultaPosicao, new RegExp(`id=eq\\.${POSICAO}`));
  assert(enviado.mensagem !== undefined, "o FCM foi chamado");
  assertEquals(enviado.mensagem!.notification, undefined);
  assertEquals(enviado.mensagem!.apns.payload.aps.alert.title, "Vaga ainda em aberto");
  assertEquals(enviado.mensagem!.apns.payload.aps.alert.body,
    "A posição de Garçom das 18:00 ainda não foi preenchida.");
  // O destino do toque: Minhas vagas com a vaga em alerta. Só ids (RN15).
  assertEquals(enviado.mensagem!.data, { tipo: "vaga_vazia", vaga_id: VAGA, posicao_id: POSICAO });
});

Deno.test("vaga_vazia: se a leitura da posição falha, o push sai com a Op. B", async () => {
  const sa = await gerarContaDeServicoTeste();
  // deno-lint-ignore no-explicit-any
  const enviado: { mensagem?: any } = {};

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url === "http://mock-oauth/token") {
      return Promise.resolve(new Response(
        JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
        { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(new Response(JSON.stringify([{
        id: "c3400000-0000-4000-8000-0000000000a2",
        usuario_id: "c3400000-0000-4000-8000-000000000001",
        tipo: "vaga_vazia",
        referencia_id: "c3400000-0000-4000-8000-000000000041",
        payload: { vaga_id: "c3400000-0000-4000-8000-000000000031",
                   posicao_id: "c3400000-0000-4000-8000-000000000041" },
        tentativas: 0, estado_entrega: "pendente", proxima_tentativa_em: null,
      }]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/rest/v1/posicao?")) {
      return Promise.resolve(new Response("erro", { status: 500 }));
    }
    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(new Response(
        JSON.stringify([{ id: "disp-1", token_fcm: "fcm_token_casa", plataforma: "ios" }]),
        { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/messages:send")) {
      enviado.mensagem = JSON.parse(init?.body as string).message;
      return Promise.resolve(new Response("{}", { status: 200 }));
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const res = await processarEnvioPush(
    new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
      body: JSON.stringify({ notificacao_id: "c3400000-0000-4000-8000-0000000000a2" }),
    }),
    { serviceAccount: sa, fetchFn: mockFetch, fcmApiUrl: "http://mock-fcm/messages:send", sqlClient: criarMockSqlClient() },
  );

  assertEquals(res.status, 200);
  assertEquals(enviado.mensagem!.notification, undefined);
  assertEquals(enviado.mensagem!.apns.payload.aps.alert.body,
    "Sua vaga ainda possui posição em aberto próxima ao horário.");
});

// ── Testes de SqlClient e garantia contra RPCs via PostgREST (IoQPWtWs) ───────

Deno.test("SqlClient: criarSqlClient falha fechado se DATABASE_URL ou SUPABASE_DB_URL não configurados", () => {
  const dbUrlAntes = Deno.env.get("DATABASE_URL");
  const supabaseDbUrlAntes = Deno.env.get("SUPABASE_DB_URL");
  try {
    Deno.env.delete("DATABASE_URL");
    Deno.env.delete("SUPABASE_DB_URL");
    let lancou = false;
    try {
      criarSqlClient();
    } catch (err) {
      lancou = true;
      assert(err instanceof Error);
      assert(err.message.includes("DATABASE_URL ou SUPABASE_DB_URL é obrigatório"));
    }
    assert(lancou, "Deveria ter lançado erro de variável ausente");
  } finally {
    if (dbUrlAntes) Deno.env.set("DATABASE_URL", dbUrlAntes);
    if (supabaseDbUrlAntes) Deno.env.set("SUPABASE_DB_URL", supabaseDbUrlAntes);
  }
});

Deno.test("SqlClient: criarSqlClient respeita sqlClient injetado via dependências", () => {
  const mock = criarMockSqlClient();
  const res = criarSqlClient({ sqlClient: mock });
  assertEquals(res, mock);
});

Deno.test("Segurança / PostgREST: nenhuma RPC de privado.* é chamada via PostgREST /rest/v1/rpc/", async () => {
  const sa = await gerarContaDeServicoTeste();
  const chamadasPostgrestRpc: string[] = [];
  const sqlClient = criarMockSqlClient();

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();

    if (url.includes("/rest/v1/rpc/")) {
      chamadasPostgrestRpc.push(url);
      return Promise.resolve(new Response(JSON.stringify({ message: "Not Found" }), { status: 404 }));
    }

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "a5000000-0000-4000-8000-000000000005",
              usuario_id: "u5000000-0000-4000-8000-000000000005",
              tipo: "vaga",
              referencia_id: "v5000000-0000-4000-8000-000000000005",
              payload: {},
              tentativas: 0,
              estado_entrega: "pendente",
              proxima_tentativa_em: null,
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            { id: "d5", token_fcm: "fcm_token_5", plataforma: "android" },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send")) {
      return Promise.resolve(new Response("{}", { status: 200 }));
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ notificacao_id: "a5000000-0000-4000-8000-000000000005" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient,
  });

  assertEquals(res.status, 200);
  assertEquals(chamadasPostgrestRpc.length, 0, "Nenhuma RPC deve ser invocada via PostgREST /rest/v1/rpc/");
});

// ── Região Administrativa e Interpolação nos Pushes (cartão x0jkygj0) ─────────
//
// Pushes 01, 02 e 04 interpolam {funcao} e {bairro_ou_regiao} (Opção A aprovada).
// Pushes 09 e 11 interpolam local como {estabelecimento} ({regiao}) (decisão VyY2SGsX).
// Garantia de privacidade RN10 e RN15: sem telefone nem logradouro com número.

Deno.test("x0jkygj0: capitalizar primeira letra da função", () => {
  assertEquals(capitalizar("garçom"), "Garçom");
  assertEquals(capitalizar("auxiliar de cozinha"), "Auxiliar de cozinha");
  assertEquals(capitalizar(""), "");
});

Deno.test("x0jkygj0: push 01 (vaga única) interpola função e região (Opção A) e cai na Opção B se ausentes", () => {
  const comVars = titulosECorposPorTipo("vaga", { vaga_id: "00000000-0000-4000-8000-000000000001" }, {
    funcao: "garçom",
    regiao: "Plano Piloto",
  });
  assertEquals(comVars, {
    title: "Nova vaga no Frila",
    body: "Garçom em Plano Piloto. Toque para ver detalhes.",
  });
  assert(comVars.title.length <= 32, "título cabe na tela bloqueada do iPhone SE");
  assert(comVars.body.length <= 85, "corpo cabe na tela bloqueada do iPhone SE");

  const semVars = titulosECorposPorTipo("vaga", { vaga_id: "00000000-0000-4000-8000-000000000001" });
  assertEquals(semVars, {
    title: "Nova vaga no Frila",
    body: "Nova vaga compatível com seu perfil. Toque para ver detalhes.",
  });
});

Deno.test("x0jkygj0: push 02 (vaga urgente) interpola função e região (Opção A) e cai na Opção B se ausentes", () => {
  const comVars = titulosECorposPorTipo("vaga", { urgente: true }, {
    funcao: "cozinheiro",
    regiao: "Taguatinga",
  });
  assertEquals(comVars, {
    title: "Vaga urgente no Frila",
    body: "Cozinheiro com início próximo em Taguatinga. Confira agora.",
  });
  assert(comVars.title.length <= 32, "título cabe na tela bloqueada do iPhone SE");
  assert(comVars.body.length <= 85, "corpo cabe na tela bloqueada do iPhone SE");

  const semVars = titulosECorposPorTipo("vaga", { urgente: true });
  assertEquals(semVars, {
    title: "Vaga urgente no Frila",
    body: "Vaga com início nas próximas 2 horas. Confira agora.",
  });
});

Deno.test("x0jkygj0: push 04 (vaga reaberta) interpola função e região (Opção A) e cai na Opção B se ausentes", () => {
  const comVars = titulosECorposPorTipo("vaga", { reaberta: true }, {
    funcao: "bartender",
    regiao: "Águas Claras",
  });
  assertEquals(comVars, {
    title: "Vaga reaberta",
    body: "Bartender disponível novamente em Águas Claras.",
  });
  assert(comVars.title.length <= 32, "título cabe na tela bloqueada do iPhone SE");
  assert(comVars.body.length <= 85, "corpo cabe na tela bloqueada do iPhone SE");

  const semVars = titulosECorposPorTipo("vaga", { reaberta: true });
  assertEquals(semVars, {
    title: "Vaga reaberta",
    body: "Uma vaga recente está aberta novamente para candidatura.",
  });
});

Deno.test("x0jkygj0: pushes 09 e 11 interpolam local como {estabelecimento} ({regiao})", () => {
  const p09 = titulosECorposPorTipo("lembrete_24h", {}, {
    funcao: "garçom",
    estabelecimento: "Bar Beirute",
    regiao: "Asa Sul",
    horario: "19:00",
  });
  assertEquals(p09, {
    title: "Lembrete de turno amanhã",
    body: "Garçom em Bar Beirute (Asa Sul) amanhã às 19:00.",
  });
  assert(p09.title.length <= 32, "título cabe na tela bloqueada do iPhone SE");
  assert(p09.body.length <= 85, "corpo cabe na tela bloqueada do iPhone SE");

  const p11 = titulosECorposPorTipo("lembrete_3h", {}, {
    funcao: "garçom",
    estabelecimento: "Bar Beirute",
    regiao: "Asa Sul",
    horario: "19:00",
  });
  assertEquals(p11, {
    title: "Seu turno começa em 3 horas",
    body: "Garçom em Bar Beirute (Asa Sul) às 19:00. Planeje seu trajeto.",
  });
  assert(p11.title.length <= 32, "título cabe na tela bloqueada do iPhone SE");
  assert(p11.body.length <= 85, "corpo cabe na tela bloqueada do iPhone SE");

  // Fallback quando não há região: usa apenas {estabelecimento}
  const p09SemRegiao = titulosECorposPorTipo("lembrete_24h", {}, {
    funcao: "garçom",
    estabelecimento: "Bar Beirute",
    horario: "19:00",
  });
  assertEquals(p09SemRegiao, {
    title: "Lembrete de turno amanhã",
    body: "Garçom em Bar Beirute amanhã às 19:00.",
  });

  const p11SemRegiao = titulosECorposPorTipo("lembrete_3h", {}, {
    funcao: "garçom",
    estabelecimento: "Bar Beirute",
    horario: "19:00",
  });
  assertEquals(p11SemRegiao, {
    title: "Seu turno começa em 3 horas",
    body: "Garçom em Bar Beirute às 19:00. Planeje seu trajeto.",
  });
});

Deno.test("x0jkygj0: buscarVariaveisDoTexto lê função e região para vaga", async () => {
  const mockFetch = (caminho: string): Promise<Response> => {
    if (caminho.startsWith("vaga?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              regiao_administrativa: "Plano Piloto",
              funcao: { nome: "garçom" },
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    return Promise.reject(new Error(`URL não tratada: ${caminho}`));
  };

  const vars = await buscarVariaveisDoTexto(
    "vaga",
    { vaga_id: "00000000-0000-4000-8000-000000000001", urgente: true },
    mockFetch,
  );
  assertEquals(vars.funcao, "garçom");
  assertEquals(vars.regiao, "Plano Piloto");
  assertEquals(vars.urgente, true);
});

Deno.test("x0jkygj0: buscarVariaveisDoTexto lê turno, estabelecimento e região para lembrete", async () => {
  const mockFetch = (caminho: string): Promise<Response> => {
    if (caminho.startsWith("turno?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              posicao: {
                inicio_em: "2026-10-15T22:00:00Z", // 19:00 em Brasília
                vaga: {
                  regiao_administrativa: "Asa Sul",
                  funcao: { nome: "garçom" },
                  estabelecimento: { nome: "Bar Beirute" },
                },
              },
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    return Promise.reject(new Error(`URL não tratada: ${caminho}`));
  };

  const vars = await buscarVariaveisDoTexto(
    "lembrete_24h",
    { turno_id: "00000000-0000-4000-8000-000000000002" },
    mockFetch,
  );
  assertEquals(vars.funcao, "garçom");
  assertEquals(vars.estabelecimento, "Bar Beirute");
  assertEquals(vars.regiao, "Asa Sul");
  assertEquals(vars.horario, "19:00");
});

Deno.test("x0jkygj0: processarEnvioPush envia lembrete com {estabelecimento} ({regiao}) sem ser sobrescrito", async () => {
  const sa = await gerarContaDeServicoTeste();
  const notificacaoLembrete = {
    id: "e0000000-0000-4000-8000-000000000099",
    usuario_id: "a3000000-0000-4000-8000-000000000001",
    tipo: "lembrete_24h",
    referencia_id: "f4000000-0000-4000-8000-000000000001",
    payload: { turno_id: "f4000000-0000-4000-8000-000000000001" },
    tentativas: 0,
    estado_entrega: "pendente",
  };

  // deno-lint-ignore no-explicit-any
  let fcmEnviado: any = null;

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();

    if (url === "http://mock-oauth/token") {
      return Promise.resolve(new Response(JSON.stringify({ access_token: "token-123" }), { status: 200 }));
    }
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(new Response(JSON.stringify([notificacaoLembrete]), { status: 200 }));
    }
    if (url.includes("/rest/v1/dispositivo")) {
      return Promise.resolve(new Response(JSON.stringify([{ id: "disp-1", token_fcm: "fcm-tok-1", plataforma: "ios" }]), { status: 200 }));
    }
    if (url.includes("/rest/v1/turno?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              posicao: {
                inicio_em: "2026-10-15T22:00:00Z", // 19:00 em Brasília
                vaga: {
                  regiao_administrativa: "Asa Sul",
                  funcao: { nome: "garçom" },
                  estabelecimento: { nome: "Bar Beirute" },
                },
              },
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/messages:send")) {
      fcmEnviado = JSON.parse(init?.body as string);
      return Promise.resolve(new Response(JSON.stringify({ name: "msg-123" }), { status: 200 }));
    }

    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "x-agendador-secret": SEGREDO_TESTE,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({}),
  });

  const res = await processarEnvioPush(req, {
    agendadorSecret: SEGREDO_TESTE,
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient({
      notificacaoExpirada: false,
      obterConteudoPushLembrete: () => Promise.resolve({
        title: "Lembrete desatualizado",
        body: "Garçom em Bar Beirute amanhã às 19:00.", // sem região
      }),
    }),
  });

  assertEquals(res.status, 200);
  if (!fcmEnviado) {
    throw new Error("fcmEnviado não deveria ser nulo");
  }
  assertEquals(fcmEnviado.message.notification, undefined);
  assertEquals(fcmEnviado.message.apns?.payload?.aps?.alert?.title, "Lembrete de turno amanhã");
  assertEquals(fcmEnviado.message.apns?.payload?.aps?.alert?.body, "Garçom em Bar Beirute (Asa Sul) amanhã às 19:00.");
});



// ── Fim sem check-out (cartão qcVimM84) ───────────────────────────────────────
//
// O tipo já existia no `tipo_notificacao` e o texto já estava aqui; o que faltava era
// quem cria a notificação, e isso entrou em `privado.alertar_fim_sem_checkout`. Estes
// dois testes fixam o outro lado do cartão: o texto, e o que ele não pode dizer.

Deno.test("qcVimM84: o texto de fim_sem_checkout pede o check-out, e nada mais", () => {
  assertEquals(titulosECorposPorTipo("fim_sem_checkout", {}), {
    title: "Check-out pendente",
    body: "O horário previsto do turno encerrou. Registre o check-out.",
  });
});

Deno.test("qcVimM84 3: nenhum texto de push fala em hora extra nem sugere cálculo", () => {
  // O critério 3 é sobre tela, e a tela é iOS. O que o backend pode garantir é que ele
  // nunca manda o número nem a palavra: o app registra, não calcula.
  const tipos = [
    "vaga",
    "vagas_agrupadas",
    "confirmacao",
    "lembrete_24h",
    "lembrete_3h",
    "inicio_sem_checkin",
    "atraso_15min",
    "fim_sem_checkout",
    "vaga_vazia",
    "checkin",
    "checkin_manual_pendente",
    "cancelamento",
    "avaliacao_disponivel",
  ];

  const proibido = /(hora|horas)\s+extra|extra\s*s?\b.*\bhora|adicional noturno/i;
  for (const tipo of tipos) {
    const { title, body } = titulosECorposPorTipo(tipo, {});
    assert(!proibido.test(title), `o título de ${tipo} fala em hora extra`);
    assert(!proibido.test(body), `o corpo de ${tipo} fala em hora extra`);
    // Nem número de minutos ou horas: o texto não carrega duração nenhuma.
    assert(
      !/\b\d+\s*(min|minutos?|h|horas?)\b/i.test(body) || tipo.startsWith("lembrete") ||
        tipo === "atraso_15min" || tipo === "lembrete_3h",
      `o corpo de ${tipo} carrega uma duração`,
    );
  }
});

// Cartão BsXIZHOw: textos de suspensão e reativação sem motivo no push (RN15)
Deno.test("BsXIZHOw: textos de suspensao e reativacao cabem no iPhone SE e nao trazem o motivo", () => {
  const susp = titulosECorposPorTipo("suspensao", { motivo: "Fraude grave confirmada" });
  assertEquals(susp, {
    title: "Aviso sobre sua conta",
    body: "Sua conta foi suspensa. Abra o aplicativo para mais detalhes.",
  });
  assert(susp.title.length <= 32, "título de suspensao cabe na tela bloqueada do iPhone SE");
  assert(susp.body.length <= 85, "corpo de suspensao cabe na tela bloqueada do iPhone SE");
  assert(!susp.body.includes("Fraude"), "o motivo da suspensão não vai no corpo do push");

  const reat = titulosECorposPorTipo("reativacao", { motivo: "Contestação aceita" });
  assertEquals(reat, {
    title: "Conta reativada",
    body: "Sua conta foi reativada e está pronta para uso.",
  });
  assert(reat.title.length <= 32, "título de reativacao cabe na tela bloqueada do iPhone SE");
  assert(reat.body.length <= 85, "corpo de reativacao cabe na tela bloqueada do iPhone SE");
  assert(!reat.body.includes("Contestação"), "o motivo da reativação não vai no corpo do push");
});

// Contrato 0.2.62 / RN15, RN22: Aviso de turno não verificado aos dois lados
Deno.test("0.2.62: turno_nao_verificado tem titulo e corpo conforme contrato e cabe na tela bloqueada", () => {
  const notif = titulosECorposPorTipo("turno_nao_verificado", {});
  assertEquals(notif, {
    title: "Turno não verificado",
    body: "A presença no turno não foi confirmada dentro do prazo. O turno foi encerrado como não verificado.",
  });
  assert(notif.title.length <= 32, "título de turno_nao_verificado cabe na tela bloqueada do iPhone SE");
  assert(!notif.body.includes("@"), "não contém e-mail");
  assert(!notif.body.includes("+55"), "não contém telefone");
});

// Contrato 0.2.77 / RN15, RN22: Lembretes à casa sobre chegada não confirmada (30min antes e no fim)
Deno.test("0.2.77: lembrete_30min_fim_turno e lembrete_fim_turno tem titulo e corpo conforme contrato e cabem na tela bloqueada", () => {
  const lembrete30 = titulosECorposPorTipo("lembrete_30min_fim_turno", {});
  assertEquals(lembrete30, {
    title: "Chegada a confirmar",
    body: "Ainda há chegada sem confirmar nesta vaga. O turno termina em 30 minutos.",
  });
  assert(lembrete30.title.length <= 40, "título de lembrete_30min_fim_turno cabe no iPhone SE");
  assert(lembrete30.body.length <= 110, "corpo de lembrete_30min_fim_turno cabe no iPhone SE");
  assert(!lembrete30.body.includes("@"), "não contém e-mail");
  assert(!lembrete30.body.includes("+55"), "não contém telefone");

  const lembreteFim = titulosECorposPorTipo("lembrete_fim_turno", {});
  assertEquals(lembreteFim, {
    title: "Turno encerrado",
    body: "O turno terminou e ainda há chegada sem confirmar. Você tem até 24 horas.",
  });
  assert(lembreteFim.title.length <= 40, "título de lembrete_fim_turno cabe no iPhone SE");
  assert(lembreteFim.body.length <= 110, "corpo de lembrete_fim_turno cabe no iPhone SE");
  assert(!lembreteFim.body.includes("@"), "não contém e-mail");
  assert(!lembreteFim.body.includes("+55"), "não contém telefone");
});

// Hardening de Produção (cartão kT7NhMGV): B7, B5, B4, B3
Deno.test("kT7NhMGV / B7: processarEnvioPush recusa notificacao_id invalido com 422 campo_invalido", async () => {
  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ notificacao_id: "invalido-not-uuid" }),
  });

  const res = await processarEnvioPush(req, {
    agendadorSecret: SEGREDO_TESTE,
  });

  assertEquals(res.status, 422);
  const json = await res.json();
  assertEquals(json.ok, false);
  assertEquals(json.erro, "campo_invalido");
  assertEquals(json.campo, "notificacao_id");
});

Deno.test("kT7NhMGV / B5: carregarContaDeServico com JSON malformado nao lanca erro e retorna null", () => {
  const fcmAntigo = Deno.env.get("FCM_SERVICE_ACCOUNT");
  try {
    Deno.env.set("FCM_SERVICE_ACCOUNT", "conteudo-invalido-que-nao-e-json{");
    const sa = carregarContaDeServico();
    assertEquals(sa, null);
  } finally {
    if (fcmAntigo !== undefined) {
      Deno.env.set("FCM_SERVICE_ACCOUNT", fcmAntigo);
    } else {
      Deno.env.delete("FCM_SERVICE_ACCOUNT");
    }
  }
});

Deno.test("kT7NhMGV / B4: falha de autenticacao OAuth Google responde 500 sem detalhe interno", async () => {
    reiniciarCacheDeToken();
  const sa: FcmServiceAccount = {
    client_email: "test@example.com",
    private_key: "-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQC...\n-----END PRIVATE KEY-----",
    project_id: "test-proj",
  };

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "b1000000-0000-4000-8000-000000000001",
              usuario_id: "u1000000-0000-4000-8000-000000000001",
              tipo: "vaga",
              referencia_id: "v1000000-0000-4000-8000-000000000001",
              payload: {},
              tentativas: 0,
              estado_entrega: "pendente",
              proxima_tentativa_em: null,
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/rest/v1/dispositivo")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            { id: "a1000000-0000-4000-8000-000000000001", token_fcm: "tok_fcm_teste", plataforma: "ios" },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    // Falha o OAuth (o token só é buscado agora, com aparelho capaz no lote)
    return Promise.reject(new Error("Falha de rede interna simulada com stack sensível"));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ notificacao_id: "b1000000-0000-4000-8000-000000000001" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
    agendadorSecret: SEGREDO_TESTE,
  });

  assertEquals(res.status, 500);
  const json = await res.json();
  assertEquals(json.ok, false);
  assertEquals(json.erro, "falha_oauth_google");
  assertEquals(json.detalhe, undefined, "detalhe interno com stack não deve ser exposto no payload");
});

Deno.test("kT7NhMGV / B3: processarEnvioPush exige SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY", async () => {
  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({}),
  });

  const urlAntiga = Deno.env.get("SUPABASE_URL");
  const keyAntiga = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  try {
    Deno.env.delete("SUPABASE_URL");
    Deno.env.delete("SUPABASE_SERVICE_ROLE_KEY");

    await assertRejects(
      async () => {
        await processarEnvioPush(req, { supabaseUrl: "", serviceRoleKey: "key-ok" });
      },
      Error,
      "SUPABASE_URL é obrigatório",
    );

    await assertRejects(
      async () => {
        await processarEnvioPush(req, { supabaseUrl: "http://localhost:54321", serviceRoleKey: "" });
      },
      Error,
      "SUPABASE_SERVICE_ROLE_KEY é obrigatório",
    );
  } finally {
    if (urlAntiga !== undefined) Deno.env.set("SUPABASE_URL", urlAntiga);
    if (keyAntiga !== undefined) Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", keyAntiga);
  }
});

Deno.test("Contrato 0.2.30 (FmgMnRx4): FCM message.data inclui vinculo_id do aparelho correspondente", async () => {
  const sa = await gerarContaDeServicoTeste();
  const mensagensEnviadas: Array<{ token: string; data?: Record<string, string>; apns?: any }> = [];
  const urlsDispositivoChamadas: string[] = [];

  const mockFetch: typeof fetch = (input: string | URL | Request, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input.toString();

    if (url.includes("/token")) {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "mock_fcm_token", expires_in: 3600, token_type: "Bearer" }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "a3000000-0000-4000-8000-000000000099",
              usuario_id: "c3000000-0000-4000-8000-000000000001",
              tipo: "vaga",
              referencia_id: "d0000000-0000-4000-8000-000000000001",
              payload: {
                vaga_id: "d0000000-0000-4000-8000-000000000001",
              },
              tentativas: 0,
              estado_entrega: "pendente",
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      urlsDispositivoChamadas.push(url);
      const match = url.match(/[?&]select=([^&]+)/);
      const campos = match ? match[1].split(",") : [];
      const pede = (campo: string) => campos.includes(campo);

      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              ...(pede("id") ? { id: "disp-1" } : {}),
              ...(pede("token_fcm") ? { token_fcm: "fcm_token_iphone_1" } : {}),
              ...(pede("plataforma") ? { plataforma: "ios" } : {}),
              ...(pede("vinculo_id") ? { vinculo_id: "11111111-1111-4000-8000-000000000001" } : {}),
            },
            {
              ...(pede("id") ? { id: "disp-2" } : {}),
              ...(pede("token_fcm") ? { token_fcm: "fcm_token_ipad_2" } : {}),
              ...(pede("plataforma") ? { plataforma: "ios" } : {}),
              ...(pede("vinculo_id") ? { vinculo_id: "22222222-2222-4000-8000-000000000002" } : {}),
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send") && init?.body) {
      const parsed = JSON.parse(init.body as string);
      mensagensEnviadas.push({
        token: parsed.message.token,
        data: parsed.message.data,
        apns: parsed.message.apns,
      });
      return Promise.resolve(
        new Response(
          JSON.stringify({ name: `projects/frila-test/messages/msg-${mensagensEnviadas.length}` }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    return Promise.reject(new Error(`URL não tratada no mock: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
    body: JSON.stringify({ notificacao_id: "a3000000-0000-4000-8000-000000000099" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient(),
  });

  assertEquals(res.status, 200);
  const jsonCorpo = await res.json();
  assertEquals(jsonCorpo.relatorio[0].status, "enviada");

  assertEquals(urlsDispositivoChamadas.length, 1);
  const urlDisp = urlsDispositivoChamadas[0];
  const selectMatch = urlDisp.match(/[?&]select=([^&]+)/);
  assert(selectMatch !== null, "consulta a /rest/v1/dispositivo deve ter parâmetro select");
  const camposSelect = selectMatch[1].split(",");
  assert(
    camposSelect.includes("vinculo_id"),
    "consulta a /rest/v1/dispositivo deve exigir vinculo_id no select",
  );

  assertEquals(mensagensEnviadas.length, 2);
  assertEquals(mensagensEnviadas[0].token, "fcm_token_iphone_1");
  assertEquals(mensagensEnviadas[0].data?.vinculo_id, "11111111-1111-4000-8000-000000000001");
  assertEquals(mensagensEnviadas[0].data?.tipo, "vaga");
  assertEquals(mensagensEnviadas[0].data?.vaga_id, "d0000000-0000-4000-8000-000000000001");
  assertEquals(mensagensEnviadas[0].apns?.payload?.aps?.["mutable-content"], 1);
  assertEquals(mensagensEnviadas[0].apns?.payload?.aps?.sound, "default");
  assertEquals(mensagensEnviadas[0].apns?.payload?.aps?.badge, 1);

  assertEquals(mensagensEnviadas[1].token, "fcm_token_ipad_2");
  assertEquals(mensagensEnviadas[1].data?.vinculo_id, "22222222-2222-4000-8000-000000000002");
  assertEquals(mensagensEnviadas[1].data?.tipo, "vaga");
  assertEquals(mensagensEnviadas[1].data?.vaga_id, "d0000000-0000-4000-8000-000000000001");
  assertEquals(mensagensEnviadas[1].apns?.payload?.aps?.["mutable-content"], 1);
  assertEquals(mensagensEnviadas[1].apns?.payload?.aps?.sound, "default");
  assertEquals(mensagensEnviadas[1].apns?.payload?.aps?.badge, 1);
});

Deno.test("Cartão h6RoObK6: corpo enviado ao FCM traz apns.payload.aps['mutable-content'] === 1, sound/badge e vinculo_id intactos sem dados pessoais", async () => {
  const sa = await gerarContaDeServicoTeste();
  let corpoEnviado: any = null;

  const mockFetch: typeof fetch = (input: string | URL | Request, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input.toString();

    if (url.includes("/token")) {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "mock_fcm_token", expires_in: 3600, token_type: "Bearer" }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "a3000000-0000-4000-8000-000000000099",
              usuario_id: "c3000000-0000-4000-8000-000000000001",
              tipo: "vaga",
              referencia_id: "d0000000-0000-4000-8000-000000000001",
              payload: {
                vaga_id: "d0000000-0000-4000-8000-000000000001",
              },
              tentativas: 0,
              estado_entrega: "pendente",
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "disp-1",
              token_fcm: "fcm_token_iphone_1",
              plataforma: "ios",
              vinculo_id: "11111111-1111-4000-8000-000000000001",
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send") && init?.body) {
      corpoEnviado = JSON.parse(init.body as string);
      return Promise.resolve(
        new Response(
          JSON.stringify({ name: "projects/frila-test/messages/msg-mutable" }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    return Promise.reject(new Error(`URL não tratada no mock: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
    body: JSON.stringify({ notificacao_id: "a3000000-0000-4000-8000-000000000099" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient(),
  });

  assertEquals(res.status, 200);
  assert(corpoEnviado !== null, "mensagem FCM deve ter sido enviada");

  // 1. apns.payload.aps traz mutable-content: 1
  assertEquals(corpoEnviado.message.apns?.payload?.aps?.["mutable-content"], 1);

  // 2. sound e badge intactos
  assertEquals(corpoEnviado.message.apns?.payload?.aps?.sound, "default");
  assertEquals(corpoEnviado.message.apns?.payload?.aps?.badge, 1);

  // 3. data (incluindo vinculo_id) intactos
  assertEquals(corpoEnviado.message.data?.vinculo_id, "11111111-1111-4000-8000-000000000001");
  assertEquals(corpoEnviado.message.data?.tipo, "vaga");
  assertEquals(corpoEnviado.message.data?.vaga_id, "d0000000-0000-4000-8000-000000000001");

  // 0.2.62 (RN15): apns.payload traz vinculo_id para a Notification Service Extension
  assertEquals(corpoEnviado.message.apns?.payload?.vinculo_id, "11111111-1111-4000-8000-000000000001");

  // 4. Alerta com título e corpo no APNs para iOS, e nenhum dado pessoal novo no payload
  assertEquals(corpoEnviado.message.notification, undefined);
  assertEquals(corpoEnviado.message.apns?.payload?.aps?.alert?.title, "Nova vaga no Frila");
  const apsChaves = Object.keys(corpoEnviado.message.apns.payload.aps).sort();
  assertEquals(apsChaves, ["alert", "badge", "mutable-content", "sound"]);

  const dadosPessoaisProibidos = [
    "nome", "cpf", "rg", "telefone", "email", "endereco", "chave_pix",
    "usuario_id", "profissional_id", "senha", "token", "token_fcm",
  ];
  for (const dado of dadosPessoaisProibidos) {
    assertEquals(corpoEnviado.message.data[dado], undefined, `Dado pessoal '${dado}' não deve vazar em message.data`);
    assertEquals(corpoEnviado.message.apns.payload[dado], undefined, `Dado pessoal '${dado}' não deve vazar em apns.payload`);
    assertEquals(corpoEnviado.message.apns.payload.aps[dado], undefined, `Dado pessoal '${dado}' não deve vazar em apns.payload.aps`);
  }
});

Deno.test("Contrato 0.2.30: vinculo_id não entra em notificacao.payload e filtrarDataPayloadFcm não aceita vinculo_id do payload", () => {
  const payloadComVinculo = {
    vaga_id: "d0000000-0000-4000-8000-000000000001",
    vinculo_id: "33333333-3333-4000-8000-000000000003",
  };
  const filtrado = filtrarDataPayloadFcm("vaga", payloadComVinculo);
  assertEquals(filtrado.vaga_id, "d0000000-0000-4000-8000-000000000001");
  assertEquals((filtrado as Record<string, string>).vinculo_id, undefined);
});

Deno.test("0.2.62 (RN15): sendFcmMessage propaga vinculo_id no payload apns para interceptação por FrilaNotificationService", async () => {
  let requestEnviado: any = null;
  const mockFetch: typeof fetch = (_input: RequestInfo | URL, init?: RequestInit) => {
    requestEnviado = JSON.parse(init?.body as string);
    return Promise.resolve(new Response(JSON.stringify({ name: "projects/frila-test/messages/msg-vinculo" }), { status: 200 }));
  };

  const payload: FcmMessagePayload = {
    token: "token-teste-ios",
    title: "Vaga disponível",
    body: "Confira a nova vaga",
    plataforma: "ios",
    data: {
      tipo: "vaga",
      vinculo_id: "99999999-9999-4000-8000-999999999999",
    },
  };

  const resultado = await sendFcmMessage("frila-test", "mock-token", payload, { fetchFn: mockFetch });
  assertEquals(resultado.ok, true);
  assertEquals(requestEnviado.message.apns?.payload?.vinculo_id, "99999999-9999-4000-8000-999999999999");
  assertEquals(requestEnviado.message.apns?.payload?.aps?.["mutable-content"], 1);
  assertEquals(requestEnviado.message.data?.vinculo_id, "99999999-9999-4000-8000-999999999999");
});

// ── Auditoria de Privacidade (RN10, RN15, LGPD) ──────────────────────────────

Deno.test("RN15 / LGPD: nenhum título ou corpo vaza dados pessoais mesmo com variáveis interpoladas", () => {
  const todosOsTipos = [
    "vaga",
    "vagas_agrupadas",
    "confirmacao",
    "lembrete_24h",
    "lembrete_3h",
    "inicio_sem_checkin",
    "atraso_15min",
    "fim_sem_checkout",
    "vaga_vazia",
    "checkin",
    "checkin_manual_pendente",
    "cancelamento",
    "avaliacao_disponivel",
    "suspensao",
    "reativacao",
    "turno_nao_verificado",
    "lembrete_30min_fim_turno",
    "lembrete_fim_turno",
    "tipo_desconhecido_fallback",
  ];

  const variaveisCompletas: VariaveisDoTexto = {
    funcao: "bartender",
    estabelecimento: "Bar do Teste",
    regiao: "Plano Piloto",
    horario: "20:00",
    urgente: true,
    reaberta: true,
    reaberturaPorAtraso: true,
    falta: true,
    quantidade: 4,
  };

  const regexCpf = /\b\d{3}\.\d{3}\.\d{3}-\d{2}\b/;
  const regexTelefone = /(?:\+55|\(?\d{2}\)?\s*\d{4,5}-?\d{4})/;
  const regexLogradouroNumero = /\b(rua|avenida|quadra|conjunto|lote|bloco|nº|numero)\b/i;

  for (const tipo of todosOsTipos) {
    // 1. Teste com variáveis completas
    const { title: t1, body: b1 } = titulosECorposPorTipo(
      tipo,
      { urgente: true, reaberta: true, estabelecimento_id: "c0000000-0000-4000-8000-000000000001" },
      variaveisCompletas,
    );
    assert(t1.length > 0, `Título vazio para ${tipo}`);
    assert(b1.length > 0, `Corpo vazio para ${tipo}`);
    assert(!b1.includes("@"), `Corpo contém e-mail em ${tipo}: ${b1}`);
    assert(!t1.includes("@"), `Título contém e-mail em ${tipo}: ${t1}`);
    assert(!regexTelefone.test(b1), `Corpo contém telefone em ${tipo}: ${b1}`);
    assert(!regexTelefone.test(t1), `Título contém telefone em ${tipo}: ${t1}`);
    assert(!regexCpf.test(b1), `Corpo contém CPF em ${tipo}: ${b1}`);
    assert(!regexCpf.test(t1), `Título contém CPF em ${tipo}: ${t1}`);
    assert(!regexLogradouroNumero.test(b1), `Corpo contém logradouro com número em ${tipo}: ${b1}`);

    // 2. Teste no papel profissional (sem estabelecimento_id no payload)
    const { title: t2, body: b2 } = titulosECorposPorTipo(
      tipo,
      { destinatario: "profissional" },
      variaveisCompletas,
    );
    assert(!b2.includes("@"), `Corpo contém e-mail em ${tipo} (prof)`);
    assert(!regexTelefone.test(b2), `Corpo contém telefone em ${tipo} (prof)`);
    assert(!regexCpf.test(b2), `Corpo contém CPF em ${tipo} (prof)`);
  }
});

Deno.test("RN15 / LGPD: filtrarDataPayloadFcm remove estritamente quaisquer campos pessoais injetados", () => {
  const payloadComDadosPessoais = {
    // Campos válidos
    vaga_id: "d0000000-0000-4000-8000-000000000001",
    posicao_id: "e0000000-0000-4000-8000-000000000002",
    turno_id: "f0000000-0000-4000-8000-000000000003",
    estabelecimento_id: "c0000000-0000-4000-8000-000000000004",
    reaberta: false,
    // Dados pessoais / sensíveis (proibidos pela RN15 e LGPD)
    nome: "Maria Oliveira da Silva",
    cpf: "012.345.678-90",
    rg: "1.234.567 SSP/DF",
    telefone: "+5561988887777",
    email: "maria.silva@exemplo.com",
    endereco: "SCS Quadra 2 Bloco C Sala 101",
    chave_pix: "01234567890",
    usuario_id: "a0000000-0000-4000-8000-000000000099",
    profissional_id: "b0000000-0000-4000-8000-000000000099",
    token: "fcm_device_token_secreto_xyz",
    token_fcm: "fcm_device_token_secreto_xyz",
  };

  const filtrado = filtrarDataPayloadFcm("lembrete_24h", payloadComDadosPessoais);

  // Apenas as chaves permitidas devem estar presentes
  const chavesPermitidas = new Set([
    "tipo",
    "vaga_id",
    "posicao_id",
    "turno_id",
    "estabelecimento_id",
    "reaberta",
  ]);

  for (const chave of Object.keys(filtrado)) {
    assert(
      chavesPermitidas.has(chave),
      `Chave não autorizada '${chave}' vazou no data payload do FCM (RN15)`,
    );
  }

  // Verificações negativas explícitas de dados pessoais
  assertEquals((filtrado as Record<string, string>).nome, undefined);
  assertEquals((filtrado as Record<string, string>).cpf, undefined);
  assertEquals((filtrado as Record<string, string>).rg, undefined);
  assertEquals((filtrado as Record<string, string>).telefone, undefined);
  assertEquals((filtrado as Record<string, string>).email, undefined);
  assertEquals((filtrado as Record<string, string>).endereco, undefined);
  assertEquals((filtrado as Record<string, string>).chave_pix, undefined);
  assertEquals((filtrado as Record<string, string>).usuario_id, undefined);
  assertEquals((filtrado as Record<string, string>).profissional_id, undefined);
  assertEquals((filtrado as Record<string, string>).token, undefined);
  assertEquals((filtrado as Record<string, string>).token_fcm, undefined);
});

Deno.test("enviar-push: clamp de limite protege a consulta de pendentes contra valores abusivos ou negativos", async () => {
  const sa = await gerarContaDeServicoTeste();
  let urlChamada = "";

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    urlChamada = input.toString();
    return Promise.resolve(
      new Response(JSON.stringify([]), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      }),
    );
  };

  // Caso 1: Valores acima do teto máximo são limitados a 200
  const reqMax = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ limite: 99999 }),
  });

  const resMax = await processarEnvioPush(reqMax, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
    agendadorSecret: SEGREDO_TESTE,
  });
  assertEquals(resMax.status, 200);
  assert(urlChamada.includes("limit=200"), `URL deveria conter limit=200, mas foi: ${urlChamada}`);

  // Caso 2: Valores negativos são limitados ao piso mínimo de 1
  const reqMin = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": SEGREDO_TESTE,
    },
    body: JSON.stringify({ limite: -50 }),
  });

  const resMin = await processarEnvioPush(reqMin, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
    agendadorSecret: SEGREDO_TESTE,
  });
  assertEquals(resMin.status, 200);
  assert(urlChamada.includes("limit=1"), `URL deveria conter limit=1, mas foi: ${urlChamada}`);
});

Deno.test("enviar-push: falha ao autenticar no Google OAuth loga mensagem tipada e não objeto bruto no console.error", async () => {
    reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();

  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "b1000000-0000-4000-8000-000000000001",
              usuario_id: "u1000000-0000-4000-8000-000000000001",
              tipo: "confirmacao_vaga",
              referencia_id: "r1000000-0000-4000-8000-000000000001",
              payload: {},
              tentativas: 0,
              estado_entrega: "pendente",
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/rest/v1/dispositivo")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            { id: "a1000000-0000-4000-8000-000000000001", token_fcm: "tok_fcm_teste", plataforma: "ios" },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    // Falha simulada no OAuth (o token só é buscado agora, com aparelho capaz no lote)
    return Promise.reject(new TypeError("rede indisponivel"));
  };

  const logs: unknown[] = [];
  const originalConsoleError = console.error;
  console.error = (...args: unknown[]) => {
    logs.push(args);
  };

  try {
    const req = new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-agendador-secret": SEGREDO_TESTE,
      },
      body: JSON.stringify({ notificacao_id: "b1000000-0000-4000-8000-000000000001" }),
    });

    const res = await processarEnvioPush(req, {
      serviceAccount: sa,
      fetchFn: mockFetch,
      sqlClient: criarMockSqlClient(),
      agendadorSecret: SEGREDO_TESTE,
    });
    assertEquals(res.status, 500);

    assertEquals(logs.length, 1);
    const [prefixo, errArg] = logs[0] as [string, unknown];
    assertEquals(prefixo, "Erro ao autenticar no Google OAuth:");
    assertEquals(typeof errArg, "string");
    assertEquals(errArg, "TypeError: rede indisponivel");
  } finally {
    console.error = originalConsoleError;
  }
});

// ── Lacuna 8: Resiliência a chave privada corrompida (PEM inválido) ───────────

Deno.test("enviar-push: private_key com PEM corrompido (caracteres invalidos) resulta em 500 estruturado falha_oauth_google", async () => {
    reiniciarCacheDeToken();
  const saInvalida = {
    project_id: "frila-test",
    client_email: "test@frila-test.iam.gserviceaccount.com",
    private_key: "-----BEGIN PRIVATE KEY-----\nCARACTERES_INVALIDOS_NAO_BASE64!@#$%\n-----END PRIVATE KEY-----",
  };

  const logs: unknown[] = [];
  const originalConsoleError = console.error;
  console.error = (...args: unknown[]) => {
    logs.push(args);
  };

  try {
    const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
      const url = input.toString();
      if (url.includes("/rest/v1/notificacao")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              {
                id: "b1000000-0000-4000-8000-000000000001",
                usuario_id: "u1000000-0000-4000-8000-000000000001",
                tipo: "confirmacao_vaga",
                referencia_id: "r1000000-0000-4000-8000-000000000001",
                payload: {},
                tentativas: 0,
                estado_entrega: "pendente",
              },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }
      if (url.includes("/rest/v1/dispositivo")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              { id: "a1000000-0000-4000-8000-000000000001", token_fcm: "tok_fcm_teste", plataforma: "ios" },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }
      return Promise.resolve(new Response("Not Found", { status: 404 }));
    };

    const req = new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-agendador-secret": SEGREDO_TESTE,
      },
      body: JSON.stringify({ notificacao_id: "b1000000-0000-4000-8000-000000000001" }),
    });

    const res = await processarEnvioPush(req, {
      serviceAccount: saInvalida,
      fetchFn: mockFetch,
      sqlClient: criarMockSqlClient(),
      agendadorSecret: SEGREDO_TESTE,
    });

    assertEquals(res.status, 500);
    const json = await res.json();
    assertEquals(json.ok, false);
    assertEquals(json.erro, "falha_oauth_google");

    // RN15: Prova que console.error loga estritamente mensagem tipada e não vaza a chave privada
    assertEquals(logs.length, 1);
    const [prefixo, errArg] = logs[0] as [string, unknown];
    assertEquals(prefixo, "Erro ao autenticar no Google OAuth:");
    assertEquals(typeof errArg, "string");
    assert((errArg as string).includes("Failed to decode base64") || (errArg as string).includes("InvalidCharacterError"));
    assert(!JSON.stringify(logs).includes(saInvalida.private_key));
    assert(!JSON.stringify(logs).includes("CARACTERES_INVALIDOS_NAO_BASE64"));
  } finally {
    console.error = originalConsoleError;
  }
});

Deno.test("enviar-push: private_key com PEM contendo bytes invalidos de chave PKCS8 resulta em 500 falha_oauth_google", async () => {
    reiniciarCacheDeToken();
  const saPkcs8Invalido = {
    project_id: "frila-test",
    client_email: "test@frila-test.iam.gserviceaccount.com",
    private_key: "-----BEGIN PRIVATE KEY-----\nSGVsbG8gV29ybGQh\n-----END PRIVATE KEY-----",
  };

  const logs: unknown[] = [];
  const originalConsoleError = console.error;
  console.error = (...args: unknown[]) => {
    logs.push(args);
  };

  try {
    const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
      const url = input.toString();
      if (url.includes("/rest/v1/notificacao")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              {
                id: "b1000000-0000-4000-8000-000000000001",
                usuario_id: "u1000000-0000-4000-8000-000000000001",
                tipo: "confirmacao_vaga",
                referencia_id: "r1000000-0000-4000-8000-000000000001",
                payload: {},
                tentativas: 0,
                estado_entrega: "pendente",
              },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }
      if (url.includes("/rest/v1/dispositivo")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              { id: "a1000000-0000-4000-8000-000000000001", token_fcm: "tok_fcm_teste", plataforma: "ios" },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }
      return Promise.resolve(new Response("Not Found", { status: 404 }));
    };

    const req = new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-agendador-secret": SEGREDO_TESTE,
      },
      body: JSON.stringify({ notificacao_id: "b1000000-0000-4000-8000-000000000001" }),
    });

    const res = await processarEnvioPush(req, {
      serviceAccount: saPkcs8Invalido,
      fetchFn: mockFetch,
      sqlClient: criarMockSqlClient(),
      agendadorSecret: SEGREDO_TESTE,
    });

    assertEquals(res.status, 500);
    const json = await res.json();
    assertEquals(json.ok, false);
    assertEquals(json.erro, "falha_oauth_google");

    // RN15: Prova que console.error loga estritamente mensagem tipada e não vaza a chave privada
    assertEquals(logs.length, 1);
    const [prefixo, errArg] = logs[0] as [string, unknown];
    assertEquals(prefixo, "Erro ao autenticar no Google OAuth:");
    assertEquals(typeof errArg, "string");
    assert(!JSON.stringify(logs).includes(saPkcs8Invalido.private_key));
    assert(!JSON.stringify(logs).includes("SGVsbG8gV29ybGQh"));
  } finally {
    console.error = originalConsoleError;
  }
});

Deno.test("sendFcmMessage: classificacao estrita de erros transitorios (429, 500-599, UNAVAILABLE, INTERNAL, rede) e permanentes (UNREGISTERED, 404, 410, 4xx)", async () => {
  const sa = await gerarContaDeServicoTeste();

  const casos = [
    // 1. 500 com corpo vazio/{} -> transitório (mata > 500 e >= 501)
    {
      nome: "500 Internal Error puro -> transitório",
      resposta: () => Promise.resolve(new Response("{}", { status: 500 })),
      esperado: { ok: false, status: 500, transient: true, unregistered: false },
    },
    // 2. 499 com corpo {} -> não transitório e não desregistrado
    {
      nome: "499 Client Closed Request -> definitivo e não desregistrado",
      resposta: () => Promise.resolve(new Response("{}", { status: 499 })),
      esperado: { ok: false, status: 499, transient: false, unregistered: false },
    },
    // 3. 599 -> transitório (mata teto < 599)
    {
      nome: "599 Network Connect Timeout Error -> transitório",
      resposta: () => Promise.resolve(new Response("{}", { status: 599 })),
      esperado: { ok: false, status: 599, transient: true, unregistered: false },
    },
    // 4. 401 e 430 -> não transitório (mata status >= 429)
    {
      nome: "401 Unauthorized -> não transitório",
      resposta: () => Promise.resolve(new Response("{}", { status: 401 })),
      esperado: { ok: false, status: 401, transient: false, unregistered: false },
    },
    {
      nome: "430 Custom 4xx -> não transitório",
      resposta: () => Promise.resolve(new Response("{}", { status: 430 })),
      esperado: { ok: false, status: 430, transient: false, unregistered: false },
    },
    // 5. 400 com UNAVAILABLE e INTERNAL em status (isolam os dois ramos de errCode)
    {
      nome: "400 com status UNAVAILABLE -> transitório",
      resposta: () => Promise.resolve(new Response(JSON.stringify({ error: { status: "UNAVAILABLE" } }), { status: 400 })),
      esperado: { ok: false, status: 400, transient: true, unregistered: false },
    },
    {
      nome: "400 com status INTERNAL -> transitório",
      resposta: () => Promise.resolve(new Response(JSON.stringify({ error: { status: "INTERNAL" } }), { status: 400 })),
      esperado: { ok: false, status: 400, transient: true, unregistered: false },
    },
    // 6. 503 com corpo texto puro sem JSON
    {
      nome: "503 Service Unavailable puro texto -> transitório",
      resposta: () => Promise.resolve(new Response("Service Unavailable", { status: 503 })),
      esperado: { ok: false, status: 503, transient: true, unregistered: false },
    },
    // 7. 429 Too Many Requests
    {
      nome: "429 Too Many Requests -> transitório",
      resposta: () => Promise.resolve(new Response(JSON.stringify({ error: { message: "Quota exceeded" } }), { status: 429 })),
      esperado: { ok: false, status: 429, transient: true, unregistered: false },
    },
    // 8. 404 FCM com UNREGISTERED x 404 genérico (projeto/URL errada) x 410 Gone
    {
      nome: "404 FCM com errorCode UNREGISTERED nos details -> desregistrado e definitivo",
      resposta: () => Promise.resolve(new Response(JSON.stringify({
        error: {
          code: 404,
          message: "Requested entity was not found.",
          status: "NOT_FOUND",
          details: [{ "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", errorCode: "UNREGISTERED" }],
        },
      }), { status: 404 })),
      esperado: { ok: false, status: 404, transient: false, unregistered: true },
    },
    {
      nome: "404 generico de configuracao (NOT_FOUND sem UNREGISTERED) -> definitivo e NAO desregistrado",
      resposta: () => Promise.resolve(new Response(JSON.stringify({
        error: {
          code: 404,
          message: "Project not found or path not found.",
          status: "NOT_FOUND",
        },
      }), { status: 404 })),
      esperado: { ok: false, status: 404, transient: false, unregistered: false },
    },
    {
      nome: "410 Gone -> desregistrado e definitivo",
      resposta: () => Promise.resolve(new Response(JSON.stringify({ error: { message: "Token expired" } }), { status: 410 })),
      esperado: { ok: false, status: 410, transient: false, unregistered: true },
    },
    // 9. 400 com UNREGISTERED em details[0].errorCode
    {
      nome: "400 com errorCode UNREGISTERED -> desregistrado e definitivo",
      resposta: () => Promise.resolve(new Response(JSON.stringify({ error: { details: [{ errorCode: "UNREGISTERED" }] } }), { status: 400 })),
      esperado: { ok: false, status: 400, transient: false, unregistered: true },
    },
    // 10. 400 comum
    {
      nome: "400 Bad Request comum -> erro permanente",
      resposta: () => Promise.resolve(new Response(JSON.stringify({ error: { message: "Invalid payload" } }), { status: 400 })),
      esperado: { ok: false, status: 400, transient: false, unregistered: false },
    },
    // 11. Exceção de rede
    {
      nome: "Exceção de rede (DNS/conexão falhou) -> status 0 e transitório",
      resposta: () => Promise.reject(new TypeError("Failed to fetch")),
      esperado: { ok: false, status: 0, transient: true, unregistered: undefined },
    },
  ];

  for (const c of casos) {
    const res = await sendFcmMessage(
      sa.project_id,
      "mock-access-token",
      {
        token: "fcm_token_teste",
        title: "Teste",
        body: "Corpo de teste",
      },
      {
        apiUrl: "http://mock-fcm/messages:send",
        fetchFn: c.resposta as unknown as typeof fetch,
      },
    );

    assertEquals(res.ok, c.esperado.ok, `[${c.nome}] ok incompatível`);
    assertEquals(res.status, c.esperado.status, `[${c.nome}] status incompatível`);
    assertEquals(res.transient, c.esperado.transient, `[${c.nome}] transient incompatível`);
    if (c.esperado.unregistered !== undefined) {
      assertEquals(res.unregistered, c.esperado.unregistered, `[${c.nome}] unregistered incompatível`);
    }
  }
});

Deno.test(
  "Edge Function: 404 genérico do FCM (projeto inexistente ou URL errada sem UNREGISTERED) NÃO remove token do banco",
  async () => {
    const sa = await gerarContaDeServicoTeste();
    const tokensRemovidos: string[] = [];
    const chamadasFalha: GravarFalhaPushParams[] = [];

    const sqlClient: SqlClient = {
      notificacaoExpirada: () => Promise.resolve(false),
      gravarFalhaPush: (p) => {
        chamadasFalha.push(p);
        return Promise.resolve();
      },
      gravarAceitePush: () => Promise.resolve(),
      removerTokenFcm: (token) => {
        tokensRemovidos.push(token);
        return Promise.resolve(1);
      },
    };

    const mockFetch = (url: string | URL | Request) => {
      const urlStr = typeof url === "string" ? url : "url" in url ? url.url : url.toString();

      if (urlStr.includes("oauth") || urlStr.includes("/token")) {
        return Promise.resolve(
          new Response(JSON.stringify({ access_token: "mock-token" }), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          }),
        );
      }

      if (urlStr.includes("notificacao")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              {
                id: "a2000000-0000-4000-8000-000000000003",
                usuario_id: "u3",
                tipo: "vaga",
                titulo: "Nova vaga",
                corpo: "Vaga disponível",
                payload: {},
                vaga_id: "v1",
                turno_id: null,
                tentativas: 0,
                estado_entrega: "pendente",
                proxima_tentativa_em: null,
              },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      if (urlStr.includes("dispositivo")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              { id: "d3", token_fcm: "fcm_token_valido_projeto_errado", plataforma: "ios" },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      if (urlStr.includes("/messages:send")) {
        // Simula resposta 404 de erro de projeto/URL (NOT_FOUND genérico sem details de Unregistered)
        return Promise.resolve(
          new Response(
            JSON.stringify({
              error: {
                code: 404,
                message: "Project not found or path not found.",
                status: "NOT_FOUND",
              },
            }),
            { status: 404, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      return Promise.reject(new Error(`URL não tratada: ${urlStr}`));
    };

    const req = new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-agendador-secret": SEGREDO_TESTE,
      },
      body: JSON.stringify({ notificacao_id: "a2000000-0000-4000-8000-000000000003" }),
    });

    const errosConsole: string[] = [];
    const consoleErrorOriginal = console.error;
    console.error = (...args: unknown[]) => {
      errosConsole.push(args.map(String).join(" "));
      consoleErrorOriginal(...args);
    };

    try {
      const res = await processarEnvioPush(req, {
        serviceAccount: sa,
        fetchFn: mockFetch,
        fcmApiUrl: "http://mock-fcm/messages:send",
        sqlClient,
      });

      assertEquals(res.status, 200);
      const data = await res.json();
      assertEquals(data.relatorio[0].status, "falhou");
      assert(data.relatorio[0].detalhe !== "UNREGISTERED", "não deve relatar UNREGISTERED");

      // PROVA CRÍTICA: o token NUNCA deve ser removido do banco por 404 genérico de configuração
      assertEquals(tokensRemovidos.length, 0, "token FCM NÃO deve ser removido por 404 genérico sem UNREGISTERED");
      assertEquals(chamadasFalha.length, 1);
      assert(chamadasFalha[0]?.motivo !== "UNREGISTERED");
      assert(
        errosConsole.some((msg) => msg.includes("[ALERTA_CONFIG_FCM]")),
        "deve emitir alerta explicito [ALERTA_CONFIG_FCM] no console.error",
      );
    } finally {
      console.error = consoleErrorOriginal;
    }
  },
);

Deno.test(
  "processarEnvioPush: TESTE NEGATIVO - não emite [ALERTA_CONFIG_FCM] quando erro não for NOT_FOUND estrito (ex: HTML 404 sem status NOT_FOUND)",
  async () => {
    const sa = await gerarContaDeServicoTeste();
    const tokensRemovidos: string[] = [];
    const chamadasFalha: GravarFalhaPushParams[] = [];

    const sqlClient: SqlClient = {
      notificacaoExpirada: () => Promise.resolve(false),
      gravarFalhaPush: (p) => {
        chamadasFalha.push(p);
        return Promise.resolve();
      },
      gravarAceitePush: () => Promise.resolve(),
      removerTokenFcm: (token) => {
        tokensRemovidos.push(token);
        return Promise.resolve(1);
      },
    };

    const mockFetch = (url: string | URL | Request) => {
      const urlStr = typeof url === "string" ? url : "url" in url ? url.url : url.toString();

      if (urlStr.includes("oauth") || urlStr.includes("/token")) {
        return Promise.resolve(
          new Response(JSON.stringify({ access_token: "mock-token" }), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          }),
        );
      }

      if (urlStr.includes("notificacao")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              {
                id: "a2000000-0000-4000-8000-000000000004",
                usuario_id: "u4",
                tipo: "vaga",
                titulo: "Nova vaga",
                corpo: "Vaga disponível",
                payload: {},
                vaga_id: "v1",
                turno_id: null,
                tentativas: 0,
                estado_entrega: "pendente",
                proxima_tentativa_em: null,
              },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      if (urlStr.includes("dispositivo")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              { id: "d4", token_fcm: "fcm_token_valido", plataforma: "ios" },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      if (urlStr.includes("/messages:send")) {
        // Responde 404 genérico em HTML sem status NOT_FOUND
        return Promise.resolve(
          new Response(
            "<html><body>404 Not Found</body></html>",
            { status: 404, headers: { "Content-Type": "text/html" } },
          ),
        );
      }

      return Promise.reject(new Error(`URL não tratada: ${urlStr}`));
    };

    const req = new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-agendador-secret": SEGREDO_TESTE,
      },
      body: JSON.stringify({ notificacao_id: "a2000000-0000-4000-8000-000000000004" }),
    });

    const errosConsole: string[] = [];
    const consoleErrorOriginal = console.error;
    console.error = (...args: unknown[]) => {
      errosConsole.push(args.map(String).join(" "));
      consoleErrorOriginal(...args);
    };

    try {
      const res = await processarEnvioPush(req, {
        serviceAccount: sa,
        fetchFn: mockFetch,
        fcmApiUrl: "http://mock-fcm/messages:send",
        sqlClient,
      });

      assertEquals(res.status, 200);
      const data = await res.json();
      assertEquals(data.relatorio[0].status, "falhou");

      // PROVA NEGATIVA: NÃO deve emitir [ALERTA_CONFIG_FCM] quando não for NOT_FOUND estrito
      assert(
        !errosConsole.some((msg) => msg.includes("[ALERTA_CONFIG_FCM]")),
        "NÃO deve emitir alerta [ALERTA_CONFIG_FCM] quando o erro não for NOT_FOUND estrito",
      );
      assertEquals(tokensRemovidos.length, 0);
    } finally {
      console.error = consoleErrorOriginal;
    }
  },
);

Deno.test(
  "OAuth Google: getAccessToken e processarEnvioPush nao vazam corpo nem descricao de erro nos logs e mensagens de erro",
  async () => {
    reiniciarCacheDeToken();
    const sa = await gerarContaDeServicoTeste();
    const MARCADOR_SEGREDO = "SEGREDO-DE-TESTE-OAUTH-TOKEN-12345";
    const MARCADOR_HTML = "SEGREDO-HTML-PROXY-ERROR-67890";

    // 1. Teste direto de getAccessToken com JSON contendo error_description sensível
    const mockFetchJsonErro: typeof fetch = () => {
      return Promise.resolve(
        new Response(
          JSON.stringify({
            error: "invalid_grant",
            error_description: MARCADOR_SEGREDO,
          }),
          { status: 400, headers: { "Content-Type": "application/json" } },
        ),
      );
    };

    let erroLancado: Error | null = null;
    try {
      await getAccessToken(sa, mockFetchJsonErro);
    } catch (e) {
      erroLancado = e as Error;
    }

    assert(erroLancado !== null, "getAccessToken deveria ter lançado erro para status 400");
    assertEquals(
      erroLancado.message,
      "Falha ao obter token OAuth do Google (400): invalid_grant",
      "Mensagem deve conter apenas o status e o código curto do erro",
    );
    assert(
      !erroLancado.message.includes(MARCADOR_SEGREDO),
      "A mensagem de erro NÃO deve conter dados do corpo da resposta OAuth",
    );
    assert(
      !erroLancado.message.includes("error_description"),
      "A mensagem de erro NÃO deve conter o campo error_description",
    );

    // 2. Teste direto de getAccessToken com HTML/texto não-JSON
    const mockFetchHtmlErro: typeof fetch = () => {
      return Promise.resolve(
        new Response(
          `<html><body>${MARCADOR_HTML}</body></html>`,
          { status: 502, headers: { "Content-Type": "text/html" } },
        ),
      );
    };

    let erroHtmlLancado: Error | null = null;
    try {
      await getAccessToken(sa, mockFetchHtmlErro);
    } catch (e) {
      erroHtmlLancado = e as Error;
    }

    assert(erroHtmlLancado !== null, "getAccessToken deveria ter lançado erro para status 502");
    assertEquals(
      erroHtmlLancado.message,
      "Falha ao obter token OAuth do Google (502)",
      "Mensagem não deve anexar corpo quando não for JSON com campo error",
    );
    assert(
      !erroHtmlLancado.message.includes(MARCADOR_HTML),
      "A mensagem de erro NÃO deve conter HTML ou texto sensível",
    );

    // 3. Teste em processarEnvioPush verificando que console.error não vaza o segredo
    const mockFetchPush: typeof fetch = (input: RequestInfo | URL) => {
      const urlStr = input.toString();
      if (urlStr.includes("notificacao")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              {
                id: "a3000000-0000-4000-8000-000000000001",
                usuario_id: "u1",
                tipo: "vaga",
                titulo: "Nova vaga",
                corpo: "Vaga disponível",
                payload: {},
                vaga_id: "v1",
                turno_id: null,
                tentativas: 0,
                estado_entrega: "pendente",
                proxima_tentativa_em: null,
              },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      if (urlStr.includes("/rest/v1/dispositivo")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              { id: "a1000000-0000-4000-8000-000000000001", token_fcm: "tok_fcm_teste", plataforma: "ios" },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      if (urlStr === "http://mock-oauth/token") {
        return Promise.resolve(
          new Response(
            JSON.stringify({
              error: "invalid_grant",
              error_description: MARCADOR_SEGREDO,
            }),
            { status: 400, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      return Promise.reject(new Error(`URL não tratada: ${urlStr}`));
    };

    const req = new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-agendador-secret": SEGREDO_TESTE,
      },
      body: JSON.stringify({ notificacao_id: "a3000000-0000-4000-8000-000000000001" }),
    });

    const logsConsoleError: string[] = [];
    const consoleErrorOriginal = console.error;
    console.error = (...args: unknown[]) => {
      logsConsoleError.push(args.map(String).join(" "));
      consoleErrorOriginal(...args);
    };

    try {
      const res = await processarEnvioPush(req, {
        serviceAccount: sa,
        fetchFn: mockFetchPush,
        sqlClient: criarMockSqlClient(),
      });

      assertEquals(res.status, 500);
      const data = await res.json();
      assertEquals(data.ok, false);
      assertEquals(data.erro, "falha_oauth_google");

      const logOAuth = logsConsoleError.find((msg) =>
        msg.includes("Erro ao autenticar no Google OAuth:"),
      );
      assert(logOAuth !== undefined, "Deveria ter registrado log de erro ao autenticar no Google OAuth");

      assert(
        !logsConsoleError.some((msg) => msg.includes(MARCADOR_SEGREDO)),
        `Nenhum log do console.error pode conter o marcador ${MARCADOR_SEGREDO}`,
      );
      assert(
        !logsConsoleError.some((msg) => msg.includes("error_description")),
        "Nenhum log do console.error pode conter o campo error_description",
      );
    } finally {
      console.error = consoleErrorOriginal;
    }
  },
);

Deno.test(
  "processarEnvioPush: PROVA DE CONCORRÊNCIA - duas execuções em lote simultâneas NÃO devem enviar push duplicado ao FCM para a mesma notificação",
  async () => {
    const sa = await gerarContaDeServicoTeste();
    const fcmEnviados: string[] = [];

    // Fila simulada em memória com comportamento atômico de SKIP LOCKED
    const fila = [
      {
        id: "a1000000-0000-4000-8000-000000000001",
        usuario_id: "u1",
        tipo: "vaga",
        titulo: "Vaga Urgente",
        corpo: "Vaga disponível agora",
        payload: {},
        referencia_id: "v1",
        tentativas: 0,
        estado_entrega: "pendente",
        proxima_tentativa_em: null,
      },
    ];

    let reivindicado = false;
    const sqlClient: SqlClient = {
      notificacaoExpirada: () => Promise.resolve(false),
      gravarFalhaPush: () => Promise.resolve(),
      gravarAceitePush: () => Promise.resolve(),
      removerTokenFcm: () => Promise.resolve(0),
      reivindicarLotePendentes: () => {
        if (!reivindicado) {
          reivindicado = true;
          return Promise.resolve(fila);
        }
        return Promise.resolve([]);
      },
    };

    const mockFetch = (url: string | URL | Request) => {
      const urlStr = typeof url === "string" ? url : "url" in url ? url.url : url.toString();

      if (urlStr.includes("oauth") || urlStr.includes("/token")) {
        return Promise.resolve(
          new Response(JSON.stringify({ access_token: "mock-token" }), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          }),
        );
      }

      if (urlStr.includes("dispositivo")) {
        return Promise.resolve(
          new Response(
            JSON.stringify([
              { id: "d1", token_fcm: "fcm_token_1", plataforma: "ios" },
            ]),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      if (urlStr.includes("/messages:send")) {
        fcmEnviados.push("a1000000-0000-4000-8000-000000000001");
        return Promise.resolve(
          new Response(
            JSON.stringify({ name: "projects/frila/messages/msg_1" }),
            { status: 200, headers: { "Content-Type": "application/json" } },
          ),
        );
      }

      return Promise.reject(new Error(`URL não tratada: ${urlStr}`));
    };

    const criarReq = () =>
      new Request("http://localhost/functions/v1/enviar-push", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-agendador-secret": SEGREDO_TESTE,
        },
        body: JSON.stringify({}), // lote sem notificacao_id
      });

    // Dispara 2 execuções em paralelo simulando duas chamadas simultâneas do agendador/cron
    const [res1, res2] = await Promise.all([
      processarEnvioPush(criarReq(), {
        serviceAccount: sa,
        fetchFn: mockFetch,
        fcmApiUrl: "http://mock-fcm/messages:send",
        sqlClient,
      }),
      processarEnvioPush(criarReq(), {
        serviceAccount: sa,
        fetchFn: mockFetch,
        fcmApiUrl: "http://mock-fcm/messages:send",
        sqlClient,
      }),
    ]);

    assertEquals(res1.status, 200);
    assertEquals(res2.status, 200);

    // INVARIANTE: O FCM deve receber EXATAMENTE 1 envio para a notificação, e NUNCA 2
    assertEquals(
      fcmEnviados.length,
      1,
      `VULNERABILIDADE: Push duplicado enviado ao FCM (${fcmEnviados.length} envios) por varredura concorrente em lote`,
    );
  },
);

Deno.test(
  "sendFcmMessage: nao vaza corpo nem texto cru da resposta do FCM quando o erro nao contiver codigo estruturado",
  async () => {
    const sa = await gerarContaDeServicoTeste();
    const MARCADOR_SENTINELA = "SENTINELA-SECRETO-CORPO-FCM-998877";

    const mockFetchHtml: typeof fetch = () => {
      return Promise.resolve(
        new Response(
          `<html><body>${MARCADOR_SENTINELA}</body></html>`,
          { status: 502, headers: { "Content-Type": "text/html" } },
        ),
      );
    };

    const res = await sendFcmMessage(
      sa.project_id,
      "mock-access-token",
      {
        token: "fcm_token_teste",
        title: "Teste",
        body: "Corpo de teste",
      },
      {
        apiUrl: "http://mock-fcm/messages:send",
        fetchFn: mockFetchHtml,
      },
    );

    assertEquals(res.ok, false);
    assertEquals(res.status, 502);
    assertEquals(res.error, "HTTP 502", "Mensagem de erro deve registrar apenas status HTTP sem corpo cru");
    assert(
      !res.error?.includes(MARCADOR_SENTINELA),
      "O campo error do FCM NÃO deve vazar o corpo da resposta",
    );
  },
);

// ── Android data-only e RN15: isolamento em aparelho compartilhado ───────────

Deno.test("RN15 / Android data-only: aparelho Android recebe titulo e corpo em data, sem notification na raiz e sem channel_id", async () => {
  const sa = await gerarContaDeServicoTeste();
  // deno-lint-ignore no-explicit-any
  let corpoEnviado: any = null;

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();

    if (url.includes("/token")) {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "b4000000-0000-4000-8000-000000000099",
              usuario_id: "c4000000-0000-4000-8000-000000000001",
              tipo: "vaga",
              referencia_id: "d4000000-0000-4000-8000-000000000001",
              payload: {
                vaga_id: "d4000000-0000-4000-8000-000000000001",
              },
              tentativas: 0,
              estado_entrega: "pendente",
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "disp-android-1",
              token_fcm: "fcm_token_pixel_android_12345",
              plataforma: "android",
              vinculo_id: "44444444-4444-4000-8000-000000000001",
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    if (url.includes("/messages:send") && init?.body) {
      corpoEnviado = JSON.parse(init.body as string);
      return Promise.resolve(
        new Response(
          JSON.stringify({ name: "projects/frila-test/messages/msg-android-data-only" }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }

    return Promise.reject(new Error(`URL não tratada no mock: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
    body: JSON.stringify({ notificacao_id: "b4000000-0000-4000-8000-000000000099" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient(),
  });

  assertEquals(res.status, 200);
  assert(corpoEnviado !== null, "mensagem FCM deve ter sido enviada");

  // 1. Sem bloco notification na raiz da mensagem FCM (RN15: obriga execução do onMessageReceived no Android)
  assertEquals(corpoEnviado.message.notification, undefined);

  // 2. android não contém notification nem channel_id, apenas prioridade e ttl
  assertEquals(corpoEnviado.message.android, {
    priority: "high",
    ttl: "86400s",
  });
  assertEquals(corpoEnviado.message.android.notification, undefined);

  // 3. data contém titulo e corpo para que o app Android construa a notificação após validar vinculo_id
  assertEquals(corpoEnviado.message.data?.titulo, "Nova vaga no Frila");
  assert(typeof corpoEnviado.message.data?.corpo === "string" && corpoEnviado.message.data.corpo.length > 0);
  assertEquals(corpoEnviado.message.data?.vinculo_id, "44444444-4444-4000-8000-000000000001");
  assertEquals(corpoEnviado.message.data?.tipo, "vaga");
  assertEquals(corpoEnviado.message.data?.vaga_id, "d4000000-0000-4000-8000-000000000001");

  // 4. RN15: nenhum dado pessoal no payload data
  const dadosPessoaisProibidos = [
    "nome", "cpf", "rg", "telefone", "email", "endereco", "chave_pix",
    "usuario_id", "profissional_id", "senha", "token", "token_fcm",
  ];
  for (const campo of dadosPessoaisProibidos) {
    assert(
      !(campo in corpoEnviado.message.data),
      `Campo sensível proibido '${campo}' encontrado no data payload do FCM`,
    );
  }
});

Deno.test("B-054: aparelho web recebe só data (tipo e ids), sem título nem corpo no corpo enviado ao FCM", async () => {
  const sa = await gerarContaDeServicoTeste();
  // deno-lint-ignore no-explicit-any
  let corpoEnviado: any = null;

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url.includes("/token")) {
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "b5400000-0000-4000-8000-000000000001",
              usuario_id: "c5400000-0000-4000-8000-000000000001",
              tipo: "vaga",
              referencia_id: "d5400000-0000-4000-8000-000000000001",
              payload: {
                vaga_id: "d5400000-0000-4000-8000-000000000001",
                funcao: "garcom",
                regiao: "Asa Sul",
              },
              tentativas: 0,
              estado_entrega: "pendente",
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "disp-web-1",
              token_fcm: "fcm_token_navegador_web_12345",
              plataforma: "web",
              vinculo_id: "54545454-5454-4000-8000-000000000001",
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/messages:send") && init?.body) {
      corpoEnviado = JSON.parse(init.body as string);
      return Promise.resolve(
        new Response(
          JSON.stringify({ name: "projects/frila-test/messages/msg-web-so-data" }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    return Promise.reject(new Error(`URL não tratada no mock: ${url}`));
  };

  const req = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
    body: JSON.stringify({ notificacao_id: "b5400000-0000-4000-8000-000000000001" }),
  });

  const res = await processarEnvioPush(req, {
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient(),
  });

  assertEquals(res.status, 200);
  assert(corpoEnviado !== null, "mensagem FCM deve ter sido enviada");

  const dataEsperado = {
    tipo: "vaga",
    vaga_id: "d5400000-0000-4000-8000-000000000001",
    vinculo_id: "54545454-5454-4000-8000-000000000001",
  };
  assertEquals(corpoEnviado, {
    message: {
      token: "fcm_token_navegador_web_12345",
      data: dataEsperado,
      webpush: { data: dataEsperado },
    },
  });

  // Nem o título, nem o corpo, nem a função ou a região (que só servem para montar o texto) viajam.
  const json = JSON.stringify(corpoEnviado);
  for (const proibido of ["Nova vaga no Frila", "Garçom", "garcom", "Asa Sul", "\"title\"", "\"body\"", "titulo", "corpo"]) {
    assert(!json.includes(proibido), `'${proibido}' não pode ir no corpo enviado ao aparelho web`);
  }
});

Deno.test("sendFcmMessage: data-only puro para plataforma android injeta titulo e corpo em data se ausentes", async () => {
  const sa = await gerarContaDeServicoTeste();
  // deno-lint-ignore no-explicit-any
  let capturado: any = null;

  const mockFetch: typeof fetch = (_input: RequestInfo | URL, init?: RequestInit) => {
    capturado = JSON.parse(init?.body as string);
    return Promise.resolve(
      new Response(JSON.stringify({ name: "projects/p/messages/android-direct" }), { status: 200 }),
    );
  };

  const res = await sendFcmMessage(
    sa.project_id,
    "mock-token",
    {
      token: "device-token-android-12345",
      title: "Título de teste",
      body: "Corpo de teste",
      data: { tipo: "confirmacao", vaga_id: "d0000000-0000-4000-8000-000000000001" },
      plataforma: "android",
    },
    {
      apiUrl: "http://mock-fcm/messages:send",
      fetchFn: mockFetch,
    },
  );

  assertEquals(res.ok, true);
  assertEquals(capturado.message.notification, undefined);
  assertEquals(capturado.message.android, { priority: "high", ttl: "86400s" });
  assertEquals(capturado.message.data.titulo, "Título de teste");
  assertEquals(capturado.message.data.corpo, "Corpo de teste");
  assertEquals(capturado.message.data.tipo, "confirmacao");
});

Deno.test("enviar-push: recusa metodos GET e PUT com 405 metodo_nao_permitido", async () => {
  for (const method of ["GET", "PUT"]) {
    const req = new Request("http://localhost/functions/v1/enviar-push", {
      method,
      headers: { "x-agendador-secret": SEGREDO_TESTE },
    });
    const res = await processarEnvioPush(req, { agendadorSecret: SEGREDO_TESTE });
    assertEquals(res.status, 405);
    const json = await res.json();
    assertEquals(json.ok, false);
    assertEquals(json.erro, "metodo_nao_permitido");
  }
});

Deno.test("enviar-push: recusa requisicao sem segredo ou com segredo incorreto com 401 nao_autorizado", async () => {
  const reqSemSegredo = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
  });
  const resSemSegredo = await processarEnvioPush(reqSemSegredo, { agendadorSecret: SEGREDO_TESTE });
  assertEquals(resSemSegredo.status, 401);

  const reqSegredoErrado = new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "x-agendador-secret": "segredo-incorreto" },
  });
  const resSegredoErrado = await processarEnvioPush(reqSegredoErrado, { agendadorSecret: SEGREDO_TESTE });
  assertEquals(resSegredoErrado.status, 401);
});

Deno.test("enviar-push: helpers capitalizar e formatarHorario tratam nulos e entradas invalidas", () => {
  assertEquals(capitalizar(""), "");
  assertEquals(capitalizar(undefined), "");
  assertEquals(capitalizar("garçom"), "Garçom");

  assertEquals(formatarHorario("data-invalida"), undefined);
  assertEquals(formatarHorario(""), undefined);
});

// ── 0.2.66: o aviso chamada_* segue o mínimo de chamada_direta da plataforma ──
// Portão (c) do corte por versão. Quem decide é o banco (privado.recurso_na_versao), pelo
// sqlClient; aqui o mock faz o papel do banco. Dois aparelhos da mesma conta: um no mínimo e
// um abaixo dele.

function fetchDeChamada(tipo: string, enviados: string[]): typeof fetch {
  return (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url === "http://mock-oauth/token") {
      return Promise.resolve(new Response(
        JSON.stringify({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      ));
    }
    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return Promise.resolve(new Response(JSON.stringify([{
        id: "a2660000-0000-4000-8000-000000000001",
        usuario_id: "u2660000-0000-4000-8000-000000000001",
        tipo,
        referencia_id: "c2660000-0000-4000-8000-000000000001",
        payload: { chamada_id: "c2660000-0000-4000-8000-000000000001", vaga_id: "d2660000-0000-4000-8000-000000000001" },
        tentativas: 0,
        estado_entrega: "pendente",
        proxima_tentativa_em: null,
      }]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return Promise.resolve(new Response(JSON.stringify([
        { id: "disp-novo", token_fcm: "fcm_token_aparelho_novo", plataforma: "ios", versao_app: "1.2.0" },
        { id: "disp-velho", token_fcm: "fcm_token_aparelho_velho", plataforma: "ios", versao_app: "1.1.0" },
      ]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/messages:send")) {
      const corpo = JSON.parse(String(init?.body ?? "{}"));
      enviados.push(corpo?.message?.token);
      return Promise.resolve(new Response(
        JSON.stringify({ name: "projects/frila-test-project/messages/msg_266" }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      ));
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };
}

function pedidoDeChamada(): Request {
  return new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
    body: JSON.stringify({ notificacao_id: "a2660000-0000-4000-8000-000000000001" }),
  });
}

Deno.test("0.2.66: chamada_recebida só sai para o aparelho que alcança o mínimo de chamada_direta", async () => {
  const sa = await gerarContaDeServicoTeste();
  const enviados: string[] = [];
  const perguntados: unknown[] = [];
  const sqlClient: SqlClient = {
    ...criarMockSqlClient(),
    aparelhosQueRecebemChamada: (aparelhos) => {
      perguntados.push(...aparelhos);
      return Promise.resolve(["disp-novo"]);
    },
  };
  const res = await processarEnvioPush(pedidoDeChamada(), {
    serviceAccount: sa, fetchFn: fetchDeChamada("chamada_recebida", enviados),
    fcmApiUrl: "http://mock-fcm/messages:send", sqlClient,
  });
  assertEquals(res.status, 200);
  assertEquals((await res.json()).relatorio[0].status, "enviada");
  assertEquals(enviados, ["fcm_token_aparelho_novo"], "só o aparelho no mínimo recebe");
  assertEquals(perguntados.length, 2, "o banco decide sobre os dois aparelhos da conta");
  assertEquals((perguntados[1] as { versao_app: string }).versao_app, "1.1.0", "com a versão e a plataforma de cada um");
});

Deno.test("0.2.66: nenhum aparelho no mínimo: nada sai e o aviso falha como versao_nao_suportada", async () => {
  const sa = await gerarContaDeServicoTeste();
  const enviados: string[] = [];
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const sqlClient: SqlClient = {
    ...criarMockSqlClient({ chamadasFalha }),
    aparelhosQueRecebemChamada: () => Promise.resolve([]),
  };
  const res = await processarEnvioPush(pedidoDeChamada(), {
    serviceAccount: sa, fetchFn: fetchDeChamada("chamada_recebida", enviados),
    fcmApiUrl: "http://mock-fcm/messages:send", sqlClient,
  });
  assertEquals((await res.json()).relatorio[0].detalhe, "versao_nao_suportada");
  assertEquals(enviados.length, 0);
  assertEquals(chamadasFalha[0]?.permanente, true);
});

Deno.test("0.2.66: sem a consulta de versão no sqlClient, nenhum chamada_* sai (fechado por padrão)", async () => {
  const sa = await gerarContaDeServicoTeste();
  const enviados: string[] = [];
  const res = await processarEnvioPush(pedidoDeChamada(), {
    serviceAccount: sa, fetchFn: fetchDeChamada("chamada_lembrete", enviados),
    fcmApiUrl: "http://mock-fcm/messages:send", sqlClient: criarMockSqlClient(),
  });
  assertEquals((await res.json()).relatorio[0].detalhe, "versao_nao_suportada");
  assertEquals(enviados.length, 0, "o aparelho 1.2.0 não recebe sem o banco dizer que pode");
});

Deno.test("0.2.66: a consulta de versão falhou: nada sai agora e o aviso volta como erro transitório", async () => {
  const sa = await gerarContaDeServicoTeste();
  const enviados: string[] = [];
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const sqlClient: SqlClient = {
    ...criarMockSqlClient({ chamadasFalha }),
    aparelhosQueRecebemChamada: () => Promise.reject(new Error("conexão recusada")),
  };
  const res = await processarEnvioPush(pedidoDeChamada(), {
    serviceAccount: sa, fetchFn: fetchDeChamada("chamada_recebida", enviados),
    fcmApiUrl: "http://mock-fcm/messages:send", sqlClient,
  });
  const item = (await res.json()).relatorio[0];
  assertEquals(item.status, "pendente");
  assertEquals(item.detalhe, "erro_transitorio: versao_do_aparelho");
  assertEquals(enviados.length, 0);
  assertEquals(chamadasFalha[0]?.permanente, false, "não vira falha permanente");
  assert(typeof chamadasFalha[0]?.proximaTentativaEm === "string", "volta com backoff");
});

Deno.test("0.2.66: aviso que não é de chamada não passa pelo filtro de versão", async () => {
  const sa = await gerarContaDeServicoTeste();
  const enviados: string[] = [];
  let perguntou = false;
  const sqlClient: SqlClient = {
    ...criarMockSqlClient(),
    aparelhosQueRecebemChamada: () => {
      perguntou = true;
      return Promise.resolve([]);
    },
  };
  const res = await processarEnvioPush(pedidoDeChamada(), {
    serviceAccount: sa, fetchFn: fetchDeChamada("vaga", enviados),
    fcmApiUrl: "http://mock-fcm/messages:send", sqlClient,
  });
  assertEquals((await res.json()).relatorio[0].status, "enviada");
  assertEquals(enviados.sort(), ["fcm_token_aparelho_novo", "fcm_token_aparelho_velho"], "os dois aparelhos recebem");
  assertEquals(perguntou, false);
});

// ── Token preguiçoso, cache por instância, renovação única no 401 e tempos no corpo ──────────
// (cartão do push, 24/12/2026). Cada teste cai com o código de antes: antes o token era buscado
// no início de toda invocação, sem cache, sem renovar no 401 e sem tempos/marca de instância fria.

// Monta um mock de fetch que conta as idas ao OAuth e ao FCM. `aparelhos` vazio prova o lote sem
// aparelho; `fcmStatus` controla a resposta do FCM. Devolve o mock e os contadores.
function mockPushContado(opcoes: {
  tipo?: string;
  aparelhos?: Array<{ id: string; token_fcm: string; plataforma: string }>;
  fcmStatus?: number;
  accessToken?: string;
} = {}) {
  const contadores = { token: 0, fcm: 0 };
  const aparelhos = opcoes.aparelhos ?? [
    { id: "a1000000-0000-4000-8000-000000000001", token_fcm: "device-token-NAO-DEVE-VAZAR", plataforma: "ios" },
  ];
  const fcmStatus = opcoes.fcmStatus ?? 200;
  const accessToken = opcoes.accessToken ?? "access-token-NAO-DEVE-VAZAR";
  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(
        new Response(
          JSON.stringify([
            {
              id: "b1000000-0000-4000-8000-000000000001",
              usuario_id: "u1000000-0000-4000-8000-000000000001",
              tipo: opcoes.tipo ?? "confirmacao",
              referencia_id: "r1000000-0000-4000-8000-000000000001",
              payload: {},
              tentativas: 0,
              estado_entrega: "pendente",
              proxima_tentativa_em: null,
            },
          ]),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("/rest/v1/dispositivo")) {
      return Promise.resolve(
        new Response(JSON.stringify(aparelhos), { status: 200, headers: { "Content-Type": "application/json" } }),
      );
    }
    if (url === "http://mock-oauth/token") {
      contadores.token++;
      return Promise.resolve(
        new Response(
          JSON.stringify({ access_token: accessToken, token_type: "Bearer", expires_in: 3600 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        ),
      );
    }
    if (url.includes("messages:send")) {
      contadores.fcm++;
      if (fcmStatus === 200) {
        return Promise.resolve(
          new Response(JSON.stringify({ name: "projects/frila-test-project/messages/msg_1" }), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          }),
        );
      }
      return Promise.resolve(
        new Response(JSON.stringify({ error: { status: "UNAUTHENTICATED" } }), {
          status: fcmStatus,
          headers: { "Content-Type": "application/json" },
        }),
      );
    }
    return Promise.reject(new Error(`URL não tratada no mock contado: ${url}`));
  };
  return { mockFetch, contadores };
}

function reqPush() {
  return new Request("http://localhost/functions/v1/enviar-push", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
    body: JSON.stringify({ notificacao_id: "b1000000-0000-4000-8000-000000000001" }),
  });
}

Deno.test("push lazy 1/5: lote sem aparelho capaz NÃO chama o oauth2", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  const { mockFetch, contadores } = mockPushContado({ aparelhos: [] });

  const res = await processarEnvioPush(reqPush(), {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
    agendadorSecret: SEGREDO_TESTE,
  });

  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.relatorio[0].detalhe, "sem_dispositivo");
  // O ponto do cartão: sem aparelho capaz, nenhuma ida ao OAuth (antes era buscado no início, sempre).
  assertEquals(contadores.token, 0, "lote sem aparelho não deve buscar o token do FCM");
});

Deno.test("push lazy 2/5: duas invocações na mesma instância buscam o token uma vez só", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  const { mockFetch, contadores } = mockPushContado();

  const deps = {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
    agendadorSecret: SEGREDO_TESTE,
  };

  const res1 = await processarEnvioPush(reqPush(), deps);
  const res2 = await processarEnvioPush(reqPush(), deps);

  assertEquals(res1.status, 200);
  assertEquals(res2.status, 200);
  assertEquals((await res1.json()).fria, true, "a primeira invocação da instância é fria");
  assertEquals((await res2.json()).fria, false, "a segunda invocação da mesma instância não é fria");
  // Cache por instância: o token guardado no módulo é reusado na segunda invocação.
  assertEquals(contadores.token, 1, "o token deve ser buscado uma vez só entre invocações da mesma instância");
});

Deno.test("push lazy 3/5: token vencido é buscado de novo (reusa enquanto vale)", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  const { mockFetch, contadores } = mockPushContado();

  let relogio = 0;
  const deps = {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
    agendadorSecret: SEGREDO_TESTE,
    agoraMs: () => relogio,
  };

  // Primeira invocação: busca e guarda (vale ~1h; expires_in 3600).
  await processarEnvioPush(reqPush(), deps);
  assertEquals(contadores.token, 1);

  // Dentro da validade (com margem de 5 min): reusa o token guardado, sem nova ida ao OAuth.
  relogio = 60_000;
  await processarEnvioPush(reqPush(), deps);
  assertEquals(contadores.token, 1, "dentro da validade o token é reusado");

  // Passado o prazo: busca de novo.
  relogio = 3_400_000;
  await processarEnvioPush(reqPush(), deps);
  assertEquals(contadores.token, 2, "token vencido deve ser buscado de novo");
});

Deno.test("push lazy 4/5: 401 do FCM renova o token UMA vez e não entra em laço", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  // FCM responde 401 sempre: a renovação é única por invocação, sem laço.
  const { mockFetch, contadores } = mockPushContado({ fcmStatus: 401 });

  const res = await processarEnvioPush(reqPush(), {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
    agendadorSecret: SEGREDO_TESTE,
  });

  assertEquals(res.status, 200);
  const json = await res.json();
  // 401 de token que persiste mesmo após a renovação é problema do lote, não falha permanente de
  // aparelho: a notificação volta pela fila (passageira), nunca 'falhou' permanente (aviso perdido sem volta).
  assertEquals(json.relatorio[0].status, "pendente");
  // Um envio, um 401, uma renovação, um segundo envio — e para. Nunca um terceiro.
  assertEquals(contadores.fcm, 2, "exatamente um reenvio após o 401, sem laço");
  assertEquals(contadores.token, 2, "o token é renovado uma vez após o 401");
});

Deno.test("push lazy 5/5: o corpo traz só os números e a marca, sem token, e-mail ou aparelho", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  const { mockFetch } = mockPushContado({ accessToken: "access-token-NAO-DEVE-VAZAR" });

  const res = await processarEnvioPush(reqPush(), {
    serviceAccount: sa,
    fetchFn: mockFetch,
    sqlClient: criarMockSqlClient(),
    agendadorSecret: SEGREDO_TESTE,
  });

  assertEquals(res.status, 200);
  const json = await res.json();

  // tempos: só três números; fria: só o booleano.
  assertEquals(typeof json.tempos.token_ms, "number");
  assertEquals(typeof json.tempos.laco_ms, "number");
  assertEquals(typeof json.tempos.total_ms, "number");
  assertEquals(Object.keys(json.tempos).sort(), ["laco_ms", "token_ms", "total_ms"]);
  assertEquals(typeof json.fria, "boolean");

  // Nada de segredo nem dado de aparelho/conta de serviço no corpo devolvido.
  const corpo = JSON.stringify(json);
  assert(!corpo.includes("access-token-NAO-DEVE-VAZAR"), "o token do FCM não pode aparecer no corpo");
  assert(!corpo.includes("device-token-NAO-DEVE-VAZAR"), "o token do aparelho não pode aparecer no corpo");
  assert(!corpo.includes(sa.client_email), "o e-mail da conta de serviço não pode aparecer no corpo");
});

// ── Ressalvas do Revisor no #845 (um teste por ressalva; cada um cai sem o respectivo conserto) ──

Deno.test("push ressalva 1/4: renovação do token que falha não derruba a invocação nem reenvia o aparelho que já aceitou", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  let tokenCalls = 0;
  const fcmTokens: string[] = [];
  // 1º aparelho (tokA) aceita; 2º (tokB) devolve 401; a renovação (2ª ida ao OAuth) falha.
  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(new Response(JSON.stringify([{
        id: "b1000000-0000-4000-8000-000000000001", usuario_id: "u1000000-0000-4000-8000-000000000001",
        tipo: "confirmacao", referencia_id: "r1000000-0000-4000-8000-000000000001", payload: {},
        tentativas: 0, estado_entrega: "pendente", proxima_tentativa_em: null,
      }]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/rest/v1/dispositivo")) {
      return Promise.resolve(new Response(JSON.stringify([
        { id: "a1000000-0000-4000-8000-00000000000a", token_fcm: "tokA", plataforma: "ios" },
        { id: "a1000000-0000-4000-8000-00000000000b", token_fcm: "tokB", plataforma: "ios" },
      ]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url === "http://mock-oauth/token") {
      tokenCalls++;
      if (tokenCalls === 1) {
        return Promise.resolve(new Response(JSON.stringify({ access_token: "tok-1", expires_in: 3600 }), { status: 200, headers: { "Content-Type": "application/json" } }));
      }
      return Promise.reject(new Error("renovação falhou"));
    }
    if (url.includes("messages:send")) {
      const tok = JSON.parse(String(init?.body ?? "{}"))?.message?.token;
      fcmTokens.push(tok);
      if (tok === "tokA") {
        return Promise.resolve(new Response(JSON.stringify({ name: "projects/p/messages/m1" }), { status: 200, headers: { "Content-Type": "application/json" } }));
      }
      return Promise.resolve(new Response(JSON.stringify({ error: { status: "UNAUTHENTICATED" } }), { status: 401, headers: { "Content-Type": "application/json" } }));
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const chamadasAceite: GravarAceitePushParams[] = [];
  const res = await processarEnvioPush(reqPush(), {
    serviceAccount: sa, fetchFn: mockFetch, sqlClient: criarMockSqlClient({ chamadasAceite }), agendadorSecret: SEGREDO_TESTE,
  });

  // Sem o conserto: a renovação lança e a invocação sai 500 sem gravar nada (notificação volta e o tokA é reenviado).
  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.relatorio[0].status, "enviada", "o aparelho que aceitou grava a notificação como enviada");
  assertEquals(chamadasAceite.length, 1, "o aceite foi gravado, então a notificação não volta pela fila");
  // tokA é enviado uma vez só (sem reenvio na próxima rodada).
  assertEquals(fcmTokens.filter((t) => t === "tokA").length, 1);
});

Deno.test("push ressalva 2/4: 401 THIRD_PARTY_AUTH_ERROR (chave do iPhone errada) não renova o token", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  let tokenCalls = 0;
  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return Promise.resolve(new Response(JSON.stringify([{
        id: "b1000000-0000-4000-8000-000000000001", usuario_id: "u1000000-0000-4000-8000-000000000001",
        tipo: "confirmacao", referencia_id: "r1000000-0000-4000-8000-000000000001", payload: {},
        tentativas: 0, estado_entrega: "pendente", proxima_tentativa_em: null,
      }]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("/rest/v1/dispositivo")) {
      return Promise.resolve(new Response(JSON.stringify([
        { id: "a1000000-0000-4000-8000-00000000000a", token_fcm: "tokA", plataforma: "ios" },
      ]), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url === "http://mock-oauth/token") {
      tokenCalls++;
      return Promise.resolve(new Response(JSON.stringify({ access_token: "tok-1", expires_in: 3600 }), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    if (url.includes("messages:send")) {
      // 401 do FCM porque a chave APNs do Firebase está errada — não é token vencido.
      return Promise.resolve(new Response(JSON.stringify({ error: { status: "UNAUTHENTICATED", details: [{ errorCode: "THIRD_PARTY_AUTH_ERROR" }] } }), { status: 401, headers: { "Content-Type": "application/json" } }));
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };

  const res = await processarEnvioPush(reqPush(), {
    serviceAccount: sa, fetchFn: mockFetch, sqlClient: criarMockSqlClient(), agendadorSecret: SEGREDO_TESTE,
  });

  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.relatorio[0].detalhe, "THIRD_PARTY_AUTH_ERROR");
  // Sem o conserto: cada 401 desses renova e joga fora um token bom (tokenCalls viraria 2).
  assertEquals(tokenCalls, 1, "não renova o token num 401 que não é de token vencido");
});

Deno.test("push ressalva 3/4: duas buscas juntas na instância fria fazem uma ida só ao Google (e falha não fica presa)", async () => {
  const sa = await gerarContaDeServicoTeste();

  // (a) dedup: duas chamadas concorrentes, uma ida só.
  reiniciarCacheDeToken();
  let n = 0;
  const fetchLento: typeof fetch = (input: RequestInfo | URL) => {
    if (input.toString() === "http://mock-oauth/token") {
      n++;
      const atual = n;
      return new Promise((resolve) => setTimeout(() => resolve(new Response(JSON.stringify({ access_token: `tok-${atual}`, expires_in: 3600 }), { status: 200, headers: { "Content-Type": "application/json" } })), 20));
    }
    return Promise.reject(new Error("só token"));
  };
  const [a, b] = await Promise.all([obterTokenDeAcesso(sa, fetchLento), obterTokenDeAcesso(sa, fetchLento)]);
  assertEquals(n, 1, "sem o conserto, as duas concorrentes abririam duas idas ao Google");
  assertEquals(a, b);

  // (b) a busca que falha não fica presa: a próxima tenta de novo e vai.
  reiniciarCacheDeToken();
  let falhar = true;
  const fetchFalha: typeof fetch = (input: RequestInfo | URL) => {
    if (input.toString() === "http://mock-oauth/token") {
      if (falhar) return Promise.reject(new Error("rede caiu"));
      return Promise.resolve(new Response(JSON.stringify({ access_token: "tok-ok", expires_in: 3600 }), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    return Promise.reject(new Error("só token"));
  };
  await assertRejects(() => obterTokenDeAcesso(sa, fetchFalha));
  falhar = false;
  assertEquals(await obterTokenDeAcesso(sa, fetchFalha), "tok-ok", "uma busca falha não deixa a próxima presa");
});

Deno.test("push ressalva 4/4: o token guardado é por conta — a segunda conta não usa o token da primeira", async () => {
  reiniciarCacheDeToken();
  const saA = await gerarContaDeServicoTeste();
  const saB: FcmServiceAccount = { ...saA, client_email: "outra@conta.iam.gserviceaccount.com", project_id: "outro-projeto" };
  let n = 0;
  const f: typeof fetch = (input: RequestInfo | URL) => {
    if (input.toString() === "http://mock-oauth/token") {
      n++;
      return Promise.resolve(new Response(JSON.stringify({ access_token: `tok-${n}`, expires_in: 3600 }), { status: 200, headers: { "Content-Type": "application/json" } }));
    }
    return Promise.reject(new Error("só token"));
  };
  const a = await obterTokenDeAcesso(saA, f);
  const b = await obterTokenDeAcesso(saB, f);
  // Sem o conserto: o cache ignora a conta, a 2ª volta com o token da 1ª e n fica em 1.
  assertEquals(n, 2, "conta diferente força nova busca");
  assertEquals(a, "tok-1");
  assertEquals(b, "tok-2");
});

// ── Segunda rodada do #845: o 401 de token nunca vira falha permanente no lote ──────────────

const HDR = { "Content-Type": "application/json", "x-agendador-secret": "frila-teste-segredo-agendador-local" };
function reqLote() {
  return new Request("http://localhost/functions/v1/enviar-push", { method: "POST", headers: HDR, body: JSON.stringify({}) });
}
function respJson(x: unknown, status = 200) {
  return Promise.resolve(new Response(JSON.stringify(x), { status, headers: { "Content-Type": "application/json" } }));
}

Deno.test("push ressalva 1b/4: renovação falha no meio do lote — NENHUMA notificação fica permanente", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  let tokenCalls = 0;
  const mockFetch: typeof fetch = (input: RequestInfo | URL) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return respJson([
        { id: "b1000000-0000-4000-8000-000000000001", usuario_id: "u1000000-0000-4000-8000-000000000001", tipo: "confirmacao", referencia_id: "r1000000-0000-4000-8000-000000000001", payload: {}, tentativas: 0, estado_entrega: "pendente", proxima_tentativa_em: null },
        { id: "b1000000-0000-4000-8000-000000000002", usuario_id: "u1000000-0000-4000-8000-000000000002", tipo: "confirmacao", referencia_id: "r1000000-0000-4000-8000-000000000002", payload: {}, tentativas: 0, estado_entrega: "pendente", proxima_tentativa_em: null },
      ]);
    }
    if (url.includes("/rest/v1/dispositivo")) {
      const u = url.match(/usuario_id=eq\.([^&]+)/)?.[1] ?? "x";
      return respJson([{ id: "a-" + u, token_fcm: "tok-" + u, plataforma: "ios" }]);
    }
    if (url === "http://mock-oauth/token") {
      tokenCalls++;
      if (tokenCalls === 1) return respJson({ access_token: "tok-1", expires_in: 3600 });
      return Promise.reject(new Error("Google fora na renovação"));
    }
    if (url.includes("messages:send")) return respJson({ error: { status: "UNAUTHENTICATED" } }, 401);
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const res = await processarEnvioPush(reqLote(), { serviceAccount: sa, fetchFn: mockFetch, sqlClient: criarMockSqlClient({ chamadasFalha }), agendadorSecret: SEGREDO_TESTE });

  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.processadas, 2);
  assertEquals(chamadasFalha.length, 2);
  // Sem o conserto, a 2ª notificação saía com o token recusado e virava falha PERMANENTE 'UNAUTHENTICATED'.
  assert(chamadasFalha.every((c) => c.permanente !== true), "nenhuma notificação do lote pode ficar permanente");
  // deno-lint-ignore no-explicit-any
  assert((json.relatorio as any[]).every((r) => r.status === "pendente"), "todas voltam pela fila");
});

Deno.test("push ressalva 1c/4: um aceita antes da falha, os outros depois — aceito grava, resto volta, nada permanente, aceito não reenvia", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  let tokenCalls = 0;
  const fcmTokens: string[] = [];
  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return respJson([
        { id: "b1000000-0000-4000-8000-000000000001", usuario_id: "u1000000-0000-4000-8000-000000000001", tipo: "confirmacao", referencia_id: "r1000000-0000-4000-8000-000000000001", payload: {}, tentativas: 0, estado_entrega: "pendente", proxima_tentativa_em: null },
        { id: "b1000000-0000-4000-8000-000000000002", usuario_id: "u1000000-0000-4000-8000-000000000002", tipo: "confirmacao", referencia_id: "r1000000-0000-4000-8000-000000000002", payload: {}, tentativas: 0, estado_entrega: "pendente", proxima_tentativa_em: null },
      ]);
    }
    if (url.includes("/rest/v1/dispositivo")) {
      const u = url.match(/usuario_id=eq\.([^&]+)/)?.[1] ?? "x";
      if (u === "u1000000-0000-4000-8000-000000000001") {
        return respJson([
          { id: "a-A", token_fcm: "tokA", plataforma: "ios" },
          { id: "a-B", token_fcm: "tokB", plataforma: "ios" },
        ]);
      }
      return respJson([{ id: "a-C", token_fcm: "tokC", plataforma: "ios" }]);
    }
    if (url === "http://mock-oauth/token") {
      tokenCalls++;
      if (tokenCalls === 1) return respJson({ access_token: "tok-1", expires_in: 3600 });
      return Promise.reject(new Error("Google fora na renovação"));
    }
    if (url.includes("messages:send")) {
      const tok = JSON.parse(String(init?.body ?? "{}"))?.message?.token;
      fcmTokens.push(tok);
      if (tok === "tokA") return respJson({ name: "projects/p/messages/m" });
      return respJson({ error: { status: "UNAUTHENTICATED" } }, 401);
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };
  const chamadasAceite: GravarAceitePushParams[] = [];
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const res = await processarEnvioPush(reqLote(), { serviceAccount: sa, fetchFn: mockFetch, sqlClient: criarMockSqlClient({ chamadasAceite, chamadasFalha }), agendadorSecret: SEGREDO_TESTE });

  assertEquals(res.status, 200);
  const json = await res.json();
  // n1: o aparelho que aceitou grava 'enviada'; n2: volta pela fila, sem permanente.
  assertEquals(json.relatorio[0].status, "enviada");
  assertEquals(json.relatorio[1].status, "pendente");
  assertEquals(chamadasAceite.length, 1);
  assert(chamadasFalha.every((c) => c.permanente !== true), "nada permanente no lote");
  // tokA uma vez só; tokC nunca vai ao FCM (já se sabe que o token está recusado).
  assertEquals(fcmTokens.filter((t) => t === "tokA").length, 1);
  assertEquals(fcmTokens.includes("tokC"), false, "não manda ao FCM com o token já recusado");
});

Deno.test("push ressalva 1d/4: renovação que dá certo entrega o aparelho (linha feliz da tabela)", async () => {
  reiniciarCacheDeToken();
  const sa = await gerarContaDeServicoTeste();
  let tokenCalls = 0;
  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url.includes("/rest/v1/notificacao")) {
      return respJson([{ id: "b1000000-0000-4000-8000-000000000001", usuario_id: "u1000000-0000-4000-8000-000000000001", tipo: "confirmacao", referencia_id: "r1000000-0000-4000-8000-000000000001", payload: {}, tentativas: 0, estado_entrega: "pendente", proxima_tentativa_em: null }]);
    }
    if (url.includes("/rest/v1/dispositivo")) return respJson([{ id: "a-A", token_fcm: "tokA", plataforma: "ios" }]);
    if (url === "http://mock-oauth/token") {
      tokenCalls++;
      return respJson({ access_token: tokenCalls === 1 ? "tok-velho" : "tok-novo", expires_in: 3600 });
    }
    if (url.includes("messages:send")) {
      const auth = new Headers(init?.headers).get("Authorization");
      // O token velho é recusado; o renovado é aceito.
      if (auth === "Bearer tok-velho") return respJson({ error: { status: "UNAUTHENTICATED" } }, 401);
      return respJson({ name: "projects/p/messages/m" });
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };
  const res = await processarEnvioPush(reqPush(), { serviceAccount: sa, fetchFn: mockFetch, sqlClient: criarMockSqlClient(), agendadorSecret: SEGREDO_TESTE });

  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.relatorio[0].status, "enviada");
  assertEquals(tokenCalls, 2, "renovou uma vez e o reenvio com o token novo foi aceito");
});

// ── O texto de cada lado ──────────────────────────────────────────────────────
//
// `confirmacao` e `fim_sem_checkout` vão à casa e ao profissional com o mesmo payload (`turno_id` e `vaga_id`): quem diz
// o lado é o perfil da conta que recebe.

async function textoEnviado(tipo: string, perfil: "profissional" | "contratante" | "falha") {
  const sa = await gerarContaDeServicoTeste();
  const turno = "e8a00000-0000-4000-8000-00000000f001";
  const conta = "e8a00000-0000-4000-8000-00000000f002";
  let enviado: { title?: string; body?: string } = {};
  const leiturasDaConta: string[] = [];

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    const json = (corpo: unknown, status = 200) =>
      Promise.resolve(new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json" } }));
    if (url === "http://mock-oauth/token") return json({ access_token: "token-ok", token_type: "Bearer", expires_in: 3600 });
    if (url.includes("/rest/v1/notificacao?id=eq.")) {
      return json([{
        id: "e8a00000-0000-4000-8000-00000000f003",
        usuario_id: conta,
        tipo,
        referencia_id: turno,
        payload: { tipo, turno_id: turno, vaga_id: "e8a00000-0000-4000-8000-00000000f004" },
        tentativas: 0,
        estado_entrega: "pendente",
      }]);
    }
    if (url.includes("/rest/v1/usuario?")) {
      leiturasDaConta.push(url.slice(url.indexOf("/rest/v1/")));
      return perfil === "falha" ? json({}, 500) : json([{ perfil }]);
    }
    if (url.includes("/rest/v1/dispositivo?")) return json([{ id: "d1", token_fcm: "token-l1", plataforma: "ios" }]);
    if (url.includes("/messages:send")) {
      enviado = JSON.parse(String(init?.body)).message.apns?.payload?.aps?.alert;
      return json({ name: "projects/frila-test-project/messages/1" });
    }
    if (url.includes("/rest/v1/")) return json([]);
    throw new Error(`URL não tratada no mock: ${url}`);
  };

  const req = new Request("http://localhost/enviar-push", {
    method: "POST",
    headers: { "x-agendador-secret": SEGREDO_TESTE, "Content-Type": "application/json" },
    body: JSON.stringify({ notificacao_id: "e8a00000-0000-4000-8000-00000000f003" }),
  });
  const res = await processarEnvioPush(req, {
    supabaseUrl: "http://mock-supabase",
    serviceRoleKey: "service-role-de-teste",
    agendadorSecret: SEGREDO_TESTE,
    serviceAccount: sa,
    fetchFn: mockFetch,
    fcmApiUrl: "http://mock-fcm/messages:send",
    sqlClient: criarMockSqlClient({ notificacaoExpirada: false }),
  });
  assertEquals(res.status, 200);
  return { title: enviado.title, body: enviado.body, leiturasDaConta, conta };
}

const DO_PROFISSIONAL = {
  confirmacao: { title: "Turno confirmado", body: "O seu turno foi confirmado. Acesse os detalhes no app." },
  fim_sem_checkout: { title: "Check-out pendente", body: "O horário previsto do turno encerrou. Registre o check-out." },
};
const DA_CASA = {
  confirmacao: { title: "Profissional confirmado", body: "O profissional foi confirmado no turno. Acesse os detalhes no app." },
  fim_sem_checkout: { title: "Saída não registrada", body: "O horário previsto do turno encerrou, e a saída ainda não foi registrada." },
};

for (const tipo of ["confirmacao", "fim_sem_checkout"] as const) {
  Deno.test(`Envio: ${tipo} à conta da casa fala do profissional, e não de quem lê`, async () => {
    const { title, body, leiturasDaConta, conta } = await textoEnviado(tipo, "contratante");
    assertEquals({ title, body }, DA_CASA[tipo]);
    assert(title!.length <= 32 && body!.length <= 85, "cabe na tela bloqueada do iPhone SE");
    // Só o perfil é lido: nenhum nome, telefone ou e-mail.
    assertEquals(leiturasDaConta, [`/rest/v1/usuario?id=eq.${conta}&select=perfil`]);
  });

  Deno.test(`Envio: ${tipo} ao profissional continua com o texto dele`, async () => {
    const { title, body } = await textoEnviado(tipo, "profissional");
    assertEquals({ title, body }, DO_PROFISSIONAL[tipo]);
  });

  Deno.test(`Envio: ${tipo} sem conseguir ler o perfil sai assim mesmo, com o texto de antes`, async () => {
    const { title, body } = await textoEnviado(tipo, "falha");
    assertEquals({ title, body }, DO_PROFISSIONAL[tipo]);
  });
}

Deno.test("Envio: aviso que só um lado recebe não lê a conta", async () => {
  for (const tipo of ["checkin", "inicio_sem_checkin", "turno_nao_verificado"]) {
    assertEquals((await textoEnviado(tipo, "contratante")).leiturasDaConta, [], tipo);
  }
});

// Um lote de duas confirmações em que uma leitura da primeira conta trava. O `fetch` de verdade, contra um servidor local,
// é o que prova que o prazo cobre a chegada da resposta e a leitura do corpo.
async function loteComLeituraPresa(oQueTrava: "a resposta" | "o corpo", tabela: "usuario" | "dispositivo" = "usuario") {
  const PRESA = "e8b00000-0000-4000-8000-0000000000a1";
  const CASA = "e8b00000-0000-4000-8000-0000000000a2";
  const sa = await gerarContaDeServicoTeste();
  let soltar = () => {};
  const solto = new Promise<void>((ok) => soltar = ok);
  const servidor = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen: () => {} }, async () => {
    if (oQueTrava === "a resposta") {
      await solto;
      return new Response("[]");
    }
    return new Response(
      new ReadableStream({
        async start(controle) {
          controle.enqueue(new TextEncoder().encode("["));
          await solto;
          try {
            controle.close();
          } catch {
            // Quem lia já desistiu.
          }
        },
      }),
    );
  });
  const enviados: { token: string; title?: string }[] = [];
  const falhas: GravarFalhaPushParams[] = [];
  const json = (corpo: unknown) => Promise.resolve(new Response(JSON.stringify(corpo)));
  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url === "http://mock-oauth/token") return json({ access_token: "token-ok", token_type: "Bearer", expires_in: 3600 });
    if (url.includes("/rest/v1/notificacao?")) {
      return json([PRESA, CASA].map((usuario_id, i) => ({
        id: `e8b00000-0000-4000-8000-00000000000${i + 1}`,
        usuario_id,
        tipo: "confirmacao",
        referencia_id: "e8b00000-0000-4000-8000-0000000000f1",
        payload: {},
        tentativas: 0,
        estado_entrega: "pendente",
      })));
    }
    if (url.includes(`/rest/v1/${tabela}?`) && url.includes(`eq.${PRESA}`)) {
      return fetch(`http://127.0.0.1:${servidor.addr.port}/`, { signal: init?.signal });
    }
    if (url.includes("/rest/v1/usuario?")) return json([{ perfil: "contratante" }]);
    if (url.includes("/rest/v1/dispositivo?")) {
      const conta = url.includes(PRESA) ? "presa" : "casa";
      return json([{ id: conta, token_fcm: `token-${conta}`, plataforma: "ios" }]);
    }
    if (url.includes("/messages:send")) {
      const { message } = JSON.parse(String(init?.body));
      enviados.push({ token: message.token, title: message.apns?.payload?.aps?.alert?.title });
      return json({ name: "projects/frila-test-project/messages/1" });
    }
    if (url.includes("/rest/v1/rpc/")) return json(url.includes("notificacao_expirada") ? false : null);
    throw new Error(`URL não tratada no mock: ${url}`);
  };

  let vigia: ReturnType<typeof setTimeout> | undefined;
  try {
    const lote = processarEnvioPush(
      new Request("http://localhost/enviar-push", {
        method: "POST",
        headers: { "x-agendador-secret": SEGREDO_TESTE, "Content-Type": "application/json" },
        body: "{}",
      }),
      {
        supabaseUrl: "http://mock-supabase",
        serviceRoleKey: "service-role-de-teste",
        agendadorSecret: SEGREDO_TESTE,
        serviceAccount: sa,
        fetchFn: mockFetch,
        fcmApiUrl: "http://mock-fcm/messages:send",
        sqlClient: criarMockSqlClient({ notificacaoExpirada: false, chamadasFalha: falhas }),
        prazoLeituraMs: 100,
      },
    );
    const travou = new Promise<"travou">((ok) => vigia = setTimeout(() => ok("travou"), 3_000));
    const fim = await Promise.race([lote, travou]);
    if (fim === "travou") {
      soltar();
      await (await lote).body?.cancel();
      throw new Error("o lote ficou preso na leitura que não termina");
    }
    await fim.body?.cancel();
    return { enviados, falhas };
  } finally {
    clearTimeout(vigia);
    soltar();
    await servidor.shutdown();
  }
}

for (const oQueTrava of ["a resposta", "o corpo"] as const) {
  Deno.test(`Envio: leitura em que ${oQueTrava} nunca termina não segura o lote`, async () => {
    const { enviados } = await loteComLeituraPresa(oQueTrava);
    assertEquals(enviados.map((e) => e.token), ["token-presa", "token-casa"]);
    assert(enviados[0].title !== "Profissional confirmado", "sem a leitura, o texto de sempre");
    assertEquals(enviados[1].title, "Profissional confirmado");
  });
}

for (const oQueTrava of ["a resposta", "o corpo"] as const) {
  Deno.test(`Envio: leitura de aparelhos em que ${oQueTrava} nunca termina volta à fila e não segura o lote`, async () => {
    const { enviados, falhas } = await loteComLeituraPresa(oQueTrava, "dispositivo");
    assertEquals(enviados.map((e) => e.token), ["token-casa"]);
    assertEquals(falhas.map((f) => [f.notificacaoId, f.motivo, f.permanente]), [
      ["e8b00000-0000-4000-8000-000000000001", "erro_transitorio: leitura_de_aparelho", false],
    ]);
  });
}

// ── Textos de seleção encerrada (por lado + neutro na falha) e vaga sem elegíveis ──

Deno.test("Push: vaga_sem_elegiveis usa o texto da casa e não lê usuario", async () => {
  const { title, body, leiturasDaConta } = await textoEnviado("vaga_sem_elegiveis", "contratante");
  assertEquals({ title, body }, {
    title: "Ninguém disponível por enquanto",
    body: "Ainda não encontramos profissionais disponíveis para a sua vaga. Ela continua aberta.",
  });
  assertEquals(leiturasDaConta, []);
});

Deno.test("Push: selecao_encerrada varia por lado e tem fallback neutro quando leitura falha", async () => {
  const casa = await textoEnviado("selecao_encerrada", "contratante");
  assertEquals({ title: casa.title, body: casa.body }, {
    title: "Prazo de escolha encerrado",
    body: "A vaga fechou sem todas as posições preenchidas. Toque para republicar em urgência.",
  });
  assertEquals(casa.leiturasDaConta, [`/rest/v1/usuario?id=eq.${casa.conta}&select=perfil`]);

  const prof = await textoEnviado("selecao_encerrada", "profissional");
  assertEquals({ title: prof.title, body: prof.body }, {
    title: "Vaga fechada sem escolha",
    body: "Sua candidatura foi encerrada. Você está livre para outras vagas.",
  });
  assertEquals(prof.leiturasDaConta, [`/rest/v1/usuario?id=eq.${prof.conta}&select=perfil`]);

  const falha = await textoEnviado("selecao_encerrada", "falha");
  assertEquals({ title: falha.title, body: falha.body }, {
    title: "Seleção encerrada",
    body: "A seleção desta vaga terminou. Acesse os detalhes no app.",
  });

  assertEquals(titulosECorposPorTipo("selecao_encerrada", {}), {
    title: "Seleção encerrada",
    body: "A seleção desta vaga terminou. Acesse os detalhes no app.",
  });
});

// ── Prazos no OAuth (10 s) e no envio ao FCM (15 s), cobrindo o corpo ─────────

Deno.test("Push: prazos padrão do Google são 10 s no token e 15 s no envio", () => {
  assertEquals((fcm as Record<string, unknown>).PRAZO_TOKEN_OAUTH_MS, 10_000);
  assertEquals((fcm as Record<string, unknown>).PRAZO_ENVIO_FCM_MS, 15_000);
});

async function criarServidorPreso(oQueTrava: "a resposta" | "o corpo", trechoInicial = "{", status = 200) {
  let soltar = () => {};
  const solto = new Promise<void>((ok) => soltar = ok);
  const servidor = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen: () => {} }, async () => {
    if (oQueTrava === "a resposta") {
      await solto;
      return new Response("{}", { status });
    }
    return new Response(
      new ReadableStream({
        async start(controle) {
          controle.enqueue(new TextEncoder().encode(trechoInicial));
          await solto;
          try {
            controle.close();
          } catch {
            // Quem lia já desistiu.
          }
        },
      }),
      { status },
    );
  });
  return {
    url: `http://127.0.0.1:${servidor.addr.port}/`,
    soltar,
    fechar: async () => {
      soltar();
      await servidor.shutdown();
    },
  };
}

async function loteComFcmPreso(oQueTrava: "a resposta" | "o corpo", status = 200) {
  const PRESA = "e8c00000-0000-4000-8000-0000000000a1";
  const SEGUINTE = "e8c00000-0000-4000-8000-0000000000a2";
  const sa = await gerarContaDeServicoTeste();
  const preso = await criarServidorPreso(oQueTrava, "{", status);
  const enviados: string[] = [];
  const falhas: GravarFalhaPushParams[] = [];
  const aceites: GravarAceitePushParams[] = [];
  const json = (corpo: unknown) => Promise.resolve(new Response(JSON.stringify(corpo)));

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url === "http://mock-oauth/token") return json({ access_token: "token-ok", token_type: "Bearer", expires_in: 3600 });
    if (url.includes("/rest/v1/notificacao?")) {
      return json([PRESA, SEGUINTE].map((usuario_id, i) => ({
        id: `e8c00000-0000-4000-8000-00000000001${i + 1}`,
        usuario_id,
        tipo: "checkin",
        referencia_id: "e8c00000-0000-4000-8000-0000000000f1",
        payload: {},
        tentativas: 0,
        estado_entrega: "pendente",
      })));
    }
    if (url.includes("/rest/v1/dispositivo?")) {
      const qual = url.includes(PRESA) ? "presa" : "seguinte";
      return json([{ id: qual, token_fcm: `token-${qual}`, plataforma: "ios" }]);
    }
    if (url.includes("/messages:send")) {
      const { message } = JSON.parse(String(init?.body));
      if (message.token === "token-presa") {
        return fetch(preso.url, { method: "POST", signal: init?.signal });
      }
      enviados.push(message.token);
      return json({ name: "projects/frila-test-project/messages/2" });
    }
    if (url.includes("/rest/v1/rpc/")) return json(url.includes("notificacao_expirada") ? false : null);
    throw new Error(`URL não tratada no mock: ${url}`);
  };

  let vigia: ReturnType<typeof setTimeout> | undefined;
  try {
    const lote = processarEnvioPush(
      new Request("http://localhost/enviar-push", {
        method: "POST",
        headers: { "x-agendador-secret": SEGREDO_TESTE, "Content-Type": "application/json" },
        body: "{}",
      }),
      {
        supabaseUrl: "http://mock-supabase",
        serviceRoleKey: "service-role-de-teste",
        agendadorSecret: SEGREDO_TESTE,
        serviceAccount: sa,
        fetchFn: mockFetch,
        fcmApiUrl: "http://mock-fcm/messages:send",
        sqlClient: criarMockSqlClient({
          notificacaoExpirada: false,
          chamadasFalha: falhas,
          chamadasAceite: aceites,
        }),
        prazoFcmEnvioMs: 100,
      },
    );
    const travou = new Promise<"travou">((ok) => vigia = setTimeout(() => ok("travou"), 2_000));
    const fim = await Promise.race([lote, travou]);
    if (fim === "travou") {
      preso.soltar();
      await (await lote).body?.cancel();
      throw new Error("o envio ao FCM ficou preso e segurou o lote");
    }
    const corpo = await fim.json();
    assertEquals(fim.status, 200);
    return { corpo, enviados, falhas, aceites };
  } finally {
    clearTimeout(vigia);
    await preso.fechar();
  }
}

Deno.test("Push: envio ao FCM sem resposta no prazo vira falha passageira e o lote segue", async () => {
  const { corpo, enviados, falhas, aceites } = await loteComFcmPreso("a resposta");
  assertEquals(enviados, ["token-seguinte"]);
  assertEquals(aceites.map((a) => a.notificacaoId), ["e8c00000-0000-4000-8000-000000000012"]);
  assertEquals(falhas.length, 1);
  assertEquals(falhas[0].notificacaoId, "e8c00000-0000-4000-8000-000000000011");
  assertEquals(falhas[0].permanente, false);
  assert(falhas[0].motivo.startsWith("erro_transitorio: "), falhas[0].motivo);
  assert(Boolean(falhas[0].proximaTentativaEm), "agenda nova tentativa");
  assertEquals(corpo.relatorio[0].status, "pendente");
  assertEquals(corpo.relatorio[1].status, "enviada");
});

Deno.test("Push: envio ao FCM com HTTP 200 e corpo que não termina conta como enviado e não volta à fila", async () => {
  const { corpo, enviados, falhas, aceites } = await loteComFcmPreso("o corpo", 200);
  assertEquals(enviados, ["token-seguinte"]);
  assertEquals(aceites.map((a) => a.notificacaoId), [
    "e8c00000-0000-4000-8000-000000000011",
    "e8c00000-0000-4000-8000-000000000012",
  ]);
  assertEquals(falhas, [], "com 200 aceito, não volta à fila para não duplicar");
  assertEquals(corpo.relatorio.map((r: { status: string }) => r.status), ["enviada", "enviada"]);
});

Deno.test("Push: envio ao FCM com 4xx/5xx e corpo que não termina decide pelo código da resposta", async () => {
  const r400 = await loteComFcmPreso("o corpo", 400);
  assertEquals(r400.enviados, ["token-seguinte"]);
  assertEquals(r400.falhas.map((f) => [f.notificacaoId, f.motivo, f.permanente]), [
    ["e8c00000-0000-4000-8000-000000000011", "HTTP 400", true],
  ]);
  assertEquals(r400.corpo.relatorio.map((r: { status: string }) => r.status), ["falhou", "enviada"]);

  const r503 = await loteComFcmPreso("o corpo", 503);
  assertEquals(r503.enviados, ["token-seguinte"]);
  assertEquals(r503.falhas.map((f) => [f.notificacaoId, f.motivo, f.permanente]), [
    ["e8c00000-0000-4000-8000-000000000011", "erro_transitorio: HTTP 503", false],
  ]);
  assertEquals(r503.corpo.relatorio.map((r: { status: string }) => r.status), ["pendente", "enviada"]);
});

for (const oQueTrava of ["a resposta", "o corpo"] as const) {
  Deno.test(`Push: token OAuth em que ${oQueTrava} nunca termina falha dentro do prazo e não trava o lote`, async () => {
    reiniciarCacheDeToken();
    const preso = await criarServidorPreso(oQueTrava);
    const saBase = await gerarContaDeServicoTeste();
    const sa: FcmServiceAccount = { ...saBase, token_uri: preso.url };
    const falhas: GravarFalhaPushParams[] = [];
    const json = (corpo: unknown) => Promise.resolve(new Response(JSON.stringify(corpo)));

    const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
      const url = input.toString();
      if (url === preso.url) return fetch(preso.url, { method: "POST", signal: init?.signal });
      if (url.includes("/rest/v1/notificacao?")) {
        return json([{
          id: "e8d00000-0000-4000-8000-000000000001",
          usuario_id: "e8d00000-0000-4000-8000-0000000000a1",
          tipo: "checkin",
          referencia_id: "e8d00000-0000-4000-8000-0000000000f1",
          payload: {},
          tentativas: 0,
          estado_entrega: "pendente",
        }]);
      }
      if (url.includes("/rest/v1/dispositivo?")) return json([{ id: "d1", token_fcm: "token-1", plataforma: "ios" }]);
      if (url.includes("/rest/v1/rpc/")) return json(url.includes("notificacao_expirada") ? false : null);
      throw new Error(`URL não tratada no mock: ${url}`);
    };

    let vigia: ReturnType<typeof setTimeout> | undefined;
    try {
      const lote = processarEnvioPush(
        new Request("http://localhost/enviar-push", {
          method: "POST",
          headers: { "x-agendador-secret": SEGREDO_TESTE, "Content-Type": "application/json" },
          body: "{}",
        }),
        {
          supabaseUrl: "http://mock-supabase",
          serviceRoleKey: "service-role-de-teste",
          agendadorSecret: SEGREDO_TESTE,
          serviceAccount: sa,
          fetchFn: mockFetch,
          fcmApiUrl: "http://mock-fcm/messages:send",
          sqlClient: criarMockSqlClient({ notificacaoExpirada: false, chamadasFalha: falhas }),
          prazoFcmTokenMs: 100,
        },
      );
      const travou = new Promise<"travou">((ok) => vigia = setTimeout(() => ok("travou"), 2_000));
      const fim = await Promise.race([lote, travou]);
      if (fim === "travou") {
        preso.soltar();
        await (await lote).body?.cancel();
        throw new Error("a obtenção do token OAuth ficou presa");
      }
      const corpo = await fim.json();
      assertEquals(fim.status, 500);
      assertEquals(corpo.erro, "falha_oauth_google");
      assertEquals(falhas, [], "não grava falha permanente: o lote volta pela fila");
    } finally {
      clearTimeout(vigia);
      await preso.fechar();
    }
  });
}

Deno.test("Push: selecao_encerrada com leitura de usuario travada usa o fallback neutro e não segura o lote", async () => {
  const PRESA = "e8e00000-0000-4000-8000-0000000000a1";
  const PROF = "e8e00000-0000-4000-8000-0000000000a2";
  const sa = await gerarContaDeServicoTeste();
  const preso = await criarServidorPreso("a resposta", "[");
  const enviados: { token: string; title?: string; body?: string }[] = [];
  const json = (corpo: unknown) => Promise.resolve(new Response(JSON.stringify(corpo)));

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url === "http://mock-oauth/token") return json({ access_token: "token-ok", token_type: "Bearer", expires_in: 3600 });
    if (url.includes("/rest/v1/notificacao?")) {
      return json([PRESA, PROF].map((usuario_id, i) => ({
        id: `e8e00000-0000-4000-8000-00000000002${i + 1}`,
        usuario_id,
        tipo: "selecao_encerrada",
        referencia_id: "e8e00000-0000-4000-8000-0000000000f1",
        payload: { vaga_id: "e8e00000-0000-4000-8000-0000000000f1" },
        tentativas: 0,
        estado_entrega: "pendente",
      })));
    }
    if (url.includes("/rest/v1/usuario?") && url.includes(`eq.${PRESA}`)) {
      return fetch(preso.url, { signal: init?.signal });
    }
    if (url.includes("/rest/v1/usuario?")) return json([{ perfil: "profissional" }]);
    if (url.includes("/rest/v1/dispositivo?")) {
      const qual = url.includes(PRESA) ? "presa" : "prof";
      return json([{ id: qual, token_fcm: `token-${qual}`, plataforma: "ios" }]);
    }
    if (url.includes("/messages:send")) {
      const { message } = JSON.parse(String(init?.body));
      enviados.push({
        token: message.token,
        title: message.apns?.payload?.aps?.alert?.title,
        body: message.apns?.payload?.aps?.alert?.body,
      });
      return json({ name: "projects/frila-test-project/messages/3" });
    }
    if (url.includes("/rest/v1/rpc/")) return json(url.includes("notificacao_expirada") ? false : null);
    throw new Error(`URL não tratada no mock: ${url}`);
  };

  try {
    const res = await processarEnvioPush(
      new Request("http://localhost/enviar-push", {
        method: "POST",
        headers: { "x-agendador-secret": SEGREDO_TESTE, "Content-Type": "application/json" },
        body: "{}",
      }),
      {
        supabaseUrl: "http://mock-supabase",
        serviceRoleKey: "service-role-de-teste",
        agendadorSecret: SEGREDO_TESTE,
        serviceAccount: sa,
        fetchFn: mockFetch,
        fcmApiUrl: "http://mock-fcm/messages:send",
        sqlClient: criarMockSqlClient({ notificacaoExpirada: false }),
        prazoLeituraMs: 100,
      },
    );
    await res.body?.cancel();
    assertEquals(res.status, 200);
    assertEquals(enviados, [
      {
        token: "token-presa",
        title: "Seleção encerrada",
        body: "A seleção desta vaga terminou. Acesse os detalhes no app.",
      },
      {
        token: "token-prof",
        title: "Vaga fechada sem escolha",
        body: "Sua candidatura foi encerrada. Você está livre para outras vagas.",
      },
    ]);
  } finally {
    await preso.fechar();
  }
});

Deno.test("Push: renovação OAuth após 401 que trava no prazo marca como falha passageira e lote segue", async () => {
  reiniciarCacheDeToken();
  const preso = await criarServidorPreso("a resposta");
  const saBase = await gerarContaDeServicoTeste();
  const sa: FcmServiceAccount = { ...saBase, token_uri: preso.url };
  const falhas: GravarFalhaPushParams[] = [];
  let tokenChamadas = 0;
  const json = (corpo: unknown, status = 200) =>
    Promise.resolve(new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json" } }));

  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url === preso.url) {
      tokenChamadas += 1;
      if (tokenChamadas === 1) {
        return json({ access_token: "token-inicial", token_type: "Bearer", expires_in: 3600 });
      }
      return fetch(preso.url, { method: "POST", signal: init?.signal });
    }
    if (url.includes("/rest/v1/notificacao?")) {
      return json(["e8f00000-0000-4000-8000-0000000000a1", "e8f00000-0000-4000-8000-0000000000a2"].map((usuario_id, i) => ({
        id: `e8f00000-0000-4000-8000-00000000003${i + 1}`,
        usuario_id,
        tipo: "checkin",
        referencia_id: "e8f00000-0000-4000-8000-0000000000f1",
        payload: {},
        tentativas: 0,
        estado_entrega: "pendente",
      })));
    }
    if (url.includes("/rest/v1/dispositivo?")) return json([{ id: "d1", token_fcm: "token-1", plataforma: "ios" }]);
    if (url.includes("/messages:send")) return json({ error: { status: "UNAUTHENTICATED" } }, 401);
    if (url.includes("/rest/v1/rpc/")) return json(url.includes("notificacao_expirada") ? false : null);
    throw new Error(`URL não tratada no mock: ${url}`);
  };

  try {
    const res = await processarEnvioPush(
      new Request("http://localhost/enviar-push", {
        method: "POST",
        headers: { "x-agendador-secret": SEGREDO_TESTE, "Content-Type": "application/json" },
        body: "{}",
      }),
      {
        supabaseUrl: "http://mock-supabase",
        serviceRoleKey: "service-role-de-teste",
        agendadorSecret: SEGREDO_TESTE,
        serviceAccount: sa,
        fetchFn: mockFetch,
        fcmApiUrl: "http://mock-fcm/messages:send",
        sqlClient: criarMockSqlClient({ notificacaoExpirada: false, chamadasFalha: falhas }),
        prazoFcmTokenMs: 100,
      },
    );
    const corpo = await res.json();
    assertEquals(res.status, 200);
    assertEquals(tokenChamadas, 2);
    assertEquals(falhas.map((f) => [f.motivo, f.permanente]), [
      ["erro_transitorio: renovacao_oauth_falhou", false],
      ["erro_transitorio: renovacao_oauth_falhou", false],
    ]);
    assertEquals(corpo.relatorio.map((r: { status: string }) => r.status), ["pendente", "pendente"]);
  } finally {
    await preso.fechar();
  }
});


// Aparelho cuja sessão acabou não recebe; na dúvida (conferência que falha ou passa do prazo), o aviso sai.
async function enviarParaDoisAparelhos(conferencia: SqlClient["aparelhosDeSessaoEncerrada"]) {
  const sa = await gerarContaDeServicoTeste();
  const chamadasFalha: GravarFalhaPushParams[] = [];
  const enviados: string[] = [];
  const sqlClient: SqlClient = {
    ...criarMockSqlClient({ chamadasFalha }),
    aparelhosDeSessaoEncerrada: conferencia,
    reivindicarLotePendentes: () =>
      Promise.resolve([{
        id: "a2000000-0000-4000-8000-000000000001",
        usuario_id: "u2000000-0000-4000-8000-000000000001",
        tipo: "vaga",
        referencia_id: "v2000000-0000-4000-8000-000000000001",
        payload: {},
        tentativas: 0,
        estado_entrega: "pendente",
        urgente: false,
      }]),
  };
  const json = (corpo: unknown) =>
    Promise.resolve(new Response(JSON.stringify(corpo), { status: 200, headers: { "Content-Type": "application/json" } }));
  const mockFetch: typeof fetch = (input: RequestInfo | URL, init?: RequestInit) => {
    const url = input.toString();
    if (url === "http://mock-oauth/token") return json({ access_token: "token-oauth-ok", token_type: "Bearer", expires_in: 3600 });
    if (url.includes("/rest/v1/dispositivo?usuario_id=eq.")) {
      return json([
        { id: "disp-atual", token_fcm: "fcm_token_atual", plataforma: "ios" },
        { id: "disp-antigo", token_fcm: "fcm_token_antigo", plataforma: "android" },
      ]);
    }
    if (url.includes("/messages:send")) {
      enviados.push(JSON.parse(String(init?.body ?? "{}")).message.token);
      return json({ name: "projects/frila-test-project/messages/msg" });
    }
    return Promise.reject(new Error(`URL não tratada: ${url}`));
  };
  const res = await processarEnvioPush(
    new Request("http://localhost/functions/v1/enviar-push", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-agendador-secret": SEGREDO_TESTE },
      body: JSON.stringify({ origem: "fila" }),
    }),
    { serviceAccount: sa, fetchFn: mockFetch, fcmApiUrl: "http://mock-fcm/messages:send", sqlClient, prazoLeituraMs: 100 },
  );
  assertEquals(res.status, 200);
  await res.body?.cancel();
  return { enviados: enviados.sort(), falhas: chamadasFalha };
}

Deno.test("Sessão encerrada: o aparelho apontado pelo banco não recebe, e o outro recebe", async () => {
  const { enviados } = await enviarParaDoisAparelhos(() => Promise.resolve(["disp-antigo"]));
  assertEquals(enviados, ["fcm_token_atual"]);
});

Deno.test("Sessão encerrada: conferência que falha manda para todos", async () => {
  const { enviados } = await enviarParaDoisAparelhos(() => Promise.reject(new Error("banco fora")));
  assertEquals(enviados, ["fcm_token_antigo", "fcm_token_atual"]);
});

Deno.test("Sessão encerrada: conferência que passa do prazo manda para todos", async () => {
  let soltar: (ids: string[]) => void = () => {};
  const { enviados } = await enviarParaDoisAparelhos(() => new Promise((resolver) => (soltar = resolver)));
  soltar(["disp-antigo"]);
  assertEquals(enviados, ["fcm_token_antigo", "fcm_token_atual"]);
});

Deno.test("Sessão encerrada: sem aparelho de sessão aberta, o aviso termina em sem_dispositivo", async () => {
  const { enviados, falhas } = await enviarParaDoisAparelhos(() => Promise.resolve(["disp-antigo", "disp-atual"]));
  assertEquals(enviados, []);
  assertEquals(falhas.map((f) => [f.motivo, f.permanente]), [["sem_dispositivo", true]]);
});
