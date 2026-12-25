// Lê um JPEG e devolve a cópia sem metadados. Usado pela moderar-midia, antes de guardar ou enviar, e pela ler-midia, antes de
// mostrar o arquivo enviado a quem da equipe decide a foto.

export type ResultadoJpeg =
  | { ok: true; largura: number; altura: number; sanitizado: Uint8Array }
  | { ok: false; motivo: "formato_invalido" };

/** SOF0 (baseline) e SOF2 (progressivo): os únicos formatos que aceitamos e decodificamos. */
const SOF_ACEITOS = new Set([0xc0, 0xc2]);

function ehMarcadorSof(m: number): boolean {
  // C4 = DHT, C8 = JPG reservado, CC = DAC: ocupam a faixa mas não são quadros.
  return m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc;
}

/** APP1 (EXIF, GPS, XMP), APP13 (IPTC/Photoshop) e COM (comentário livre). */
function ehMetadadoRemovivel(m: number): boolean {
  return m === 0xe1 || m === 0xed || m === 0xfe;
}

export function temMagicBytesJpeg(b: Uint8Array): boolean {
  return b.length >= 4 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff;
}

/**
 * Percorre os segmentos do JPEG, devolve largura e altura do SOF e uma cópia sem metadados.
 * Estrutura quebrada, SOF ausente ou de outro tipo, e arquivo sem EOI são `formato_invalido`:
 * não há como afirmar que o que sobraria é uma imagem segura.
 */
export function sanitizarJpeg(b: Uint8Array): ResultadoJpeg {
  const invalido: ResultadoJpeg = { ok: false, motivo: "formato_invalido" };
  if (!temMagicBytesJpeg(b)) return invalido;

  const n = b.length;
  const partes: Uint8Array[] = [b.subarray(0, 2)];
  let i = 2;
  let dimensoes: { largura: number; altura: number } | null = null;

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
    if (m === 0x01 || (m >= 0xd0 && m <= 0xd7)) { // marcadores sem corpo
      partes.push(Uint8Array.of(0xff, m));
      continue;
    }

    if (i + 2 > n) return invalido;
    const tamanho = (b[i] << 8) | b[i + 1];
    if (tamanho < 2 || i + tamanho > n) return invalido;
    const corpo = b.subarray(i + 2, i + tamanho);
    const fimSegmento = i + tamanho;

    if (ehMarcadorSof(m)) {
      if (!SOF_ACEITOS.has(m) || dimensoes || corpo.length < 6) return invalido;
      dimensoes = { altura: (corpo[1] << 8) | corpo[2], largura: (corpo[3] << 8) | corpo[4] };
    }

    if (!ehMetadadoRemovivel(m)) {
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
      partes.push(b.subarray(inicio, i));
    }
  }

  if (!dimensoes) return invalido;
  const total = partes.reduce((soma, p) => soma + p.length, 0);
  const sanitizado = new Uint8Array(total);
  let pos = 0;
  for (const p of partes) {
    sanitizado.set(p, pos);
    pos += p.length;
  }
  return { ok: true, largura: dimensoes.largura, altura: dimensoes.altura, sanitizado };
}
