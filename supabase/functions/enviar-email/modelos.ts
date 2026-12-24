// Os modelos de e-mail transacional (cartão 7yq1flLG).
//
// ── De onde sai este texto, e o que ainda falta ───────────────────────────────
//
// O cartão depende de *S1 · Design + Produto · Modelos de e-mail*, que ainda não
// entregou. O que está aqui é o conteúdo que o próprio cartão descreve — protocolo,
// categoria e prazo —, escrito no tom dos textos de push já aprovados, e nada além. É a
// mesma escolha que o `enviar-push` fez enquanto a planilha de notificações não existia:
// texto que cumpre a regra agora, num arquivo só, para o design trocar as palavras sem
// tocar em lógica nenhuma.
//
// ── O que nenhum destes modelos leva ─────────────────────────────────────────
//
// O relato, o nome de quem denunciou, o nome de quem foi denunciado e o endereço da
// outra parte. O e-mail da equipe leva protocolo, categoria e prazo; quem lê abre a
// ocorrência pelo protocolo. O motivo para isso não é pudor: tudo que entra no corpo de
// um e-mail é copiado para os logs do provedor, que estão fora do alcance da retenção
// da RF25 e da anonimização (RN15).

export interface DadosDaOcorrencia {
  ocorrencia_id: string;
  tipo: string;
  motivo: string;
  criada_em: string;
  prazo_resposta_ate: string;
  alvo_tipo?: string | null;
  // Só na denúncia de motivo com prazo em lei (0.2.139): até quando decidir, e se o conteúdo já saiu do ar.
  decidir_ate?: string;
  conteudo_oculto?: boolean;
}

export interface Mensagem {
  assunto: string;
  texto: string;
}

// O protocolo é o id da ocorrência, como o contrato define em `Protocolo`. No assunto
// vai o prefixo, que é o que cabe numa lista de caixa de entrada; o corpo leva o id
// inteiro, que é o que a pessoa cola de volta quando responde.
export function protocoloCurto(ocorrenciaId: string): string {
  return ocorrenciaId.replace(/-/g, "").slice(0, 8).toUpperCase();
}

// Data no formato de quem lê, no fuso de Brasília. O prazo vem do banco como `date`
// (`2026-10-06`), já calculado em dias úteis por `privado.prazo_de_resposta`; formatá-lo
// com `new Date()` o jogaria para o dia anterior em UTC−3.
export function formatarData(iso: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(iso);
  if (!m) return iso;
  return `${m[3]}/${m[2]}/${m[1]}`;
}

const EM_BRASILIA = new Intl.DateTimeFormat("pt-BR", {
  timeZone: "America/Sao_Paulo",
  day: "2-digit",
  month: "2-digit",
  year: "numeric",
  hour: "2-digit",
  minute: "2-digit",
  hourCycle: "h23",
});

// Dia e hora de um instante, em Brasília: `29/09/2026 às 11:00`. `horasDepois` soma horas antes de escrever.
export function formatarInstante(iso: string, horasDepois = 0): string {
  const instante = new Date(iso);
  if (Number.isNaN(instante.getTime())) return formatarData(iso);
  instante.setTime(instante.getTime() + horasDepois * 3_600_000);
  const p = Object.fromEntries(EM_BRASILIA.formatToParts(instante).map((x) => [x.type, x.value]));
  return `${p.day}/${p.month}/${p.year} às ${p.hour}:${p.minute}`;
}

const CATEGORIAS: Record<string, string> = {
  assedio: "Assédio",
  discriminacao: "Discriminação",
  risco_seguranca: "Risco à segurança",
  outro: "Outro",
  conteudo_intimo: "Imagem ou texto íntimo sem autorização",
  violencia_mulher: "Violência contra a mulher",
};

// A categoria é um valor do enum `motivo_denuncia`. Um motivo que não seja do enum — a
// contestação e o suporte gravam texto livre em `motivo` — não é interpolado: viraria
// texto de outra pessoa dentro do assunto de um e-mail.
export function categoria(motivo: string): string {
  return CATEGORIAS[motivo] ?? "Não classificado";
}

const ASSINATURA = "Equipe Frila\nfrilabr.com";

// ── Denúncia (RF26, RN13) ─────────────────────────────────────────────────────

// O prazo de `privado.denuncia_decidir_ate`, em horas desde a abertura: 2, 6 ou 24. Nulo nos motivos sem prazo em lei.
function horasDoPrazoEmLei(d: DadosDaOcorrencia): number | null {
  if (!d.decidir_ate) return null;
  const horas = Math.round((Date.parse(d.decidir_ate) - Date.parse(d.criada_em)) / 3_600_000);
  return Number.isFinite(horas) ? horas : null;
}

// Fora dos motivos com prazo em lei, o prazo segue `privado.denuncia_prazo_ate`: 24 horas, menos o motivo `outro` sem foto, que
// tem 5 dias úteis. O modelo não sabe se há foto; em `outro`, diz os dois. Motivo desconhecido vale 24 horas.
export function denunciaParaEquipe(d: DadosDaOcorrencia): Mensagem {
  const curto = protocoloCurto(d.ocorrencia_id);
  const dependeDaFoto = d.motivo === "outro";
  const horas = horasDoPrazoEmLei(d) ?? 24;
  const limite = formatarInstante(d.criada_em, horas);
  const alvo = d.alvo_tipo === "estabelecimento"
    ? "um estabelecimento"
    : d.alvo_tipo === "profissional"
    ? "um profissional"
    : "a outra parte";

  return {
    assunto: dependeDaFoto
      ? `[Frila] Denúncia ${curto} · até 24 horas com foto, 5 dias úteis sem foto`
      : `[Frila] Denúncia ${curto} · responder em até ${horas} horas`,
    texto: [
      `Uma denúncia foi registrada contra ${alvo}.`,
      "",
      `Protocolo: ${d.ocorrencia_id}`,
      `Categoria: ${categoria(d.motivo)}`,
      `Aberta em: ${formatarInstante(d.criada_em)} (horário de Brasília)`,
      ...(dependeDaFoto
        ? [
          `Prazo: com foto, até 24 horas da abertura (${limite}); sem foto, até 5 dias úteis`,
          "Abra a ocorrência hoje para ver se há foto.",
        ]
        : [`Prazo: até ${horas} horas da abertura (${limite})`]),
      ...(d.conteudo_oculto === undefined ? [] : [d.conteudo_oculto ? "O conteúdo já saiu do ar." : "Nada saiu do ar sozinho."]),
      "",
      "O relato não vai por e-mail. Abra a ocorrência pelo protocolo para lê-lo.",
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

// Sem data de resposta: o prazo é de 24 horas ou de 5 dias úteis conforme o motivo e a foto, e o modelo não sabe se há foto.
export function denunciaParaAutor(d: DadosDaOcorrencia): Mensagem {
  const curto = protocoloCurto(d.ocorrencia_id);
  const horas = horasDoPrazoEmLei(d);

  // Motivo com prazo em lei: o texto T11 de frila-docs, juridico/textos-da-denuncia-urgente.md. O link para acompanhar entra com a página dele.
  if (horas !== null) {
    return {
      assunto: `Recebemos sua denúncia · protocolo ${curto}`,
      texto: [
        `Recebemos a sua denúncia, protocolo ${d.ocorrencia_id}. ` +
        (d.conteudo_oculto
          ? `O conteúdo já saiu do ar, e uma pessoa da equipe decide em até ${horas} horas. `
          : `A equipe já foi avisada e responde em até ${horas} horas. `) +
        "Não contamos a quem publicou quem fez a denúncia.",
        "",
        "Em perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.",
        "",
        ASSINATURA,
      ].join("\n"),
    };
  }

  return {
    assunto: `Recebemos sua denúncia · protocolo ${curto}`,
    texto: [
      "Recebemos sua denúncia e ela já está com a Equipe Frila.",
      "",
      `Protocolo: ${d.ocorrencia_id}`,
      "",
      "Analisamos em até 24 horas as denúncias de foto, de risco à segurança, de assédio e de discriminação; as demais, em até 5 dias úteis. Guarde o protocolo: é por ele que acompanhamos o caso.",
      "",
      "Se você estiver em risco imediato, procure a autoridade policial. O Frila não",
      "substitui esse atendimento.",
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

// ── Contestação de suspensão (RF24) ───────────────────────────────────────────
//
// A RPC `contestar_suspensao` é do cartão BsXIZHOw e ainda não entrou. Os modelos ficam
// aqui porque o pedido de e-mail é o mesmo — uma ocorrência de outro `tipo` na mesma
// fila — e porque um consumidor que não reconhece o tipo arquivaria o pedido em
// silêncio. Chegando a RPC, a contestação já sai.

export function contestacaoParaEquipe(d: DadosDaOcorrencia): Mensagem {
  const curto = protocoloCurto(d.ocorrencia_id);
  const prazo = formatarData(d.prazo_resposta_ate);

  return {
    assunto: `[Frila] Contestação de suspensão ${curto} · responder até ${prazo}`,
    texto: [
      "Uma contestação de suspensão foi registrada.",
      "",
      `Protocolo: ${d.ocorrencia_id}`,
      `Aberta em: ${formatarData(d.criada_em)}`,
      `Prazo de resposta: ${prazo} (5 dias úteis)`,
      "",
      "O texto da contestação não vai por e-mail. Abra a ocorrência pelo protocolo.",
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

export function contestacaoParaAutor(d: DadosDaOcorrencia): Mensagem {
  const curto = protocoloCurto(d.ocorrencia_id);
  const prazo = formatarData(d.prazo_resposta_ate);

  return {
    assunto: `Recebemos sua contestação · protocolo ${curto}`,
    texto: [
      "Recebemos sua contestação e ela já está com a Equipe Frila.",
      "",
      `Protocolo: ${d.ocorrencia_id}`,
      `Prazo de resposta: até ${prazo}`,
      "",
      "A Equipe Frila analisa cada pedido com base nos termos de uso e nas regras do produto. O pedido é atendido o mais breve possível, com triagem em até 5 dias úteis e resposta formal em até 15 dias corridos. A resposta será enviada para este mesmo endereço de e-mail.",
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

// ── Revisão de despacho (RF27, LGPD art. 20, cartão eaWhDeym) ────────────────

export function revisaoDespachoParaEquipe(d: DadosDaOcorrencia): Mensagem {
  const curto = protocoloCurto(d.ocorrencia_id);
  const prazo = formatarData(d.prazo_resposta_ate);

  return {
    assunto: `[Frila] Pedido de revisão de despacho ${curto} · responder até ${prazo}`,
    texto: [
      "Um pedido de revisão dos critérios de despacho foi registrado (LGPD art. 20 / RF27).",
      "",
      `Protocolo: ${d.ocorrencia_id}`,
      `Aberta em: ${formatarData(d.criada_em)}`,
      `Prazo de resposta: ${prazo} (5 dias úteis)`,
      "",
      "O relato não vai por e-mail (RN15). Abra a ocorrência pelo protocolo no console para consultá-lo junto com os critérios de notificação vigentes.",
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

export function revisaoDespachoParaAutor(d: DadosDaOcorrencia): Mensagem {
  const curto = protocoloCurto(d.ocorrencia_id);
  const prazo = formatarData(d.prazo_resposta_ate);

  return {
    assunto: `[Protocolo ${curto}] Seu pedido de revisão foi recebido — Frila`,
    texto: [
      "Recebemos seu pedido de revisão dos critérios de envio de vagas.",
      "",
      `Protocolo: ${d.ocorrencia_id}`,
      `Registrado em: ${formatarData(d.criada_em)}`,
      "",
      `A Equipe Frila analisará seus critérios de notificação (funções ativas, grade de horários, raio de atendimento e cadência) e responderá formalmente em até 5 dias úteis (até ${prazo}).`,
      "",
      "Guarde este protocolo para acompanhar sua solicitação.",
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

// ── Alerta do monitoramento (cartão 5bPJvMIo) ─────────────────────────────────
//
// O cartão 7yq1flLG diz que a fila e esta função saem primeiro *porque o alerta do
// monitoramento sai por elas*. O alerta não tem ocorrência: leva um código e, quando
// houver, um número. Nada de texto livre — um alerta que aceitasse texto viraria o
// caminho mais curto para dado pessoal chegar ao provedor sem ninguém notar.

// O alerta de um ambiente que não é o Prod leva o nome do ambiente no assunto e no corpo
// (B-113, 24/11/2026): o DEV e o Prod mandam do mesmo remetente e, sem o rótulo, o alerta
// do DEV parece o do Prod (o `moderacao_vencida` do DEV foi lido como incidente do Prod).
// O rótulo vem do secret `AMBIENTE_FRILA`. Ausente, vazio ou `PROD`: sem rótulo, e o texto
// é exatamente o de antes. Valor fora de `[A-Za-z0-9_-]{1,20}` (quebra de linha, espaço)
// NÃO vira cabeçalho: cai num rótulo visível de erro, nunca no texto de Prod.
export const ROTULO_DE_AMBIENTE_INVALIDO = "AMBIENTE-INVALIDO";

export function rotuloDoAmbiente(injetado?: string): string | null {
  const bruto = injetado ?? Deno.env.get("AMBIENTE_FRILA") ?? "";
  const valor = bruto.trim();
  if (valor === "") return null;
  if (!/^[A-Za-z0-9_-]{1,20}$/.test(valor)) return ROTULO_DE_AMBIENTE_INVALIDO;
  const rotulo = valor.toUpperCase();
  return rotulo === "PROD" ? null : rotulo;
}

export function alertaParaEquipe(
  codigo: string,
  valor?: number,
  ambiente: string | null = null,
): Mensagem {
  const linhaValor = typeof valor === "number" && Number.isFinite(valor)
    ? `Valor: ${valor}`
    : null;

  return {
    assunto: ambiente ? `[Frila ${ambiente}] Alerta: ${codigo}` : `[Frila] Alerta: ${codigo}`,
    texto: [
      "O monitoramento do backend disparou um alerta.",
      "",
      ...(ambiente ? [`Ambiente: ${ambiente}`] : []),
      `Código: ${codigo}`,
      ...(linhaValor ? [linhaValor] : []),
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

// ── Roteamento por tipo ───────────────────────────────────────────────────────

export type Destino = "equipe" | "autor";

export function modeloDe(
  tipo: string,
  destino: Destino,
  d: DadosDaOcorrencia,
): Mensagem | null {
  if (tipo === "denuncia") {
    return destino === "equipe" ? denunciaParaEquipe(d) : denunciaParaAutor(d);
  }
  if (tipo === "contestacao") {
    return destino === "equipe" ? contestacaoParaEquipe(d) : contestacaoParaAutor(d);
  }
  if (tipo === "revisao_despacho") {
    return destino === "equipe"
      ? revisaoDespachoParaEquipe(d)
      : revisaoDespachoParaAutor(d);
  }
  return null;
}

export type ProvedorSocial = "apple" | "google";

export function avisoIdentidadeSocial(provedor: ProvedorSocial, emailDaConta: string) {
  const nome = provedor === "apple" ? "Apple" : "Google";
  return {
    assunto: "Novo método de entrada vinculado à sua conta Frila",
    texto: `A entrada com ${nome} foi vinculada à sua conta no Frila.\n\n` +
      `Provedor: ${nome}\nE-mail da conta: ${emailDaConta}\n\n` +
      "Se você não reconhece essa mudança, abra o app Frila, revogue os dispositivos que não reconhece e, se a sua conta tiver senha, troque-a. Fale também com suporte@frilabr.com.",
  };
}
