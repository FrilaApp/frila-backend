// Validação antecipada de CPF/CNPJ na Edge Function. O banco repete a mesma
// normalização e validação como autoridade antes de calcular o HMAC.
export function normalizarDocumentoFiscal(valor: unknown): string | null {
  if (typeof valor !== "string") return null;
  const normalizado = valor.replace(/[.\-/ ]/g, "").toUpperCase();
  if (!/^(?:[0-9]{11}|[0-9A-Z]{12}[0-9]{2})$/.test(normalizado)) return null;
  if (/^(.)\1+$/.test(normalizado)) return null;

  const digitos = Array.from(normalizado, (caractere) => caractere.charCodeAt(0) - 48);
  const calcularDv = (valores: number[], pesos: number[]): number => {
    const resto = valores.reduce((soma, valor, indice) => soma + valor * pesos[indice], 0) % 11;
    return resto < 2 ? 0 : 11 - resto;
  };

  if (normalizado.length === 11) {
    const primeiro = calcularDv(digitos.slice(0, 9), [10, 9, 8, 7, 6, 5, 4, 3, 2]);
    const segundo = calcularDv([...digitos.slice(0, 9), primeiro], [11, 10, 9, 8, 7, 6, 5, 4, 3, 2]);
    return digitos[9] === primeiro && digitos[10] === segundo ? normalizado : null;
  }

  const primeiro = calcularDv(digitos.slice(0, 12), [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]);
  const segundo = calcularDv([...digitos.slice(0, 12), primeiro], [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]);
  return digitos[12] === primeiro && digitos[13] === segundo ? normalizado : null;
}

/** O número reservado para teste: a família de noves que não passa na validação, a mesma que a lista do banco aceita. */
export function normalizarDocumentoDeTeste(valor: unknown): string | null {
  if (typeof valor !== "string") return null;
  const normalizado = valor.replace(/[.\-/ ]/g, "").toUpperCase();
  if (!/^(?:9{9}[0-9]{2}|9{12}[0-9]{2})$/.test(normalizado)) return null;
  return normalizarDocumentoFiscal(normalizado) ? null : normalizado;
}
