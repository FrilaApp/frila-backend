// O Auth grava a senha e a resposta não chega: a função conclui na hora, se dá para saber, ou no pedido seguinte.
//
// `Mundo` imita o Auth e o banco com estado: a senha da conta, a troca aberta, a pendência e os outros aparelhos. O pedido roda de
// verdade contra ele, então cada teste olha o resultado final, e não só o que foi chamado.
import { assertEquals } from "jsr:@std/assert@1.0.19";
import { type DefinirSenhaDb, tratarDefinirSenha } from "./index.ts";

type Falha = "atrasada_entra_e_nao_responde" | "429" | "401" | "weak_password" | "validation_failed" | "reauthentication_needed" | "grava_e_nao_responde" | "nao_grava_e_nao_responde" | "grava_depois_e_nao_responde" | "grava_e_504" | "nao_grava_e_500";

class Mundo {
  senha = "SenhaAntiga1!";
  antes: string | null = null;
  pendencia = true;
  outrosAparelhos = 2;
  falhas: Falha[] = [];
  falhasDoBanco = new Set<keyof DefinirSenhaDb>();
  puts = 0;
  atrasada: string | null = null;
  renovacaoCai = false;

  db: DefinirSenhaDb = {
    verificarSessaoOnline: () => Promise.resolve(true),
    abrirTrocaDeSenha: () => {
      this.talvezCaia("abrirTrocaDeSenha");
      const abertaAgora = this.antes === null;
      this.antes ??= this.senha;
      return Promise.resolve({ impressao: this.senha, abertaAgora });
    },
    desistirDaTrocaDeSenha: (_id, impressao) => {
      this.talvezCaia("desistirDaTrocaDeSenha");
      if (this.antes === impressao) this.antes = null;
      return Promise.resolve();
    },
    senhaMudouDesde: (_id, impressao) => {
      this.talvezCaia("senhaMudouDesde");
      return Promise.resolve(this.senha !== impressao);
    },
    senhaMudouNaTroca: () => {
      this.talvezCaia("senhaMudouNaTroca");
      return Promise.resolve(this.antes !== null && this.antes !== this.senha);
    },
    concluirDefinicaoSenha: () => {
      this.talvezCaia("concluirDefinicaoSenha");
      const dispositivos_revogados = this.outrosAparelhos;
      this.antes = null;
      this.pendencia = false;
      this.outrosAparelhos = 0;
      return Promise.resolve({ dispositivos_revogados });
    },
  };

  private talvezCaia(nome: keyof DefinirSenhaDb) {
    if (this.falhasDoBanco.delete(nome)) throw new Error(`banco fora: ${nome}`);
  }

  fetchFn: typeof fetch = (url, init) => {
    if (String(url).includes("/token")) {
      return this.renovacaoCai ? Promise.reject(new TypeError("rede")) : Promise.resolve(new Response("{}", { status: 400 }));
    }
    if ((init?.method ?? "GET") === "GET") return Promise.resolve(Response.json({ id: "user-1" }));
    this.puts++;
    const nova = JSON.parse(String(init?.body)).password as string;
    const falha = this.falhas.shift();
    if (falha === "nao_grava_e_500") return Promise.resolve(new Response("{}", { status: 500 }));
    if (falha === "429" || falha === "401") return Promise.resolve(new Response("{}", { status: Number(falha) }));
    if (falha === "weak_password" || falha === "validation_failed" || falha === "reauthentication_needed") {
      return Promise.resolve(Response.json({ code: 422, error_code: falha }, { status: 422 }));
    }
    if (falha === "atrasada_entra_e_nao_responde") this.authTermina();
    if (falha === "grava_depois_e_nao_responde") this.atrasada = nova;
    if (falha === "grava_e_nao_responde" || falha === "grava_e_504") this.senha = nova;
    if (falha === "grava_e_504") return Promise.resolve(new Response("{}", { status: 504 }));
    if (falha) {
      return new Promise((_ok, erro) => init!.signal!.addEventListener("abort", () => erro(init!.signal!.reason), { once: true }));
    }
    if (nova === this.senha) return Promise.resolve(Response.json({ code: 422, error_code: "same_password" }, { status: 422 }));
    this.senha = nova;
    return Promise.resolve(Response.json({ id: "user-1" }));
  };

  /** A gravação que o Auth ainda estava fazendo quando a função desistiu de esperar. */
  authTermina() {
    this.senha = this.atrasada ?? this.senha;
  }

  async pedir(nova_senha: string, extra: Record<string, unknown> = {}) {
    const res = await tratarDefinirSenha(
      new Request("https://local/functions/v1/definir-senha", {
        method: "POST",
        headers: { "Content-Type": "application/json", "Authorization": "Bearer a.e30.c" },
        body: JSON.stringify({ nova_senha, ...extra }),
      }),
      { supabaseUrl: "https://proj.supabase.co", anonKey: "anon-test", timeoutMs: 20, fetchFn: this.fetchFn, db: this.db },
    );
    const corpo = await res.json();
    return { status: res.status, code: corpo.code ?? null, details: corpo.details ?? null, revogados: corpo.dispositivos_revogados ?? null };
  }

  get fim() {
    return { senha: this.senha, pendencia: this.pendencia, outrosAparelhos: this.outrosAparelhos, trocaAberta: this.antes !== null };
  }
}

const NOVA = "NovaSenhaForte123!";
const OK = { status: 200, code: null, details: null, revogados: 2 };
const DE_NOVO = { status: 503, code: "indisponivel", details: null, revogados: null };
const CONCLUIDA = { senha: NOVA, pendencia: false, outrosAparelhos: 0, trocaAberta: false };

for (const falha of ["grava_e_nao_responde", "grava_e_504"] as const) {
  Deno.test(`definir-senha: ${falha}: a senha entrou, então a função conclui e responde 200`, async () => {
    const m = new Mundo();
    m.falhas = [falha];
    assertEquals(await m.pedir(NOVA), OK);
    assertEquals(m.fim, CONCLUIDA);
  });
}

Deno.test("definir-senha: o Auth grava depois do prazo: 503 agora, e o segundo pedido com a mesma senha conclui em vez de senha_igual", async () => {
  const m = new Mundo();
  m.falhas = ["grava_depois_e_nao_responde"];
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  assertEquals(m.fim, { senha: "SenhaAntiga1!", pendencia: true, outrosAparelhos: 2, trocaAberta: true });
  m.authTermina();
  assertEquals(await m.pedir(NOVA), OK);
  assertEquals(m.fim, CONCLUIDA);
  assertEquals(m.puts, 2);
});

for (const falha of ["nao_grava_e_nao_responde", "nao_grava_e_500"] as const) {
  Deno.test(`definir-senha: ${falha}: 503, e o segundo pedido troca e conclui`, async () => {
    const m = new Mundo();
    m.falhas = [falha];
    assertEquals(await m.pedir(NOVA), DE_NOVO);
    assertEquals(m.fim.senha, "SenhaAntiga1!");
    assertEquals(await m.pedir(NOVA), OK);
    assertEquals(m.fim, CONCLUIDA);
  });
}

Deno.test("definir-senha: duas tentativas sem resposta e a senha entra: a terceira ainda conclui", async () => {
  const m = new Mundo();
  m.falhas = ["nao_grava_e_nao_responde", "grava_depois_e_nao_responde"];
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  m.authTermina();
  assertEquals(await m.pedir(NOVA), OK);
  assertEquals(m.fim, CONCLUIDA);
});

Deno.test("definir-senha: a senha que a conta já tem continua sendo senha_igual, também depois de uma tentativa que não entrou", async () => {
  const m = new Mundo();
  const igual = { status: 422, code: "senha_igual", details: "nova_senha", revogados: null };
  assertEquals(await m.pedir("SenhaAntiga1!"), igual);
  m.falhas = ["nao_grava_e_nao_responde"];
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  assertEquals(await m.pedir("SenhaAntiga1!"), igual);
  assertEquals([m.fim.pendencia, m.fim.outrosAparelhos], [true, 2], "nada foi revogado");
});

Deno.test("definir-senha: concluída a troca, repetir a senha volta a ser senha_igual", async () => {
  const m = new Mundo();
  assertEquals(await m.pedir(NOVA), OK);
  assertEquals((await m.pedir(NOVA)).code, "senha_igual");
});

Deno.test("definir-senha: a senha entra e o banco cai ao concluir: 503, e o segundo pedido conclui", async () => {
  const m = new Mundo();
  m.falhasDoBanco.add("concluirDefinicaoSenha");
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  assertEquals(await m.pedir(NOVA), OK);
  assertEquals(m.fim, CONCLUIDA);
});

Deno.test("definir-senha: sem conseguir abrir a troca, a senha nem é pedida ao Auth", async () => {
  const m = new Mundo();
  m.falhasDoBanco.add("abrirTrocaDeSenha");
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  assertEquals(m.puts, 0);
});

Deno.test("definir-senha: o banco cai na conferência: 503, sem dizer que a senha é igual", async () => {
  const m = new Mundo();
  m.falhas = ["grava_e_nao_responde"];
  m.falhasDoBanco.add("senhaMudouDesde");
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  m.falhasDoBanco.add("senhaMudouNaTroca");
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  assertEquals(await m.pedir(NOVA), OK);
  assertEquals(m.fim, CONCLUIDA);
});

Deno.test("definir-senha: a troca concluída responde 200 mesmo se a renovação da sessão cair", async () => {
  const m = new Mundo();
  m.renovacaoCai = true;
  assertEquals(await m.pedir(NOVA, { refresh_token: "rt" }), OK);
  assertEquals(m.fim, CONCLUIDA);
});

// ── A senha que entrou não é a deste pedido ─────────────────────────────────────
const OUTRA = "OutraSenhaForte456!";

Deno.test("definir-senha: a 1ª senha entra atrasada, a 2ª não é gravada e não tem resposta: 503, e nada é concluído com a senha errada", async () => {
  for (const falha of ["nao_grava_e_nao_responde", "nao_grava_e_500"] as const) {
    const m = new Mundo();
    m.falhas = ["grava_depois_e_nao_responde"];
    assertEquals(await m.pedir(NOVA), DE_NOVO);
    m.authTermina();
    m.falhas = [falha];
    assertEquals(await m.pedir(OUTRA), DE_NOVO, falha);
    assertEquals(m.fim, { senha: NOVA, pendencia: true, outrosAparelhos: 2, trocaAberta: true }, falha);
    // Repetir a 2ª troca de verdade; a conta termina com a senha que a pessoa pediu por último.
    assertEquals(await m.pedir(OUTRA), OK, falha);
    assertEquals(m.fim, { ...CONCLUIDA, senha: OUTRA }, falha);
  }
});

Deno.test("definir-senha: a 1ª senha entra DURANTE a 2ª, que não tem resposta: o 200 só sai com a senha deste pedido valendo", async () => {
  const m = new Mundo();
  m.falhas = ["grava_depois_e_nao_responde"];
  assertEquals(await m.pedir(NOVA), DE_NOVO);
  m.falhas = ["atrasada_entra_e_nao_responde"];
  assertEquals(await m.pedir(OUTRA), OK);
  assertEquals(m.fim, { ...CONCLUIDA, senha: OUTRA });
});

Deno.test("definir-senha: a senha mudou e a confirmação do Auth não chega ou é recusada: 503, sem concluir", async () => {
  for (const segunda of ["nao_grava_e_nao_responde", "nao_grava_e_500", "429", "401"] as const) {
    const m = new Mundo();
    m.falhas = ["grava_e_nao_responde", segunda];
    assertEquals(await m.pedir(NOVA), DE_NOVO, segunda);
    assertEquals(m.fim, { senha: NOVA, pendencia: true, outrosAparelhos: 2, trocaAberta: true }, segunda);
    assertEquals(await m.pedir(NOVA), OK, segunda);
    assertEquals(m.fim, CONCLUIDA, segunda);
  }
});

// ── A troca que o Auth recusou não fica aberta ──────────────────────────────────
const RECUSAS = [["429", 429, "limite_excedido"], ["401", 401, "nao_autenticado"], ["reauthentication_needed", 401, "reautenticacao_necessaria"], [
  "weak_password",
  422,
  "senha_fraca",
], ["validation_failed", 422, "campo_invalido"]] as const;

for (const [falha, status, code] of RECUSAS) {
  Deno.test(`definir-senha: recusa ${falha}: a troca deste pedido é fechada; a de um pedido anterior sem desfecho fica`, async () => {
    const m = new Mundo();
    m.falhas = [falha];
    const r = await m.pedir(NOVA);
    assertEquals([r.status, r.code], [status, code]);
    assertEquals(m.fim.trocaAberta, false);

    m.falhas = ["grava_depois_e_nao_responde", falha];
    assertEquals(await m.pedir(NOVA), DE_NOVO);
    assertEquals((await m.pedir(NOVA)).code, code);
    assertEquals(m.fim.trocaAberta, true);
    m.authTermina();
    assertEquals(await m.pedir(NOVA), OK, "a senha que entrou atrasada ainda é concluída");
    assertEquals(m.fim, CONCLUIDA);
  });
}

Deno.test("definir-senha: senha_igual fecha a troca deste pedido, e o banco fora ao fechar não muda a resposta", async () => {
  const m = new Mundo();
  assertEquals((await m.pedir("SenhaAntiga1!")).code, "senha_igual");
  assertEquals(m.fim.trocaAberta, false);
  m.falhasDoBanco.add("desistirDaTrocaDeSenha");
  assertEquals((await m.pedir("SenhaAntiga1!")).code, "senha_igual");
});
