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
  // Só na denúncia contra a casa, e só no e-mail da equipe: a vaga do caso, ou a casa onde procurá-la. Contra um profissional
  // não vem, porque a casa da vaga é quem denunciou.
  vaga?: { id: string; funcao: string; inicio_em: string; casa: string };
  casa_id?: string;
  // Só na denúncia de motivo com prazo em lei (0.2.139), ou de foto de perfil com o esconder ligado: até quando decidir, e se o conteúdo já
  // saiu do ar.
  decidir_ate?: string;
  conteudo_oculto?: boolean;
  // O caso segue um roteiro próprio: quem denunciou recebe só um recibo. Ou o aviso a quem publicou espera a leitura da equipe.
  separada?: boolean;
  aviso_segurado?: boolean;
  // A equipe já tinha mantido este conteúdo. Com o motivo, quem denunciou o lê na hora; sem ele, recebe só o recebimento.
  mantido_antes?: boolean;
  resposta_pronta?: string | null;
  // Por que a foto não saiu do ar sozinha: `limite` ou `ma_fe`. Só a equipe lê; quem denunciou, nunca.
  freio?: string;
  // Só na denúncia de motivo `outro`: com foto, o prazo é de 24 horas, e sem foto, de 5 dias úteis. Só a equipe lê.
  com_foto?: boolean;
  // Só no aviso de quem não tem conta: se falta saber qual é o conteúdo e se o recibo saiu (a equipe lê), e se a pessoa disse que há
  // criança ou adolescente (escolhe o recibo).
  sem_conta?: { falta_dado?: boolean; recibo?: boolean; menor?: boolean };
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

// A primeira linha também aparece na tela bloqueada. Ela e o assunto não dizem do que se trata.
function aberturaDoProtocolo(ocorrenciaId: string): string {
  return `Olá! Este e-mail é da equipe do Frila e trata do protocolo ${protocoloCurto(ocorrenciaId)}. Se puder, leia os detalhes abaixo em um lugar reservado.`;
}
const ABERTURA_DE_QUEM_PUBLICOU = "Olá! Este e-mail é da equipe do Frila e trata de um conteúdo seu no aplicativo. Os detalhes estão logo abaixo.";

// ── Denúncia (RF26, RN13) ─────────────────────────────────────────────────────

// O prazo de `privado.denuncia_decidir_ate`, em horas desde a abertura: 2, 6 ou 24. Nulo quando a denúncia não passa pela decisão da equipe.
function horasDoPrazoEmLei(d: DadosDaOcorrencia): number | null {
  if (!d.decidir_ate) return null;
  const horas = Math.round((Date.parse(d.decidir_ate) - Date.parse(d.criada_em)) / 3_600_000);
  return Number.isFinite(horas) ? horas : null;
}

function linhasDaVaga(d: DadosDaOcorrencia): string[] {
  if (d.vaga) {
    // O nome da casa é texto dela: numa linha só, para não se passar por outra linha do e-mail.
    const casa = d.vaga.casa.replace(/\s+/g, " ").trim();
    return [`Vaga: ${d.vaga.funcao} · ${formatarInstante(d.vaga.inicio_em)} · casa ${casa}`, `Id da vaga: ${d.vaga.id}`];
  }
  return d.casa_id ? ["Não ligada a uma vaga.", `Vagas da casa: ./scripts/moderar.sh <banco> vagas ${d.casa_id}`] : [];
}

const ROTEIRO_PROPRIO = "Este caso segue o roteiro próprio. Chame agora o Jurídico e um dos sócios.";

// Aviso de quem não tem conta: o que veio aponta um perfil só, e o conteúdo não saiu do ar sozinho. Agir é rápido.
const UM_PERFIL = "Há um perfil só com o que foi informado, e nada saiu do ar sozinho. Abra o caso agora.";
const SEGUE_NO_AR = "O conteúdo SEGUE NO AR: o automático não o escondeu. Uma pessoa precisa decidir.";
const FATO_NOVO = "Fato novo em um aviso sem conta. Abra o caso agora.";
const DEFEITO_NA_PAGINA = "Vários avisos seguidos chegaram sem a origem. Pode ser defeito na página: sem a origem, nada sai do ar sozinho.";
const RECIBOS_NO_TETO = "O teto de recibos por hora encheu. Os avisos continuam entrando, mas quem avisar agora não recebe o recibo por e-mail. Olhe os avisos que chegaram.";

// Os alertas que juntam os avisos sem conta. Só números e uma data no formato da rotina: nada de texto livre.
const numero = (v: unknown) => typeof v === "number" && Number.isInteger(v) && v >= 0 ? v : null;

function linhaDoPrazo(prazo: unknown): string[] {
  return typeof prazo === "string" && /^\d{2}\/\d{2} \d{2}:\d{2}$/.test(prazo) ? [`Prazo mais próximo: ${prazo}.`] : [];
}

// O protocolo curto de cada caso, sem corte: quem não teve alerta próprio só aparece aqui.
function linhaDosProtocolos(rotulo: string, protocolos: unknown): string[] {
  const curtos = Array.isArray(protocolos) ? protocolos.filter((p) => typeof p === "string" && /^[0-9a-f]{8}$/.test(p)) : [];
  return curtos.length ? [`${rotulo}: ${curtos.join(", ")}.`] : [];
}

// O alerta de casos urgentes no Slack parou: o que falta, quando se sabe, e quem está à espera.
const FALTA_NO_TOQUE: Record<string, string> = {
  canal: "Falta o canal.",
  destinatario: "Falta quem marcar.",
  chave: "Falta a chave do robô, o canal ou quem marcar, segundo a função tocar-alerta.",
  endereco: "Falta o endereço da função ou o segredo do agendador.",
};
function linhasDoToqueParado(detalhes: Record<string, unknown>): string[] {
  const falta = typeof detalhes.falta === "string" && Object.hasOwn(FALTA_NO_TOQUE, detalhes.falta) ? [FALTA_NO_TOQUE[detalhes.falta]] : [];
  return [
    "O alerta de casos urgentes NÃO está chegando ao Slack. Abra a fila agora.",
    ...falta,
    ...linhaDosProtocolos("Casos urgentes sem dono", detalhes.protocolos),
  ];
}

function linhasDoJunto(detalhes: Record<string, unknown>): string[] {
  const total = numero(detalhes.valor);
  const noAr = numero(detalhes.no_ar);
  const vitimas = numero(detalhes.vitimas);
  return [
    ...(total === null ? [] : [`Avisos sem conta esperando uma pessoa: ${total}.`]),
    ...(noAr ? [`Destes, ${noAr} com o conteúdo SEGUINDO NO AR.`] : []),
    ...(vitimas ? [`De quem é a vítima ou a representa, no ar: ${vitimas}.`] : []),
    ...(numero(detalhes.sem_recibo) ? [`Sem recibo por e-mail: ${numero(detalhes.sem_recibo)}.`] : []),
    ...linhaDoPrazo(detalhes.prazo),
  ];
}

// Criança ou adolescente dentro de um alerta junto: quantos, e o mesmo roteiro do alerta do caso separado.
function linhasDasCriancas(detalhes: Record<string, unknown>): string[] {
  const criancas = numero(detalhes.criancas);
  return criancas ? [`De criança ou adolescente: ${criancas}.`, ROTEIRO_PROPRIO] : [];
}

// Sai na hora, quando os avisos de vítima passam do que cabe em alertas próprios.
function linhasDasVitimas(detalhes: Record<string, unknown>): string[] {
  const total = numero(detalhes.valor);
  return [
    "Há mais avisos de vítima do que cabe em um alerta para cada um. Abra a fila agora.",
    ...(total === null ? [] : [`Avisos de vítima ou representante, com o conteúdo NO AR: ${total}.`]),
    ...linhaDoPrazo(detalhes.prazo),
  ];
}

// Fora dos motivos com prazo em lei, o prazo segue `privado.denuncia_prazo_ate`: 24 horas, menos o motivo `outro` sem foto, que
// tem 5 dias úteis. O e-mail diz o mesmo prazo do alerta e da fila. Sem `com_foto` (banco anterior à coluna), diz os dois.
// Motivo desconhecido vale 24 horas.
export function denunciaParaEquipe(d: DadosDaOcorrencia): Mensagem {
  const curto = protocoloCurto(d.ocorrencia_id);
  const outroSemDecisao = d.motivo === "outro" && !d.decidir_ate;
  const dependeDaFoto = outroSemDecisao && d.com_foto === undefined;
  const comum = outroSemDecisao && d.com_foto === false;
  const horas = horasDoPrazoEmLei(d) ?? 24;
  const limite = formatarInstante(d.criada_em, horas);
  const alvo = d.alvo_tipo === "estabelecimento"
    ? "um estabelecimento"
    : d.alvo_tipo === "profissional"
    ? "um profissional"
    : "a outra parte";

  // Sem conta, o perfil pode não ter sido localizado, e quem avisou não aparece aqui: abre-se pelo comando.
  const registrado = !d.sem_conta
    ? `Uma denúncia foi registrada contra ${alvo}.`
    : `Um aviso de quem não tem conta foi registrado contra ${d.alvo_tipo ? alvo : "um perfil não localizado"}.`;

  return {
    assunto: dependeDaFoto
      ? `[Frila] Denúncia ${curto} · até 24 horas com foto, 5 dias úteis sem foto`
      : comum
      ? `[Frila] Denúncia ${curto} · responder em até 5 dias úteis`
      : `[Frila] Denúncia ${curto} · responder em até ${horas} horas`,
    texto: [
      registrado,
      "",
      `Protocolo: ${d.ocorrencia_id}`,
      `Categoria: ${categoria(d.motivo)}`,
      `Aberta em: ${formatarInstante(d.criada_em)} (horário de Brasília)`,
      ...linhasDaVaga(d),
      ...(dependeDaFoto
        ? [
          `Prazo: com foto, até 24 horas da abertura (${limite}); sem foto, até 5 dias úteis`,
          "Abra a ocorrência hoje para ver se há foto.",
        ]
        : comum
        ? [`Prazo: até 5 dias úteis (até ${formatarData(d.prazo_resposta_ate)})`]
        : [`Prazo: até ${horas} horas da abertura (${limite})`]),
      ...(d.conteudo_oculto === undefined ? [] : [d.conteudo_oculto ? "O conteúdo já saiu do ar." : "Nada saiu do ar sozinho."]),
      ...(d.freio ? [d.freio === "limite" ? "A conta passou do limite de denúncias do dia. Veja a foto e decida." : "A conta tem denúncias de má-fé reconhecidas pela equipe. Veja a foto e decida."] : []),
      ...(d.sem_conta?.falta_dado ? ["Não deu para saber qual é o conteúdo com o que foi informado. Se precisar, peça o dado pelo comando."] : []),
      ...(d.sem_conta?.recibo === false ? ["O recibo por e-mail não saiu para quem avisou."] : []),
      ...(d.separada ? [ROTEIRO_PROPRIO] : []),
      ...(d.aviso_segurado ? ["Quem publicou ainda não foi avisado: olhe o conteúdo e decida, ou libere o aviso."] : []),
      ...(d.mantido_antes
        ? [d.resposta_pronta
          ? "A equipe já tinha mantido este conteúdo, e quem denunciou recebeu o motivo. Leia: se houver fato novo, decida; se não, encerre."
          : "A equipe já tinha mantido este conteúdo, e quem denunciou ainda não recebeu resposta. Leia e decida."]
        : []),
      "",
      "O relato não vai por e-mail. Abra a ocorrência pelo protocolo para lê-lo.",
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

// Várias denúncias da mesma conta num e-mail só: de cada uma, o protocolo curto, o tipo e até quando responder. Nada do relato nem
// de quem denunciou.
export function denunciasJuntasParaEquipe(
  itens: { ocorrencia_id: string; motivo: string; prazo_ate: string; separada?: boolean }[],
): Mensagem {
  // O prazo mais curto vai no assunto: numa lista longa ele não pode se perder.
  const primeiro = itens.reduce((a, b) => (new Date(b.prazo_ate) < new Date(a.prazo_ate) ? b : a));
  return {
    assunto: `[Frila] ${itens.length} denúncias na fila · a primeira vence ${formatarInstante(primeiro.prazo_ate)}`,
    texto: [
      "Estas denúncias já estão na fila da equipe. Este e-mail junta os protocolos.",
      "",
      ...itens.flatMap((i) => [
        `- ${protocoloCurto(i.ocorrencia_id)} · ${categoria(i.motivo)} · responder até ${formatarInstante(i.prazo_ate)}`,
        ...(i.separada ? [`  ${ROTEIRO_PROPRIO}`] : []),
      ]),
      "",
      "Abra cada uma pelo protocolo.",
      "",
      ASSINATURA,
    ].join("\n"),
  };
}

// O recibo de quem avisou sem conta. É o mesmo ache o servidor o que achar: depende do motivo escolhido e, se a pessoa disse que há
// criança ou adolescente, é o recibo desse caso. Nada aqui pode vir do resultado. O texto aprovado mora só aqui.
const PRAZO_DO_RECIBO: Record<string, string> = {
  conteudo_intimo:
    "Conteúdo íntimo publicado sem autorização sai do ar em até 2 horas, contadas do aviso que permita identificá-lo. Em até 24 horas, você recebe por e-mail a decisão ou o pedido do dado que falta.",
  violencia_mulher:
    "Quando o aviso permite identificar o conteúdo, ele sai do ar, ou explicamos por que fica, em até 6 horas se a ilegalidade for evidente e em até 24 horas nos demais casos. Se faltar algum dado, pedimos por e-mail em até 24 horas.",
};

const reciboDePrioridade = (curto: string) => `Recebemos o seu aviso, protocolo ${curto}. Uma pessoa da equipe vai olhar com prioridade. Guarde este número.`;

function reciboSemConta(ocorrenciaId: string, motivo: string, menor: boolean): Mensagem {
  const curto = protocoloCurto(ocorrenciaId);
  const corpo = menor ? [reciboDePrioridade(curto)] : [
    `Recebemos o seu aviso, protocolo ${curto}. Por segurança, este e-mail não diz se o conteúdo foi localizado.`,
    ...(PRAZO_DO_RECIBO[motivo] ? ["", PRAZO_DO_RECIBO[motivo]] : []),
    "",
    "Para saber do caso, mandar o link ou contar outro detalhe que ajude a achar o conteúdo, responda a este e-mail, sem mandar a imagem.",
    "",
    "Não contamos a quem publicou quem fez o aviso.",
    "",
    "Em perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.",
  ];
  return { assunto: `Recebemos o seu aviso, protocolo ${curto}`, texto: [aberturaDoProtocolo(ocorrenciaId), "", ...corpo, "", ASSINATURA].join("\n") };
}

// Sem data de resposta: o prazo é de 24 horas ou de 5 dias úteis conforme o motivo e a foto, e o modelo não sabe se há foto.
export function denunciaParaAutor(d: DadosDaOcorrencia): Mensagem {
  const curto = protocoloCurto(d.ocorrencia_id);
  const horas = horasDoPrazoEmLei(d);

  if (d.sem_conta) return reciboSemConta(d.ocorrencia_id, d.motivo, d.sem_conta.menor === true);

  // Os textos aprovados (T11 e o recibo). Não há página para acompanhar: pergunta-se respondendo.
  if (d.separada || horas !== null) {
    return {
      assunto: `Recebemos o seu aviso, protocolo ${curto}`,
      texto: [
        aberturaDoProtocolo(d.ocorrencia_id),
        "",
        ...(d.separada
          ? [reciboDePrioridade(curto)]
          : d.resposta_pronta
          ? [
            "Recebemos a sua denúncia. A equipe já tinha analisado este conteúdo, e ele continua no Frila.",
            "",
            `Motivo da decisão: ${d.resposta_pronta}.`,
            "",
            "Uma pessoa da equipe também vai ler o que você escreveu, em até 24 horas. Se a decisão mudar, ou se você trouxe algo novo, você recebe outro e-mail.",
            "",
            `Se você discorda, ${CONTESTE}`,
            "",
            "Não contamos a quem publicou quem fez a denúncia.",
            "",
            "Em perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.",
          ]
          : [
            `Recebemos a sua denúncia, protocolo ${curto}. ` +
            (d.conteudo_oculto
              ? `O conteúdo já saiu do ar, e uma pessoa da equipe decide em até ${horas} horas. `
              : `A equipe já foi avisada e responde em até ${horas} horas. `) +
            "Não contamos a quem publicou quem fez a denúncia. Para saber do caso, responda a este e-mail, sem mandar a imagem.",
            "Em perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.",
          ]),
        "",
        ASSINATURA,
      ].join("\n"),
    };
  }

  return {
    assunto: `Recebemos o seu aviso, protocolo ${curto}`,
    texto: [
      aberturaDoProtocolo(d.ocorrencia_id),
      "",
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

// ── Conteúdo escondido e decisão (0.2.139) ────────────────────────────────────
//
// Os textos T10, T12, T13, T14 e os de quando não há conteúdo no ar, de frila-docs, juridico/textos-da-denuncia-urgente.md. Quem publicou
// lê o conteúdo, a regra e como contestar, e nunca que houve denúncia nem o número dela: o protocolo só vai a quem denunciou. A contestação é
// respondendo ao próprio e-mail, cujo endereço de resposta é a caixa de suporte.

export interface DadosDaDecisao {
  modelo: string;
  para: string;
  // Só na retirada de texto do perfil por pedaço: o que saiu.
  pedacos?: PedacosDoPerfil;
  // Só nos dados de quem denunciou.
  parte?: boolean;
  // Só a quem publicou: o conteúdo, a chave da regra e, no texto da vaga, o início dela.
  conteudo?: string;
  regra?: string | null;
  inicio_em?: string | null;
  // Só no primeiro aviso a quem publicou: quem escondeu foi uma pessoa, e não o automático.
  por_pessoa?: boolean;
  // Só na retirada do texto de uma vaga: houve turno cancelado.
  turnos_cancelados?: boolean;
  // Só a quem denunciou.
  protocolo?: string;
  motivo?: string;
  // Só na decisão desfeita: segue outro bloqueio sobre o mesmo conteúdo.
  outro_bloqueio?: boolean;
  // Só a quem denunciou, na devolução.
  violencia_mulher?: boolean;
  // Só na má-fé: quantas em 90 dias, e até quando a conta fica sem o efeito automático.
  vezes?: number;
  ate?: string;
  // Só na má-fé desfeita: o que mudou. Vem à parte para o `modelo` continuar o mesmo para uma versão anterior da função.
  efeito?: "voltou" | "continua";
}

// O que vai em [regra] quando a equipe retira: o item da seção 1 das Regras da Comunidade que ela escolheu, e nunca o motivo marcado na
// denúncia. As chaves são as de `conteudo_escondido.regra_aplicada`; scripts/moderar.sh mostra esta lista a quem decide.
export const REGRAS_DA_COMUNIDADE: Record<string, string> = {
  ofensa: "proíbem ofender, ameaçar, assediar ou perseguir qualquer pessoa",
  discriminacao:
    "proíbem discriminar por sexo, origem, raça, cor, idade, deficiência, estado civil, situação familiar, religião, orientação sexual ou aparência física",
  conteudo_intimo: "proíbem publicar nudez, conteúdo sexual e imagem de outra pessoa sem autorização",
  violencia: "proíbem publicar atos de violência",
  contato: "proíbem inserir dados de contato direto em textos livres",
  golpe: "proíbem pedir adiantamentos financeiros, códigos de verificação, senhas de acesso, dados bancários ou divulgar vagas falsas",
  dado_de_terceiro: "proíbem divulgar fotos, documentos ou dados de terceiros sem a expressa e comprovada autorização do titular",
  // Só depois que uma pessoa olhou e liberou o caso: na dúvida, ele é separado e não passa por aqui.
  crianca: "proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes",
};
// O primeiro aviso é automático: ninguém leu o caso ainda. Nos dois motivos com prazo em lei, a regra em análise sai do motivo do caso (J8).
const REGRAS_EM_ANALISE: Record<string, string> = {
  conteudo_intimo: REGRAS_DA_COMUNIDADE.conteudo_intimo,
  violencia_mulher: REGRAS_DA_COMUNIDADE.ofensa,
};
// Nos outros, que só chegam aqui pela foto de perfil, um texto só, sem regra: citar uma poderia ser falso, e revelaria o motivo marcado (J31).
const MOTIVOS_SEM_REGRA = new Set(["assedio", "discriminacao", "risco_seguranca", "outro"]);
// Quando uma pessoa escondeu, o texto não diz que foi automático.
const comoEscondeu = (d: DadosDaDecisao) => d.por_pessoa ? "de forma provisória" : "de forma automática e provisória";
const fotoEmAnalise = (d: DadosDaDecisao) =>
  `Escondemos a sua foto de perfil no Frila, ${comoEscondeu(d)}, enquanto a equipe analisa se ela está de acordo com as Regras da Comunidade. ` +
  "Ainda não há decisão. Em foto, as Regras proíbem, por exemplo, ofensa, discriminação, nudez, conteúdo sexual, violência e imagem de outra pessoa sem autorização: https://frilabr.com/comunidade. " +
  "A sua conta, as suas candidaturas e os seus turnos não mudam. Uma pessoa da equipe decide em até 24 horas, e você recebe o resultado por e-mail. " +
  "Até lá, uma foto nova também não aparece. Se você discorda, conteste respondendo a este e-mail.";

// Recado e motivo de cancelamento quase só uma pessoa leu: dizer o lugar apontaria quem avisou.
function conteudoPublicado(d: DadosDaDecisao): string | null {
  switch (d.conteudo) {
    case "foto_perfil":
      return "a sua foto de perfil";
    case "texto_perfil":
      return "o texto do seu perfil";
    case "texto_vaga":
      return d.inicio_em ? `o texto da sua vaga de ${formatarInstante(d.inicio_em).slice(0, 10)}` : "o texto da sua vaga";
    case "recado_chamada":
    case "motivo_cancelamento":
      return "um texto seu no Frila";
    default:
      return null;
  }
}

// A reanálise fala de um conteúdo que já tinha saído: "a sua foto" faria pensar na que está no ar hoje.
function conteudoRevisto(d: DadosDaDecisao): string | null {
  switch (d.conteudo) {
    case "foto_perfil":
      return "uma foto de perfil sua";
    case "texto_perfil":
      return "um texto do seu perfil";
    case "texto_vaga":
      return d.inicio_em ? `um texto da sua vaga de ${formatarInstante(d.inicio_em).slice(0, 10)}` : "um texto da sua vaga";
    case "recado_chamada":
    case "motivo_cancelamento":
      return "um texto seu no Frila";
    case "nome":
      return "o seu nome";
    default:
      return null;
  }
}

const RESTO_DO_PERFIL_IGUAL = "O resto do seu perfil não mudou.";
const RESTO_DO_TEXTO_VOLTOU = "O resto do texto voltou a aparecer no seu perfil, menos o que você já tinha trocado ou apagado.";

// O que saiu do perfil, com o nome que aparece na tela.
export type PedacosDoPerfil = { apresentacao?: boolean; onde_trabalhei?: boolean; cursos?: number; servicos?: string[]; voltou_o_resto?: boolean };

function nomesDoQueSaiu(p: PedacosDoPerfil): string | null {
  const nomes = [
    ...(p.apresentacao ? ["a apresentação"] : []),
    ...(p.onde_trabalhei ? ["o texto de “Onde já trabalhei”"] : []),
    ...(p.cursos ? [p.cursos === 1 ? "um curso" : `${p.cursos} cursos`] : []),
    ...(p.servicos ?? []).map((funcao) => `a descrição do serviço de ${funcao}`),
  ];
  if (!nomes.length) return null;
  return nomes.length === 1 ? nomes[0] : `${nomes.slice(0, -1).join(", ")} e ${nomes[nomes.length - 1]}`;
}

const CONTESTE = "conteste em até 5 dias úteis, respondendo a este e-mail.";

// O que fazer quando o conteúdo está em outro site ou aplicativo.
const FORA_DO_FRILA = [
  "1. Denuncie no próprio site ou aplicativo onde ele está. Procure a opção de imagem íntima ou de violência.",
  "2. Guarde o link, a data e o nome do perfil. Se aparecer alguém com menos de 18 anos, não salve nem copie a imagem.",
  "3. Registre ocorrência na Polícia Civil.",
  "4. Se for imagem íntima sua, feita quando você já tinha 18 anos, o StopNCII ajuda a barrar cópias, de graça e sem você enviar a imagem: https://stopncii.org/?lang=pt-br",
  "5. Se a pessoa tiver menos de 18 anos, ligue 100 (Disque 100).",
  "",
  "Em perigo, ligue 190. Para violência contra a mulher, ligue 180, grátis, a qualquer hora.",
];

// Nulo quando falta um dado: melhor não enviar do que enviar uma frase quebrada.
// A decisão da reanálise desfeita. Textos aprovados, palavra por palavra: não reescrever aqui.
const DESFEITA_A_QUEM_PUBLICOU = "Olá! Este e-mail é da equipe do Frila e trata de um conteúdo seu no aplicativo. Revimos a decisão sobre [conteúdo] e concluímos que não houve violação das Regras da Comunidade. Motivo: [motivo]. Esta decisão substitui a anterior. O conteúdo não volta a aparecer com esta decisão, mas deixou de estar bloqueado e pode ser enviado de novo. O que está no ar agora não muda com esta decisão. Você não precisa fazer nada.";
// Com outro bloqueio em pé, ou em motivo de cancelamento, a primeira frase vira a segunda.
const NAO_VOLTA_E_SOLTA = "O conteúdo não volta a aparecer com esta decisão, mas deixou de estar bloqueado e pode ser enviado de novo.";
const NAO_VOLTA = "O conteúdo não volta a aparecer com esta decisão.";
const DESFEITA_A_QUEM_DENUNCIOU = "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre a denúncia de protocolo [número]. Resultado: o conteúdo não violou as Regras da Comunidade. Motivo: [motivo]. Esta decisão substitui a anterior. O conteúdo já não estava no Frila, e esta decisão não o coloca de volta, mas ele deixou de estar bloqueado. Isso não quer dizer que você agiu de má-fé. Se você tem um fato novo, que ainda não contou à equipe, responda a este e-mail em até 5 dias úteis.";
// Com outro bloqueio em pé, este trecho sai.
const DEIXOU_DE_ESTAR_BLOQUEADO = ", mas ele deixou de estar bloqueado";

function decisaoDesfeita(d: DadosDaDecisao): Mensagem | null {
  if (!d.motivo) return null;
  if (d.modelo === "desfeita_denunciou") {
    if (!d.protocolo) return null;
    const curto = protocoloCurto(d.protocolo);
    const corpo = DESFEITA_A_QUEM_DENUNCIOU.replace(DEIXOU_DE_ESTAR_BLOQUEADO, d.outro_bloqueio ? "" : DEIXOU_DE_ESTAR_BLOQUEADO)
      .replace("[número]", () => curto).replace("[motivo]", () => d.motivo!);
    return { assunto: `Decisão sobre o protocolo ${curto}`, texto: [corpo, "", ASSINATURA].join("\n") };
  }
  const sobre = conteudoRevisto(d);
  if (d.modelo !== "desfeita_publicou" || !sobre) return null;
  const corpo = DESFEITA_A_QUEM_PUBLICOU
    .replace(NAO_VOLTA_E_SOLTA, d.outro_bloqueio || d.conteudo === "motivo_cancelamento" ? NAO_VOLTA : NAO_VOLTA_E_SOLTA)
    .replace("[conteúdo]", () => sobre).replace("[motivo]", () => d.motivo!);
  return { assunto: "Decisão sobre um conteúdo seu no Frila", texto: [corpo, "", ASSINATURA].join("\n") };
}

// O conteúdo voltou ao ar. Textos aprovados, palavra por palavra: não reescrever aqui.
const DEVOLVIDA_A_QUEM_PUBLICOU = "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre [conteúdo] e concluímos que não houve violação das Regras da Comunidade. Motivo: [motivo]. Esta decisão substitui a anterior, e o conteúdo voltou a aparecer no Frila. Você não precisa fazer nada.";
const TURNOS_NAO_VOLTAM = "Os turnos cancelados não voltam sozinhos.";
const DEVOLVIDA_A_QUEM_DENUNCIOU = "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre a denúncia de protocolo [número]. Resultado: o conteúdo não violou as Regras da Comunidade e voltou a aparecer no Frila. Motivo: [motivo]. Esta decisão substitui a anterior. Isso não quer dizer que você agiu de má-fé. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.";
const SE_HOUVER_RISCO = "Se você estiver em risco, ligue 190. Para orientação, ligue 180.";
const PARTE_A_QUEM_PUBLICOU = "Olá! Este e-mail é da equipe do Frila e trata de um conteúdo seu no aplicativo. Revimos a decisão sobre [conteúdo] e concluímos que não houve violação das Regras da Comunidade. Motivo: [motivo]. Esta decisão substitui a anterior. Uma parte do conteúdo voltou a aparecer no Frila. O restante não volta a aparecer com esta decisão, mas deixou de estar bloqueado e pode ser enviado de novo. O que você tiver publicado no lugar não muda com esta decisão. Você não precisa fazer nada.";
const RESTO_SOLTO = "O restante não volta a aparecer com esta decisão, mas deixou de estar bloqueado e pode ser enviado de novo.";
// Variação da frase de cima.
const RESTO_PRESO = "O restante não volta a aparecer com esta decisão.";
const PARTE_A_QUEM_DENUNCIOU = "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre a denúncia de protocolo [número]. Resultado: o conteúdo não violou as Regras da Comunidade, e uma parte dele voltou a aparecer no Frila. Motivo: [motivo]. Esta decisão substitui a anterior. Isso não quer dizer que você agiu de má-fé. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.";

function decisaoDevolvida(d: DadosDaDecisao): Mensagem | null {
  if (!d.motivo) return null;
  if (d.modelo === "devolvida_denunciou" || d.modelo === "devolvida_parte_denunciou") {
    if (!d.protocolo) return null;
    const curto = protocoloCurto(d.protocolo);
    const corpo = (d.modelo === "devolvida_denunciou" ? DEVOLVIDA_A_QUEM_DENUNCIOU : PARTE_A_QUEM_DENUNCIOU)
      .replace("[número]", () => curto).replace("[motivo]", () => d.motivo!);
    return { assunto: `Decisão sobre o protocolo ${curto}`, texto: [d.violencia_mulher ? `${corpo} ${SE_HOUVER_RISCO}` : corpo, "", ASSINATURA].join("\n") };
  }
  const sobre = conteudoRevisto(d);
  if ((d.modelo !== "devolvida_publicou" && d.modelo !== "devolvida_parte_publicou") || !sobre) return null;
  const texto = d.modelo === "devolvida_publicou"
    ? DEVOLVIDA_A_QUEM_PUBLICOU
    : PARTE_A_QUEM_PUBLICOU.replace(RESTO_SOLTO, d.outro_bloqueio || d.conteudo === "motivo_cancelamento" ? RESTO_PRESO : RESTO_SOLTO);
  const corpo = texto
    .replace("Você não precisa", () => d.turnos_cancelados ? `${TURNOS_NAO_VOLTAM} Você não precisa` : "Você não precisa")
    .replace("[conteúdo]", () => sobre).replace("[motivo]", () => d.motivo!);
  return { assunto: "Decisão sobre um conteúdo seu no Frila", texto: [corpo, "", ASSINATURA].join("\n") };
}

export function decisaoSobreConteudo(d: DadosDaDecisao): Mensagem | null {
  if (d.modelo.startsWith("devolvida_")) return decisaoDevolvida(d);
  if (d.modelo.startsWith("desfeita_")) return decisaoDesfeita(d);
  if (d.modelo.startsWith("ma_fe")) return decisaoSobreMaFe(d);
  if (d.modelo === "pedido_de_dado") return d.protocolo ? avisoSemIdentificacao(d.protocolo) : null;
  return d.modelo.startsWith("denuncia_") ? decisaoParaQuemDenunciou(d) : avisoParaQuemPublicou(d);
}

// Ordinal feminino por extenso, até 99ª: "segunda", "sexta", "décima primeira".
const UNIDADES = ["", "primeira", "segunda", "terceira", "quarta", "quinta", "sexta", "sétima", "oitava", "nona"];
const DEZENAS = ["", "décima", "vigésima", "trigésima", "quadragésima", "quinquagésima", "sexagésima", "septuagésima", "octogésima", "nonagésima"];

function ordinalFeminino(n: number): string {
  if (!Number.isInteger(n) || n < 1 || n > 99) return `${n}ª`;
  return [DEZENAS[Math.floor(n / 10)], UNIDADES[n % 10]].filter(Boolean).join(" ");
}

// A decisão da equipe sobre a má-fé de uma denúncia, a quem a enviou (J33 e J35 a J37): reconhecida, reconhecida e sem o efeito
// automático, ou desfeita, dizendo o que mudou. Quem escolhe é o servidor.
function decisaoSobreMaFe(d: DadosDaDecisao): Mensagem | null {
  if (!d.protocolo || !d.motivo) return null;
  const curto = protocoloCurto(d.protocolo);
  const reconhecida = `Uma pessoa da equipe analisou a denúncia que você enviou, de protocolo ${curto}, e concluiu que ela foi feita de má-fé. Motivo: ${d.motivo}. `;
  const contestacao = "Se você discorda, conteste em até 5 dias úteis pelo e-mail suporte@frilabr.com, com o número do protocolo. " +
    "Uma pessoa da equipe responde em até 5 dias úteis.";
  let corpo: string;
  if (d.modelo === "ma_fe") {
    corpo = reconhecida + "Você pode continuar denunciando, e nada muda agora. " +
      `Se isso acontecer de novo em 90 dias, as fotos que você denunciar deixam de sair do ar na hora e esperam a análise da equipe. ${contestacao}`;
  } else if (d.modelo === "ma_fe_sem_automatico" && d.vezes && d.vezes >= 2 && d.ate && !Number.isNaN(Date.parse(d.ate))) {
    corpo = reconhecida + `Foi a ${ordinalFeminino(d.vezes)} vez em 90 dias. ` +
      `Por isso, até ${formatarInstante(d.ate).slice(0, 10)}, as fotos que você denunciar esperam a análise da equipe antes de sair do ar. ` +
      "Isso não vale para imagem íntima nem para violência contra a mulher, que continuam com efeito imediato. " +
      `Você pode continuar denunciando. ${contestacao}`;
  } else if (d.modelo === "ma_fe_desfeita") {
    corpo = `Revimos a decisão sobre a denúncia de protocolo ${curto}. Resultado: ela não é mais considerada de má-fé. Motivo: ${d.motivo}.`;
    if (d.efeito === "voltou") {
      corpo += " Com isso, as fotos que você denunciar voltam a poder sair do ar na hora, antes da análise da equipe.";
    } else if (d.efeito === "continua" && d.ate && !Number.isNaN(Date.parse(d.ate))) {
      corpo += ` Mesmo assim, até ${formatarInstante(d.ate).slice(0, 10)}, as fotos que você denunciar esperam a análise da equipe antes de sair do ar, ` +
        "por causa de outras decisões. Isso não vale para imagem íntima nem para violência contra a mulher, que continuam com efeito imediato.";
    } else if (d.efeito !== undefined) {
      return null;
    }
  } else {
    return null;
  }
  return { assunto: `Decisão da equipe sobre o protocolo ${curto}`, texto: [aberturaDoProtocolo(d.protocolo), "", corpo, "", ASSINATURA].join("\n") };
}

function textoQueMudou(curto: string, verbo: string, motivo?: string | null): string {
  return `A equipe analisou a denúncia de protocolo ${curto}. O texto do perfil ${verbo} depois da denúncia, e a análise foi feita sobre o que ` +
    `está no ar hoje. Ele não descumpre as Regras da Comunidade e continua no ar. Motivo: ${motivo}. Se você discorda, ${CONTESTE} ` +
    "Se o texto que você viu era outro, conte o que ele dizia.";
}

function decisaoParaQuemDenunciou(d: DadosDaDecisao): Mensagem | null {
  if (!d.protocolo || (!d.motivo && d.modelo !== "denuncia_fora" && d.modelo !== "denuncia_sem_texto")) return null;
  const curto = protocoloCurto(d.protocolo);
  const corpos: Record<string, string[]> = {
    denuncia_retirado: [
      `A equipe analisou a denúncia de protocolo ${curto} e ${d.parte ? "retirou do ar a parte do texto que descumpre as Regras da Comunidade" : "retirou o conteúdo do ar"}. ` +
      `Motivo: ${d.motivo}. Se você discorda de algo nesta decisão, ${CONTESTE}`,
    ],
    denuncia_mantido: [`A equipe analisou a denúncia de protocolo ${curto} e manteve o conteúdo no ar. Motivo: ${d.motivo}. Se você discorda, ${CONTESTE}`],
    denuncia_apagado: [
      `A equipe terminou a análise do protocolo ${curto} e não encontrou descumprimento das Regras da Comunidade. Motivo: ${d.motivo}. ` +
      `O conteúdo que você apontou não está mais no Frila. Se você discorda, ${CONTESTE}`,
    ],
    denuncia_texto_mudou: [textoQueMudou(curto, "mudou", d.motivo)],
    denuncia_texto_talvez: [textoQueMudou(curto, "pode ter mudado", d.motivo)],
    denuncia_sem_texto: [
      `A equipe analisou a denúncia de protocolo ${curto}. O texto que você apontou não está mais no perfil, por isso não há o que retirar. ` +
      `Se ele voltar a aparecer, denuncie de novo. Se você discorda, ${CONTESTE}`,
    ],
    denuncia_fora: [
      `A equipe analisou o protocolo ${curto}. O conteúdo que você apontou não está no Frila, por isso não conseguimos tirá-lo do ar. O que fazer agora:`,
      ...FORA_DO_FRILA,
      "Se o conteúdo estiver no Frila, escreva para suporte@frilabr.com com o protocolo e diga onde ele aparece.",
    ],
  };
  const corpo = corpos[d.modelo];
  if (!corpo) return null;
  return { assunto: `Decisão sobre o protocolo ${curto}`, texto: [aberturaDoProtocolo(d.protocolo), "", ...corpo, "", ASSINATURA].join("\n") };
}

function avisoParaQuemPublicou(d: DadosDaDecisao): Mensagem | null {
  const conteudo = conteudoPublicado(d);
  if (!conteudo) return null;
  // "um texto seu no Frila" já traz o "no Frila" que o modelo escreveria de novo.
  const noFrila = conteudo.endsWith(" no Frila") ? "" : " no Frila";
  const regra = (d.modelo === "escondido" ? REGRAS_EM_ANALISE : REGRAS_DA_COMUNIDADE)[d.regra ?? ""];
  const mensagem = (assunto: string, corpo: string): Mensagem => ({ assunto, texto: [ABERTURA_DE_QUEM_PUBLICOU, "", corpo, "", ASSINATURA].join("\n") });
  // O mesmo assunto em toda decisão: ele não adianta o resultado.
  const decisao = (corpo: string) => mensagem("Decisão sobre um conteúdo seu no Frila", corpo);
  const nadaAFazer = "Motivo: está de acordo com as Regras da Comunidade. Você não precisa fazer nada.";

  switch (d.modelo) {
    case "escondido":
      if (d.conteudo === "foto_perfil" && MOTIVOS_SEM_REGRA.has(d.regra ?? "")) return mensagem("Um conteúdo seu está em análise no Frila", fotoEmAnalise(d));
      if (!regra) return null;
      return mensagem(
        "Um conteúdo seu está em análise no Frila",
        `Escondemos ${conteudo}${noFrila}, ${comoEscondeu(d)}, enquanto a equipe analisa se está de acordo com as Regras da Comunidade, que ${regra}. ` +
          (d.conteudo === "texto_vaga"
            ? "Enquanto a equipe analisa, a sua conta, as suas candidaturas e os seus turnos não mudam. "
            : "A sua conta, as suas candidaturas e os seus turnos não mudam. ") +
          "Uma pessoa da equipe decide em até 24 horas, e você recebe o resultado por e-mail. " +
          "Se você discorda, conteste respondendo a este e-mail. Respondemos em até 24 horas." +
          (d.conteudo === "foto_perfil" ? " Até lá, uma foto nova também não aparece." : ""),
      );
    case "retirado":
      if (!regra || !d.motivo) return null;
      if (d.pedacos) {
        const saiu = nomesDoQueSaiu(d.pedacos);
        if (!saiu) return null;
        return decisao(
          `A equipe analisou e retirou do ar ${saiu} do seu perfil. Motivo: ${d.motivo}. ` +
            `Pelas Regras da Comunidade, é proibido ${regra.replace(/^proíbem /, "")}. ` +
            `${d.pedacos.voltou_o_resto ? RESTO_DO_TEXTO_VOLTOU : RESTO_DO_PERFIL_IGUAL} Se você discorda, ${CONTESTE}`,
        );
      }
      // As regras são escritas como "proíbem X": aqui a frase é "é proibido X".
      return decisao(
        `A equipe analisou e retirou do ar ${conteudo}. Motivo: ${d.motivo}. ` +
          `Pelas Regras da Comunidade, é proibido ${regra.replace(/^proíbem /, "")}. ` +
          (d.conteudo === "texto_vaga" && d.turnos_cancelados
            ? "Os turnos desta vaga que ainda não tinham começado foram cancelados, sem falta para ninguém. "
            : "") +
          `Se você discorda, ${CONTESTE}`,
      );
    case "revisto": {
      const sobre = conteudoRevisto(d);
      if (!sobre || !regra || !d.motivo) return null;
      return decisao(
        `Revimos a decisão sobre ${sobre} e concluímos que houve violação das Regras da Comunidade. Motivo: ${d.motivo}. Pelas Regras da Comunidade, é proibido ${regra.replace(/^proíbem /, "")}. Esse conteúdo já tinha sido apagado ou trocado antes desta decisão. Ele não volta a aparecer e não pode ser publicado de novo. O que está no ar agora não muda com esta decisão. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail.`,
      );
    }
    case "voltou":
      return decisao(`A equipe terminou a análise e ${conteudo} voltou a aparecer${noFrila}. ${nadaAFazer}`);
    // O primeiro aviso não saiu: conta agora que o conteúdo ficou escondido.
    case "voltou_sem_aviso":
      return decisao(`Escondemos ${conteudo} por um período, para análise. A equipe terminou, e ${conteudo} voltou a aparecer${noFrila}. ${nadaAFazer}`);
    case "apagado":
      return decisao(
        `A equipe terminou a análise ${`de ${conteudo}`.replace(/^de ([ao]) /, "d$1 ")} e não encontrou nada contra as Regras da Comunidade. ` +
          "O conteúdo não volta a aparecer com esta decisão. Você não precisa fazer nada.",
      );
    default:
      return null;
  }
}

// T14: a quem avisou sem que desse para saber qual é o conteúdo. Só sai quando a equipe manda, e completa-se respondendo ao e-mail.
export function avisoSemIdentificacao(protocolo: string): Mensagem {
  return {
    assunto: `Falta um dado no seu aviso, protocolo ${protocoloCurto(protocolo)}`,
    texto: [
      aberturaDoProtocolo(protocolo),
      "",
      `Recebemos o seu aviso, protocolo ${protocoloCurto(protocolo)}, mas ele ainda não permite identificar o conteúdo. ` +
      "Responda a este e-mail, sem mandar a imagem, com o link ou mais detalhes: em que parte do Frila você viu, quando e qual é o conteúdo. " +
      "Assim que ele for identificado, começa a contar o prazo para sair do ar ou para explicarmos a decisão. " +
      "Em perigo, ligue 190. Para violência contra a mulher, ligue 180, a qualquer hora.",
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

// Só o tipo, a quantidade, o prazo e o protocolo curto. Textos do Jurídico.
function linhasDoClassificado(codigo: string, detalhes: Record<string, unknown>): string[] {
  const um = codigo.match(/^classificado_sem_analise_([0-9a-f]{8})$/)?.[1];
  const quantidade = codigo === "classificado_sem_analise_varios" &&
      Number.isInteger(detalhes.quantidade)
    ? detalhes.quantidade as number
    : null;
  if (!um && quantidade === null) return [];
  const prazo = typeof detalhes.prazo === "string" && /^\d\d\/\d\d \d\d:\d\d$/.test(detalhes.prazo)
    ? detalhes.prazo
    : null;
  const revisar = um
    ? detalhes.revisar === true ? [um] : []
    : (Array.isArray(detalhes.revisar) ? detalhes.revisar : [])
      .filter((p): p is string => typeof p === "string" && /^[0-9a-f]{8}$/.test(p));
  return [
    um
      ? `Protocolo ${um}: conteúdo classificado como de criança ou adolescente sem a análise registrada.`
      : `${quantidade} conteúdos classificados como de criança ou adolescente sem a análise registrada.`,
    ...(prazo ? [um ? `Prazo: ${prazo}.` : `Prazo mais curto: ${prazo}.`] : []),
    ...revisar.map((p) =>
      `Protocolo ${p}: a marca e a classificação não combinam. O conteúdo continua guardado. Revise as duas hoje.`
    ),
    ...(detalhes.chamar === true ? ["Chame também o Jurídico e o Maestro."] : []),
  ];
}

export function alertaParaEquipe(
  codigo: string,
  valor?: number,
  ambiente: string | null = null,
  detalhes: Record<string, unknown> = {},
): Mensagem {
  const linhaValor = typeof valor === "number" && Number.isFinite(valor)
    ? `Valor: ${valor}`
    : null;

  // O código na fila leva o protocolo inteiro, que identifica o que se confirma. A equipe lê o começo dele.
  // O da guarda leva no código o número da soltura; o protocolo vem nos detalhes.
  const protocolo = typeof detalhes.protocolo === "string" && /^[0-9a-f]{8}$/.test(detalhes.protocolo)
    ? detalhes.protocolo
    : null;
  const mostrado = codigo.startsWith("apagamento_em_7_dias_guarda_")
    ? `apagamento_em_7_dias_guarda${protocolo ? `_${protocolo}` : ""}`
    : codigo.replace(/^(apagamento_em_7_dias_(?:turno_)?[0-9a-f]{8})[0-9a-f]{24}$/, "$1");

  return {
    assunto: ambiente ? `[Frila ${ambiente}] Alerta: ${mostrado}` : `[Frila] Alerta: ${mostrado}`,
    texto: [
      "O monitoramento do backend disparou um alerta.",
      "",
      ...(ambiente ? [`Ambiente: ${ambiente}`] : []),
      `Código: ${mostrado}`,
      ...(linhaValor ? [linhaValor] : []),
      ...(/^caso_separado_[0-9a-f]{8}$/.test(codigo) ? [ROTEIRO_PROPRIO] : []),
      ...(/^caso_separado_(prazo|comunicar)_/.test(codigo) && typeof detalhes.prazo === "string" && /^\d\d\/\d\d \d\d:\d\d$/.test(detalhes.prazo)
        ? [`Caso separado esperando ${codigo.includes("_comunicar_") ? "comunicação" : "decisão"}. Prazo: ${detalhes.prazo}.`]
        : []),
      ...(codigo === "caso_separado_sem_marca" ? ["Há caso separado sem marca. Uma pessoa precisa olhar."] : []),
      ...linhasDoClassificado(codigo, detalhes),
      ...(codigo.startsWith("turno_com_dado_a_resolver_")
        ? ["Há um turno por terminar que pede a equipe antes dele. Veja o roteiro interno e resolva hoje."]
        : []),
      ...(codigo.startsWith("caso_separado_baixado_") ? ["Caso separado: a marca de indício foi baixada. Confira."] : []),
      ...(codigo === "caso_separado_guarda_falhou" ? ["A guarda do caso separado falhou na rotina. Olhe hoje."] : []),
      ...(codigo.startsWith("caso_separado_arquivo_ficou_") ? ["Caso separado validado: o arquivo original ainda existe. Confira a fila de expurgo."] : []),
      ...(codigo.startsWith("foto_parecida_sem_comparar_")
        ? ["Foto barrada só por ser parecida, há mais de 24 horas sem comparação. Compare hoje (moderar.sh parecidas). Nada se apaga sozinho: o aviso volta todo dia."]
        : []),
      ...(codigo === "email_junto_parado" ? ["O e-mail que junta denúncias não está saindo. Elas estão na fila da equipe: olhe por lá."] : []),
      ...(codigo.startsWith("ordem_sem_juiz_") ? ["Pedido de autoridade sem ordem judicial há 60 dias. Confira."] : []),
      ...(codigo.startsWith("ordem_sem_data_") ? ["Pedido de autoridade sem data: hora da revisão de 6 meses."] : []),
      ...(codigo.startsWith("contestacao_vencida_") ? ["Contestação vencida sem resposta: o conteúdo não se apaga. Renove, ou marque como respondida."] : []),
      ...(codigo.startsWith("apagamento_em_7_dias_") && !codigo.startsWith("apagamento_em_7_dias_guarda_")
        ? ["Um conteúdo retirado se apaga em até 7 dias. Há contestação sem resposta no e-mail? Se houver, marque a contestação."]
        : []),
      ...(codigo.startsWith("apagamento_em_7_dias_guarda_")
        ? ["Um conteúdo saiu da guarda e não se apaga antes de 7 dias deste aviso. Há contestação sem resposta no e-mail? Se houver, marque a contestação."]
        : []),
      ...(codigo.startsWith("apagamento_em_7_dias_turno_")
        ? ["Há turno por terminar nesta vaga escondida: antes de apagar, avise quem tem o turno de quem recebe e do traje, se esse não for o trecho que violou as Regras."]
        : []),
      ...(codigo.startsWith("caso_separado_prazo_menor_") ? ["Caso separado: o fim da guarda diminuiu com a correção da data. Confira."] : []),
      ...(/^aviso_um_perfil_[0-9a-f]{8}$/.test(codigo) ? [UM_PERFIL] : []),
      ...(/^aviso_segue_no_ar_[0-9a-f]{8}$/.test(codigo) ? [SEGUE_NO_AR] : []),
      ...(/^aviso_fato_novo_[0-9a-f]{8}$/.test(codigo) ? [FATO_NOVO] : []),
      ...(codigo === "aviso_possivel_defeito_na_pagina" ? [DEFEITO_NA_PAGINA] : []),
      ...(codigo === "aviso_recibos_no_teto" ? [RECIBOS_NO_TETO] : []),
      ...(codigo === "toque_falhou" ? linhasDoToqueParado(detalhes) : []),
      ...(codigo === "avisos_sem_conta" ? linhasDoJunto(detalhes) : []),
      ...(codigo === "avisos_de_vitimas" ? linhasDasVitimas(detalhes) : []),
      ...(codigo === "avisos_sem_conta" || codigo === "avisos_de_vitimas" ? linhasDasCriancas(detalhes) : []),
      ...(codigo === "avisos_sem_conta" ? linhaDosProtocolos("Protocolos de vítima, de quem a representa e de criança ou adolescente", detalhes.protocolos) : []),
      ...(codigo === "avisos_de_vitimas" ? linhaDosProtocolos("Protocolos", detalhes.protocolos) : []),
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
