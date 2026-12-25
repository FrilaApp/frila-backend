// Lê um JPEG e devolve a cópia só com o que a imagem precisa. Usado pela moderar-midia, antes de guardar ou enviar, e pela
// ler-midia, antes de mostrar o arquivo enviado a quem da equipe decide a foto.

export type ResultadoJpeg =
  | { ok: true; largura: number; altura: number; sanitizado: Uint8Array }
  | { ok: false; motivo: "formato_invalido" };

/** SOF0 (baseline) e SOF2 (progressivo): os únicos formatos que aceitamos e decodificamos. */
const SOF_ACEITOS = new Set([0xc0, 0xc2]);

function ehMarcadorSof(m: number): boolean {
  // C4 = DHT, C8 = JPG reservado, CC = DAC: ocupam a faixa mas não são quadros.
  return m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc;
}

const comeca = (corpo: Uint8Array, texto: string) => corpo.length >= texto.length && [...texto].every((c, i) => corpo[i] === c.charCodeAt(0));

/**
 * O que a imagem precisa para abrir igual: os quadros, as tabelas (DHT, DQT, DRI), as varreduras, o perfil de cor (APP2 ICC) e o
 * APP14 da Adobe, que diz como ler as cores. Todo o resto pode levar dado de quem tirou a foto, ou uma miniatura dela, e sai.
 */
function ehNecessario(m: number, corpo: Uint8Array): boolean {
  if (SOF_ACEITOS.has(m) || m === 0xc4 || m === 0xdb || m === 0xdd || m === 0xda) return true;
  if (m === 0xe2) return comeca(corpo, "ICC_PROFILE\0");
  return m === 0xee && comeca(corpo, "Adobe");
}

export function temMagicBytesJpeg(b: Uint8Array): boolean {
  return b.length >= 4 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff;
}

/**
 * Percorre os segmentos do JPEG, devolve largura e altura do SOF e uma cópia só com o que a imagem precisa.
 * Estrutura quebrada, SOF ausente ou de outro tipo, quadro sem imagem e arquivo sem EOI são `formato_invalido`:
 * não há como afirmar que o que sobraria é uma imagem segura.
 */
export function sanitizarJpeg(b: Uint8Array): ResultadoJpeg {
  const invalido: ResultadoJpeg = { ok: false, motivo: "formato_invalido" };
  if (!temMagicBytesJpeg(b)) return invalido;

  const n = b.length;
  const partes: Uint8Array[] = [b.subarray(0, 2)];
  let i = 2;
  let dimensoes: { largura: number; altura: number } | null = null;
  let temImagem = false;

  while (true) {
    if (i >= n || b[i] !== 0xff) return invalido;
    while (i < n && b[i] === 0xff) i++; // bytes de preenchimento antes do marcador
    if (i >= n) return invalido;
    const m = b[i];
    i++;

    if (m === 0x00 || m === 0xd8) return invalido;
    if (m === 0xd9) { // EOI: o que vier depois é descartado
      if (!dimensoes) return invalido;
      partes.push(Uint8Array.of(0xff, 0xd9));
      break;
    }
    // Marcadores sem corpo fora de uma varredura não fazem parte da imagem.
    if (m === 0x01 || (m >= 0xd0 && m <= 0xd7)) continue;

    if (i + 2 > n) return invalido;
    const tamanho = (b[i] << 8) | b[i + 1];
    if (tamanho < 2 || i + tamanho > n) return invalido;
    const corpo = b.subarray(i + 2, i + tamanho);
    const fimSegmento = i + tamanho;

    if (ehMarcadorSof(m)) {
      if (!SOF_ACEITOS.has(m) || dimensoes || corpo.length < 6) return invalido;
      dimensoes = { altura: (corpo[1] << 8) | corpo[2], largura: (corpo[3] << 8) | corpo[4] };
    }

    if (ehNecessario(m, corpo)) {
      partes.push(Uint8Array.of(0xff, m), b.subarray(i, fimSegmento));
    }
    i = fimSegmento;

    if (m === 0xda) { // SOS: segue o dado entropy-coded até o próximo marcador de verdade
      if (!dimensoes) return invalido;
      const inicio = i;
      while (i < n) {
        if (b[i] !== 0xff) { i++; continue; }
        const proximo = i + 1 < n ? b[i + 1] : -1;
        if (proximo === -1) return invalido;
        if (proximo === 0x00 || (proximo >= 0xd0 && proximo <= 0xd7)) { i += 2; continue; }
        if (proximo === 0xff) { i++; continue; }
        break;
      }
      if (i >= n) return invalido;
      if (i > inicio) {
        partes.push(b.subarray(inicio, i));
        temImagem = true;
      }
    }
  }

  if (!dimensoes || !temImagem) return invalido;
  const total = partes.reduce((soma, p) => soma + p.length, 0);
  const sanitizado = new Uint8Array(total);
  let pos = 0;
  for (const p of partes) {
    sanitizado.set(p, pos);
    pos += p.length;
  }
  return { ok: true, largura: dimensoes.largura, altura: dimensoes.altura, sanitizado };
}
