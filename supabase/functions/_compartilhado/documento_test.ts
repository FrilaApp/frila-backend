import { assertEquals } from "jsr:@std/assert@1.0.19";
import { normalizarDocumentoFiscal } from "./documento.ts";

Deno.test("documento: normaliza máscaras permitidas e CNPJ alfanumérico oficial", () => {
  assertEquals(normalizarDocumentoFiscal("12.abc.345/01de-35"), "12ABC34501DE35");
});

Deno.test("documento: aceita CPF válido e recusa DV incorreto", () => {
  assertEquals(normalizarDocumentoFiscal("529.982.247-25"), "52998224725");
  assertEquals(normalizarDocumentoFiscal("529.982.247-24"), null);
});

Deno.test("documento: recusa símbolos que o HMAC apagaria, controles e formatos inválidos", () => {
  for (const entrada of [
    "529.982.247-25@",
    "529_982_247_25",
    "529+982+247+25",
    "529.982.247-25\n",
    "5299822472A",
    "12ABC34501DE3A",
    "00000000000",
    "AAAAAAAAAAAAAA",
  ]) {
    assertEquals(normalizarDocumentoFiscal(entrada), null, entrada);
  }
});
