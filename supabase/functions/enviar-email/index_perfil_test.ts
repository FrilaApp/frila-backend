// A retirada de texto do perfil diz a quem publicou o que saiu, com o nome que aparece na tela.
//
//   deno test --allow-all supabase/functions/enviar-email/

import "./test_setup.ts";
import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@1.0.19";
import { decisaoSobreConteudo, type PedacosDoPerfil } from "./modelos.ts";

const base = { modelo: "retirado", para: "x@frila.test", conteudo: "texto_perfil", regra: "discriminacao", motivo: "Motivo sintético" };
const texto = (pedacos?: PedacosDoPerfil) => decisaoSobreConteudo({ ...base, pedacos })?.texto;

Deno.test("retirada no perfil: o texto aprovado", () => {
  assertStringIncludes(
    texto({ apresentacao: true })!,
    "A equipe analisou e retirou do ar a apresentação do seu perfil. Motivo: Motivo sintético. Pelas Regras da Comunidade, é proibido " +
      "discriminar por sexo, origem, raça, cor, idade, deficiência, estado civil, situação familiar, religião, orientação sexual ou aparência física. " +
      "O resto do seu perfil não mudou. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.",
  );
});

Deno.test("retirada no perfil: a lista com os nomes da tela", () => {
  assertStringIncludes(texto({ cursos: 1 })!, "retirou do ar um curso do seu perfil.");
  assertStringIncludes(texto({ servicos: ["Garçom"] })!, "retirou do ar a descrição do serviço de Garçom do seu perfil.");
  assertStringIncludes(
    texto({ apresentacao: true, onde_trabalhei: true, cursos: 2, servicos: ["Garçom", "Copeiro"] })!,
    "retirou do ar a apresentação, o texto de “Onde já trabalhei”, 2 cursos, a descrição do serviço de Garçom e a descrição do serviço de Copeiro do seu perfil.",
  );
});

Deno.test("retirada no perfil: lista vazia", () => {
  assertEquals(decisaoSobreConteudo({ ...base, pedacos: { apresentacao: false, cursos: 0, servicos: [] } }), null);
});

Deno.test("retirada no perfil: outro formato", () => {
  const t = texto()!;
  assertStringIncludes(t, "A equipe analisou e retirou do ar o texto do seu perfil.");
  assert(!t.includes("O resto do seu perfil"));
});

Deno.test("retirada no perfil: a frase sobre o resto", () => {
  assertStringIncludes(
    texto({ cursos: 1, voltou_o_resto: true })!,
    "O resto do texto voltou a aparecer no seu perfil, menos o que você já tinha trocado ou apagado. Se você discorda,",
  );
  assert(!texto({ cursos: 1, voltou_o_resto: true })!.includes("não mudou"));
});

Deno.test("retirada no perfil: a quem denunciou", () => {
  const d = { modelo: "denuncia_retirado", para: "x@frila.test", protocolo: "abcdef12-0000-4000-8000-000000000001", motivo: "Motivo sintético" };
  assertStringIncludes(
    decisaoSobreConteudo({ ...d, parte: true })!.texto,
    "e retirou do ar a parte do texto que descumpre as Regras da Comunidade. Motivo: Motivo sintético. Se você discorda de algo nesta decisão,",
  );
  assertStringIncludes(decisaoSobreConteudo(d)!.texto, "e retirou o conteúdo do ar. Motivo: Motivo sintético.");
});

Deno.test("manter texto do perfil: as respostas a quem denunciou", () => {
  const d = { para: "x@frila.test", protocolo: "abcdef12-0000-4000-8000-000000000001", motivo: "Motivo sintético" };
  const corpo = (modelo: string) => decisaoSobreConteudo({ ...d, modelo })!.texto;
  for (const [modelo, verbo] of [["denuncia_texto_mudou", "mudou"], ["denuncia_texto_talvez", "pode ter mudado"]]) {
    assertStringIncludes(
      corpo(modelo),
      `O texto do perfil ${verbo} depois da denúncia, e a análise foi feita sobre o que está no ar hoje. Ele não descumpre as Regras da Comunidade ` +
        "e continua no ar. Motivo: Motivo sintético. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail. " +
        "Se o texto que você viu era outro, conte o que ele dizia.",
    );
  }
  assertStringIncludes(
    decisaoSobreConteudo({ ...d, motivo: undefined, modelo: "denuncia_sem_texto" })!.texto,
    "O texto que você apontou não está mais no perfil, por isso não há o que retirar. Se ele voltar a aparecer, denuncie de novo. " +
      "Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.",
  );
});
