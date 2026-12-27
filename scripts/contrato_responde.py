"""Valida a resposta real de cada RPC contra o schema do contrato.

Cartão `0uROtsRX`. O Postgres monta o JSON de cada RPC à mão, com
`jsonb_build_object`: basta renomear uma chave para quebrar o app sem erro nenhum no
banco, sem teste vermelho e sem log. Os portões que existiam antes deste não alcançavam
esse caso — o `contrato-em-dia.sh` compara o espelho com o original, o
`contrato-acompanha-o-codigo.sh` exige que o PR que mexe em `public` mexa no contrato, e
nenhum dos dois olha o corpo de uma resposta.

Entrada: as linhas `{"op": …, "corpo": …}` que `scripts/contrato-respostas.sql` colhe.
Saída: verde, ou vermelho dizendo **qual operação, qual caminho e qual campo**.

Duas conferências, e a segunda é a que pega o caso difícil:

1. O corpo casa com o schema declarado — `required`, tipo, `enum`, formato. Campo que
   sumiu ou foi renomeado cai aqui, porque o nome dele está em `required`.
2. O corpo não traz chave que o schema não declara. Sem isto, renomear um campo
   **opcional** passaria em silêncio: o `required` não reclama, e o contrato do OpenAPI
   não proíbe extra por padrão. É a diferença entre "o app não quebra" e "o app recebe
   uma chave que o modelo gerado não tem".
"""

import json
import sys
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator

RAIZ = Path(__file__).resolve().parent.parent
CONTRATO = RAIZ / "contrato" / "openapi.yaml"


def carrega_contrato():
    with CONTRATO.open(encoding="utf-8") as f:
        return yaml.safe_load(f)


# Operações que este portão não alcança, e o motivo de cada uma. A lista é declarada à
# mão de propósito: operação fora do alcance e operação ainda sem implementação saem em
# seções diferentes da saída, porque são coisas diferentes — uma nunca vai ser coberta
# por aqui, a outra está esperando alguém escrever.
#
# Cartão `oCv0WPNY`. Até 01/10 este portão só varria `/rpc/`, e nenhum dos três portões do
# contrato olhava o corpo de uma Edge Function: o `contrato-acompanha-o-codigo.sh` só
# dispara em função de `public`, e a `privado.meus_dados` que monta a exportação não é.
FORA_DO_ALCANCE = {
    "confirmarCodigo": "a Sessao é emitida pelo Supabase Auth, e não por código deste repositório",
    "renovarSessao": "a Sessao é emitida pelo Supabase Auth, e não por código deste repositório",
    "entrarDemonstracao": "devolve a Sessao do Supabase Auth; a Edge Function só a repassa",
    "listarFuncoes": "leitura de tabela pelo PostgREST: o corpo é dele, e não de função nossa",
    "listarRegioesAdministrativas": "leitura de tabela pelo PostgREST: o corpo é dele, e não de função nossa",
    "listarEspecialidades": "leitura de tabela pelo PostgREST: o corpo é dele, e não de função nossa",
    "exportarTurnos": "devolve text/csv e application/pdf, e não JSON: não há schema para conferir",
    "pedirCodigo": "a resposta não tem corpo",
    "autenticarSenha": "Edge Function em Deno que orquestra Supabase Auth (GoTrue) e desafio de dispositivo; cobertura em supabase/functions/autenticar-senha/",
    "confirmarDispositivoOtp": "Edge Function em Deno que valida OTP no Supabase Auth (GoTrue) e emite token de dispositivo; cobertura em supabase/functions/confirmar-dispositivo-otp/index_test.ts",
    "reenviarDispositivoOtp": "Edge Function em Deno que reenvia OTP de desafio via Supabase Auth (GoTrue); cobertura em supabase/functions/reenviar-dispositivo-otp/index_test.ts",
    "definirSenha": "Edge Function em Deno que atualiza senha via Supabase Auth Admin API; cobertura em supabase/functions/definir-senha/index_test.ts",
    "revogarDispositivos": "Edge Function em Deno que revoga sessões/dispositivos via GoTrue e privado.revogar_dispositivos_usuario; cobertura em supabase/functions/revogar-dispositivos/index_test.ts",
    "autenticarSocial": "Edge Function em Deno que conclui login social Apple/Google via GoTrue e privado.concluir_login_social; cobertura em supabase/functions/autenticar-social/index_test.ts",
    "equipeEntrada": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipePedirCodigo": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeConfirmarCodigo": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeAceitarTermo": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeSair": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeFila": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeCaso": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeAssumir": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipePassar": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeMostrarQuemDenunciou": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeVagasDoCaso": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeConferirOcultar": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeOcultar": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeConferirReexibir": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeReexibir": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeConferirSeparar": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    "equipeSeparar": "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
}


# ── A direção contrato-à-frente ───────────────────────────────────────────────
#
# Cartão `EFveOeIb`. Os três portões de contrato deste repositório medem o contrato ATRÁS
# do código. A direção em que o **contrato promete e o código não entrega** não tinha
# portão: a 0.2.28 passou a prometer `404` em `perfil_publico` entre partes bloqueadas, a
# função não filtra bloqueio, e nada reprovou.
#
# ── Por que uma lista, e não "todas as operações de uma vez" ──────────────────
#
# O contrato declara **118** pares (operação, status de recusa) em 49 operações, medido em
# 01/10. Exigir os 118 de uma vez faria o portão nascer vermelho em ~110 pares que ninguém
# decidiu ainda — e portão que nasce vermelho é portão que o time aprende a reexecutar sem
# ler. É o mesmo raciocínio do teste `440`, que classifica tabela por tabela em vez de
# afirmar um total.
#
# Então o portão **reprova só os pares desta lista**, e imprime quantos ainda não vigia.
# Entrar aqui é uma decisão, e custa escrever o cenário de recusa em
# `scripts/contrato-respostas.sql`. Sair daqui, nunca: par vigiado que deixa de ser
# medido é o buraco voltando.
VIGIADAS = {
    # O caso que motivou o cartão. Contrato 0.2.28, cartão 1aGJPQK2.
    ("perfilPublico", "404"): "nao_encontrado",
    # Os 15 pares de maior risco (privacidade, dinheiro, exclusão, bloqueio, autorização, operações)
    # 0.2.122: contato_do_turno só recusa (410); os pares 403, 404 e 422 saíram do contrato.
    ("contatoDoTurno", "410"): "contato_descontinuado",
    ("cancelarPosicao", "409"): "posicao_nao_cancelavel",
    ("cancelarVaga", "409"): "vaga_encerrada",
    ("excluirConta", "409"): "administrador_unico",
    ("bloquear", "403"): "sem_permissao",
    ("bloquear", "422"): "campo_invalido",
    ("denunciar", "403"): "sem_permissao",
    ("contestarSuspensao", "409"): "contestacao_ja_aberta",
    ("contestarSuspensao", "422"): "sem_suspensao_ativa",
    ("reabrirPorAtraso", "409"): "posicao_nao_cancelavel",
    ("reabrirPorAtraso", "403"): "sem_permissao",
    ("confirmarCheckinManual", "409"): "checkin_ja_confirmado",
    ("fazerCheckin", "409"): "vaga_encerrada",
    ("fazerCheckout", "409"): "checkin_pendente",
    # Lote 2: mais 20 pares críticos por risco (cancelamentos, seleção, candidaturas, cadastro, bloqueio)
    ("cancelarPosicao", "404"): "nao_encontrado",
    ("cancelarPosicao", "403"): "sem_permissao",
    ("cancelarVaga", "404"): "nao_encontrado",
    ("cancelarVaga", "403"): "sem_permissao",
    ("publicarVaga", "403"): "sem_permissao",
    ("candidatar", "404"): "nao_encontrado",
    ("candidatar", "409"): "vaga_encerrada",
    ("retirarCandidatura", "404"): "nao_encontrado",
    ("retirarCandidatura", "409"): "candidatura_indisponivel",
    ("escolherCandidato", "403"): "sem_permissao",
    ("escolherCandidato", "409"): "posicao_ja_preenchida",
    ("avaliar", "403"): "sem_permissao",
    ("avaliar", "409"): "avaliacao_ja_registrada",
    ("cadastrarEstabelecimento", "409"): "documento_ja_cadastrado",
    ("cadastrarEstabelecimento", "429"): "limite_excedido",
    ("cadastrarEstabelecimento", "403"): "sem_permissao",
    ("bloquear", "404"): "nao_encontrado",
    ("denunciar", "404"): "nao_encontrado",
    ("denunciar", "422"): "campo_invalido",
    ("avisarACaminho", "403"): "sem_permissao",
    ("configuracaoDoApp", "404"): "nao_encontrado",
    # Lote 3: mais 15 pares críticos por risco (presença, turnos, vagas, equipe)
    ("confirmarCheckinManual", "403"): "sem_permissao",
    ("confirmarCheckinManual", "404"): "nao_encontrado",
    ("fazerCheckin", "403"): "sem_permissao",
    ("fazerCheckin", "404"): "nao_encontrado",
    ("fazerCheckout", "403"): "sem_permissao",
    ("fazerCheckout", "404"): "nao_encontrado",
    ("republicarVaga", "403"): "sem_permissao",
    ("republicarVaga", "404"): "nao_encontrado",
    ("detalheVaga", "403"): "sem_permissao",
    ("detalheVaga", "404"): "nao_encontrado",
    ("candidatosDaVaga", "403"): "sem_permissao",
    ("candidatosDaVaga", "404"): "nao_encontrado",
    ("incluirNaEquipe", "403"): "sem_permissao",
    ("incluirNaEquipe", "404"): "nao_encontrado",
    ("removerDaEquipe", "403"): "sem_permissao",
    # Lote 4: mais 15 pares críticos por risco (autorização, existência e unicidade)
    ("criarPerfilProfissional", "403"): "sem_permissao",
    ("atualizarPerfilProfissional", "403"): "sem_permissao",
    ("pedirRevisaoDespacho", "403"): "sem_permissao",
    ("meuEstabelecimento", "403"): "sem_permissao",
    ("equipeDeConfianca", "403"): "sem_permissao",
    ("membrosDoEstabelecimento", "403"): "sem_permissao",
    ("vagasAbertas", "403"): "sem_permissao",
    ("retirarCandidatura", "403"): "sem_permissao",
    ("minhasCandidaturas", "403"): "sem_permissao",
    ("meusTurnos", "403"): "sem_permissao",
    ("painelEstabelecimento", "403"): "sem_permissao",
    ("minhaConta", "404"): "nao_encontrado",
    ("meuPerfilProfissional", "404"): "nao_encontrado",
    ("atualizarPerfilProfissional", "404"): "nao_encontrado",
    ("criarConta", "409"): ("conta_existente", "documento_ja_em_uso"),
    ("criarConta", "422"): ("campo_obrigatorio", "documento_invalido"),
    ("criarConta", "503"): "indisponivel",
    ("informarDocumento", "401"): "nao_autenticado",
    ("informarDocumento", "403"): "sem_permissao",
    ("informarDocumento", "404"): "nao_encontrado",
    ("informarDocumento", "409"): ("documento_ja_informado", "documento_ja_em_uso"),
    ("informarDocumento", "422"): ("campo_obrigatorio", "documento_invalido", "perfil_incompativel"),
    ("informarDocumento", "503"): "indisponivel",
    ("criarPerfilProfissional", "409"): "perfil_ja_existe",
    # Lote 5: mais 15 pares críticos por risco (despacho, suspensão, catálogo e validações de campos)
    ("pedirRevisaoDespacho", "409"): "contestacao_ja_aberta",
    ("avaliar", "422"): "campo_obrigatorio",
    ("criteriosDeNotificacao", "403"): "sem_permissao",
    ("criteriosDeNotificacao", "404"): "nao_encontrado",
    ("meusEstabelecimentos", "403"): "sem_permissao",
    ("registrarDispositivo", "422"): "campo_obrigatorio",
    ("pedirRevisaoDespacho", "422"): "campo_obrigatorio",
    ("cadastrarEstabelecimento", "422"): "perfil_incompativel",
    ("atualizarPerfilProfissional", "422"): "campo_obrigatorio",
    ("publicarVaga", "422"): "campo_obrigatorio",
    ("escolherCandidato", "422"): "campo_obrigatorio",
    ("cancelarVaga", "422"): "campo_obrigatorio",
    ("cancelarPosicao", "422"): "campo_obrigatorio",
    ("fazerCheckin", "422"): "campo_obrigatorio",
    ("fazerCheckout", "422"): "campo_obrigatorio",
    # Lote 6: mais 15 pares críticos por risco (blindagem do perímetro de autenticação: 401 nao_autenticado)
    ("publicarVaga", "401"): "nao_autenticado",
    ("cancelarVaga", "401"): "nao_autenticado",
    ("cancelarPosicao", "401"): "nao_autenticado",
    ("candidatar", "401"): "nao_autenticado",
    ("retirarCandidatura", "401"): "nao_autenticado",
    ("fazerCheckin", "401"): "nao_autenticado",
    ("fazerCheckout", "401"): "nao_autenticado",
    ("confirmarCheckinManual", "401"): "nao_autenticado",
    ("reabrirPorAtraso", "401"): "nao_autenticado",
    ("avaliar", "401"): "nao_autenticado",
    ("bloquear", "401"): "nao_autenticado",
    ("denunciar", "401"): "nao_autenticado",
    ("contestarSuspensao", "401"): "nao_autenticado",
    ("pedirRevisaoDespacho", "401"): "nao_autenticado",
    ("candidatosDaVaga", "401"): "nao_autenticado",
    # Lote 7: mais 15 pares críticos por risco (regras de negócio: 422 validações e perfis)
    ("painelEstabelecimento", "422"): "campo_obrigatorio",
    ("candidatar", "422"): "campo_obrigatorio",
    ("retirarCandidatura", "422"): "campo_obrigatorio",
    ("reabrirPorAtraso", "422"): "campo_obrigatorio",
    ("confirmarCheckinManual", "422"): "campo_obrigatorio",
    ("detalheVaga", "422"): "campo_obrigatorio",
    ("candidatosDaVaga", "422"): "campo_obrigatorio",
    ("republicarVaga", "422"): "campo_obrigatorio",
    ("avisarACaminho", "422"): "campo_obrigatorio",
    ("configuracaoDoApp", "422"): "campo_obrigatorio",
    ("criarPerfilProfissional", "422"): "perfil_incompativel",
    ("vagasAbertas", "422"): "perfil_incompativel",
    ("minhasCandidaturas", "422"): "perfil_incompativel",
    ("meusEstabelecimentos", "422"): "perfil_incompativel",
    # Lote 8: mais 15 pares críticos por risco (422 de negócio, 403 e perímetro 401)
    ("registrarEvento", "422"): "campo_obrigatorio",
    ("escolherCandidato", "401"): "nao_autenticado",
    ("minhasCandidaturas", "401"): "nao_autenticado",
    ("vagasAbertas", "401"): "nao_autenticado",
    ("detalheVaga", "401"): "nao_autenticado",
    ("republicarVaga", "401"): "nao_autenticado",
    ("meusTurnos", "401"): "nao_autenticado",
    ("contatoDoTurno", "401"): "nao_autenticado",
    ("avisarACaminho", "401"): "nao_autenticado",
    ("painelEstabelecimento", "401"): "nao_autenticado",
    ("meusEstabelecimentos", "401"): "nao_autenticado",
    ("meuEstabelecimento", "401"): "nao_autenticado",
    ("equipeDeConfianca", "401"): "nao_autenticado",
    ("membrosDoEstabelecimento", "401"): "nao_autenticado",
    ("situacaoDaConta", "401"): "nao_autenticado",
    # Lote 9: mais 15 pares críticos por risco (regras de negócio 422 e perímetro 401)
    ("criteriosDeNotificacao", "422"): "perfil_incompativel",
    ("incluirNaEquipe", "422"): "perfil_incompativel",
    ("removerDaEquipe", "422"): "perfil_incompativel",
    ("minhaConta", "401"): "nao_autenticado",
    ("meuPerfilProfissional", "401"): "nao_autenticado",
    ("atualizarPerfilProfissional", "401"): "nao_autenticado",
    ("criarPerfilProfissional", "401"): "nao_autenticado",
    ("cadastrarEstabelecimento", "401"): "nao_autenticado",
    ("criteriosDeNotificacao", "401"): "nao_autenticado",
    ("incluirNaEquipe", "401"): "nao_autenticado",
    ("removerDaEquipe", "401"): "nao_autenticado",
    ("perfilPublico", "401"): "nao_autenticado",
    ("registrarDispositivo", "401"): "nao_autenticado",
    ("removerDispositivo", "401"): "nao_autenticado",
    ("registrarEvento", "401"): "nao_autenticado",
    # Lote 10: última RPC vigiada para encerramento do perímetro de autenticação
    ("criarConta", "401"): "nao_autenticado",
    # Suporte por e-mail a partir do turno (contrato 0.2.40)
    ("abrirSuporte", "401"): "nao_autenticado",
    ("abrirSuporte", "403"): "sem_permissao",
    ("abrirSuporte", "404"): "nao_encontrado",
    ("abrirSuporte", "422"): "campo_obrigatorio",
    ("abrirSuporte", "429"): "limite_excedido",
    # Republicar posições restantes do modo seleção em urgência (contrato 0.2.41)
    ("republicarPosicoesRestantes", "401"): "nao_autenticado",
    ("republicarPosicoesRestantes", "403"): "sem_permissao",
    ("republicarPosicoesRestantes", "404"): "nao_encontrado",
    ("republicarPosicoesRestantes", "422"): "republicacao_indisponivel",
    # A casa para de procurar gente para a vaga (contrato 0.2.138)
    ("valoresParaComparar", "401"): "nao_autenticado",
    ("pararDeProcurar", "401"): "nao_autenticado",
    ("pararDeProcurar", "403"): "sem_permissao",
    ("pararDeProcurar", "404"): "nao_encontrado",
    ("pararDeProcurar", "409"): "vaga_encerrada",
    ("pararDeProcurar", "422"): "campo_obrigatorio",
    # Verificação de identidade (RN14, contrato 0.2.50, cartão 86CC7PW3). As três
    # operações entram vigiadas desde o nascimento, com os dez pares que o contrato
    # declara: nasceram com cenário em `contrato-respostas.sql`, então não há dívida a
    # declarar em ISENTAS. Entrar aqui no mesmo PR que cria a RPC é mais barato que entrar
    # depois: o cenário de recusa ainda está fresco na cabeça de quem escreveu a regra.
    ("minhaIdentidadeStatus", "401"): "nao_autenticado",
    ("minhaIdentidadeStatus", "403"): "sem_permissao",
    ("solicitarUploadVerificacao", "401"): "nao_autenticado",
    ("solicitarUploadVerificacao", "403"): "sem_permissao",
    ("solicitarUploadVerificacao", "409"): "verificacao_indisponivel",
    ("solicitarUploadVerificacao", "422"): "campo_invalido",
    ("confirmarEnvioVerificacao", "401"): "nao_autenticado",
    ("confirmarEnvioVerificacao", "403"): "sem_permissao",
    ("confirmarEnvioVerificacao", "409"): "verificacao_indisponivel",
    ("confirmarEnvioVerificacao", "422"): "evidencia_incompleta",
    # Listar e desfazer bloqueios (RF26, UC17, contrato 0.2.51, cartão Y18NMyPo). Entram
    # vigiadas desde o nascimento, com cenário em `contrato-respostas.sql`.
    ("listarBloqueios", "401"): "nao_autenticado",
    ("listarBloqueios", "403"): "sem_permissao",
    ("desbloquear", "401"): "nao_autenticado",
    ("desbloquear", "403"): "sem_permissao",
    ("desbloquear", "404"): "nao_encontrado",
    ("desbloquear", "422"): "campo_invalido",
    # Serviços e regiões (F2, contrato 0.2.53).
    ("definirServicos", "401"): "nao_autenticado",
    ("definirServicos", "403"): "sem_permissao",
    ("definirServicos", "404"): "nao_encontrado",
    ("definirServicos", "422"): "campo_invalido",
    ("definirRegioesAtendidas", "401"): "nao_autenticado",
    ("definirRegioesAtendidas", "403"): "sem_permissao",
    ("definirRegioesAtendidas", "404"): "nao_encontrado",
    ("definirRegioesAtendidas", "422"): "campo_invalido",
    # Apresentação e filtro de contato (F2, contrato 0.2.53, RN26/RN38).
    ("atualizarApresentacaoProfissional", "401"): "nao_autenticado",
    ("atualizarApresentacaoProfissional", "403"): "sem_permissao",
    ("atualizarApresentacaoProfissional", "404"): "nao_encontrado",
    ("atualizarApresentacaoProfissional", "422"): "campo_invalido",
    # Leitura do próprio perfil completo (F2, contrato 0.2.53, RN26).
    ("meuPerfilDetalhado", "401"): "nao_autenticado",
    ("meuPerfilDetalhado", "403"): "sem_permissao",   # RN46: perfil_rico desligado (contrato 0.2.60)
    ("meuPerfilDetalhado", "404"): "nao_encontrado",
    ("meuPerfilDetalhado", "422"): "perfil_incompativel",
    # Resolver serviço (fatia F1, contrato 0.2.52, RN44)
    ("resolverServico", "401"): "nao_autenticado",
    ("resolverServico", "422"): "campo_invalido",
    # B4a: upload privado e ciclo de vida da foto (RN37, contrato 0.2.57).
    ("solicitarUploadMidia", "401"): "nao_autenticado",
    ("solicitarUploadMidia", "403"): "sem_permissao",
    ("solicitarUploadMidia", "422"): "midia_invalida",
    ("confirmarUploadMidia", "401"): "nao_autenticado",
    ("confirmarUploadMidia", "403"): "sem_permissao",
    ("confirmarUploadMidia", "404"): "nao_encontrado",
    ("confirmarUploadMidia", "422"): "evidencia_incompleta",
    ("removerMidia", "401"): "nao_autenticado",
    ("removerMidia", "403"): "sem_permissao",
    ("removerMidia", "404"): "nao_encontrado",
    ("minhasMidias", "401"): "nao_autenticado",
    ("minhasMidias", "403"): "sem_permissao",
    # Nova análise de foto recusada (contrato 0.2.54; LGPD art. 20): vigiada desde o nascimento.
    ("pedirNovaAnaliseMidia", "401"): "nao_autenticado",
    ("pedirNovaAnaliseMidia", "403"): "sem_permissao",
    ("pedirNovaAnaliseMidia", "404"): "nao_encontrado",
    ("pedirNovaAnaliseMidia", "409"): "midia_indisponivel",
    # Chamada direta, F4 parte A (contrato 0.2.55): vigiada desde o nascimento.
    ("chamarProfissional", "401"): "nao_autenticado",
    ("chamarProfissional", "403"): "sem_permissao",
    ("chamarProfissional", "404"): "nao_encontrado",
    ("chamarProfissional", "409"): "chamada_ja_aberta",
    ("chamarProfissional", "422"): "profissional_indisponivel",
    # Chamada direta, F4 partes B e C (0.2.55, 0.2.56): implementadas em #423 e #425.
    ("detalheChamada", "401"): "nao_autenticado",
    ("detalheChamada", "403"): "sem_permissao",
    ("detalheChamada", "404"): "nao_encontrado",
    ("minhasChamadas", "401"): "nao_autenticado",
    ("minhasChamadas", "403"): "sem_permissao",
    ("minhasChamadas", "422"): "campo_invalido",
    ("definirPreferenciaChamadas", "401"): "nao_autenticado",
    ("definirPreferenciaChamadas", "403"): "sem_permissao",
    ("definirPreferenciaChamadas", "404"): "nao_encontrado",
    ("definirPreferenciaChamadas", "422"): "campo_obrigatorio",
    # Busca de profissionais (0.2.88): vigiada desde o nascimento.
    ("buscarProfissionais", "401"): "nao_autenticado",
    ("buscarProfissionais", "403"): "sem_permissao",
    ("buscarProfissionais", "422"): "campo_obrigatorio",
    ("buscarProfissionais", "429"): "limite_excedido",
    # aceitar_termos (0.2.90): 401 sem sessão, 404 login sem conta, 422 versão vazia (campo_obrigatorio) ou não publicada.
    ("aceitarTermos", "401"): "nao_autenticado",
    ("aceitarTermos", "404"): "nao_encontrado",
    ("aceitarTermos", "422"): "campo_invalido",
    # convidar_membro e aceitar_convite_membro (0.2.73), chamadas pelos nomes do contrato (B-052).
    # O 404 de convidarMembro está em ISENTAS: quem não é administrador da casa leva 403 antes.
    ("convidarMembro", "401"): "nao_autenticado",
    ("convidarMembro", "403"): "sem_permissao",
    ("convidarMembro", "422"): "campo_invalido",
    ("aceitarConviteMembro", "401"): "nao_autenticado",
    ("aceitarConviteMembro", "403"): "convite_de_outro_email",
    ("aceitarConviteMembro", "422"): "convite_invalido",
    ("removerMembro", "401"): "nao_autenticado",
    ("removerMembro", "403"): "sem_permissao",
    ("removerMembro", "404"): "nao_encontrado",
    ("removerMembro", "422"): "ultimo_administrador",
    ("transferirAdministracao", "401"): "nao_autenticado",
    ("transferirAdministracao", "403"): "sem_permissao",
    ("transferirAdministracao", "404"): "nao_encontrado",
    ("responderChamada", "401"): "nao_autenticado",
    ("responderChamada", "403"): "sem_permissao",
    ("responderChamada", "404"): "nao_encontrado",
    ("responderChamada", "409"): "chamada_indisponivel",
    ("responderChamada", "422"): "campo_invalido",
    ("cancelarChamada", "401"): "nao_autenticado",
    ("cancelarChamada", "403"): "sem_permissao",
    ("cancelarChamada", "404"): "nao_encontrado",
    ("cancelarChamada", "409"): "chamada_indisponivel",
    ("publicarAPartirDaChamada", "401"): "nao_autenticado",
    ("publicarAPartirDaChamada", "403"): "sem_permissao",
    ("publicarAPartirDaChamada", "404"): "nao_encontrado",
    ("publicarAPartirDaChamada", "409"): "vaga_encerrada",
    ("publicarAPartirDaChamada", "422"): "campo_obrigatorio",
    # Sair da equipe de confiança (contrato 0.2.72; LGPD art. 18): vigiada desde o nascimento.
    ("sair_da_equipe", "401"): "nao_autenticado",
    ("sair_da_equipe", "403"): "sem_permissao",
    ("sair_da_equipe", "422"): "campo_invalido",
    # Check-in por código (0.2.68, PR5 do B-CHECKIN-BACK): a casa gera ou revê o código.
    ("gerarCodigoCheckin", "401"): "nao_autenticado",
    ("gerarCodigoCheckin", "403"): "sem_permissao",
    ("gerarCodigoCheckin", "404"): "nao_encontrado",
    ("gerarCodigoCheckin", "409"): "checkin_ja_confirmado",
    ("gerarCodigoCheckin", "422"): "campo_obrigatorio",
    # O profissional valida (PR7): o 422 sai por response.status, sem raise (D2), e o harness o lê.
    ("validarCodigoCheckin", "401"): "nao_autenticado",
    ("validarCodigoCheckin", "403"): "sem_permissao",
    ("validarCodigoCheckin", "404"): "nao_encontrado",
    ("validarCodigoCheckin", "409"): "checkin_ja_confirmado",
    ("validarCodigoCheckin", "422"): "codigo_invalido",
    # Vaga pelo link, sem login (0.2.100, web B5; B-037): vigiada desde o nascimento.
    ("vagaPublica", "404"): "nao_encontrado",
    # Escala de evento em lote (0.2.96, RF19; B-031): vigiada desde o nascimento.
    ("publicarEscala", "401"): "nao_autenticado",
    ("publicarEscala", "403"): "sem_permissao",
    ("publicarEscala", "422"): "campo_invalido",
    # Autenticação com dispositivo confiável 30d (0.2.112): RPC vigiada desde o nascimento.
    ("estadoAutenticacao", "401"): "nao_autenticado",
}

# Pares que o portão não consegue medir por aqui, com o motivo. Separados dos "ainda não
# vigiados" porque são coisas diferentes: estes nunca vão entrar pela colheita no banco.
ISENTAS = {
    # 0.2.103: uuid malformado o PostgREST recusa antes da função (22P02, 400); não é código nosso.
    ("membrosDoEstabelecimento", "400"): "recusa do PostgREST para uuid inválido, antes da função; fala só do formato",
    # O espelho inclui F1/F2/F4 e B4c, entregues em PRs próprios. Lista fechada:
    # ao implementar uma dessas operações, trocar a isenção por cenário e VIGIADAS.
    **{
        (op, status): "contrato 0.2.57 antecipado; implementação em outra fatia"
        for op, statuses in {
            "listarRegioesAdministrativas": ("401",),
            "listarEspecialidades": ("401",),
        }.items()
        for status in statuses
    },
    ("transferirAdministracao", "422"): "inalcançável: o contrato declara RegraRecusou, mas o corpo só recusa com 401, 403 e 404 (membro que não é da casa, inclusive id nulo, leva 404)",
    # Supabase Auth (GoTrue), fora do Postgres
    ("entrarDemonstracao", "429"): "limite de tentativas do Supabase Auth, fora do Postgres",
    ("pedirCodigo", "429"): "limite de reenvio do Supabase Auth, fora do Postgres",
    ("confirmarCodigo", "401"): "validação de código é executada pelo Supabase Auth (GoTrue), fora do Postgres",
    ("renovarSessao", "401"): "renovação de sessão é executada pelo Supabase Auth (GoTrue), fora do Postgres",
    # PostgREST direto em tabela, fora do harness de RPC
    ("listarFuncoes", "401"): "leitura direta de tabela via PostgREST, fora do harness de RPC",
    ("listarRegioesAdministrativas", "401"): "leitura direta de tabela via PostgREST, fora do harness de RPC",
    ("listarEspecialidades", "401"): "leitura direta de tabela via PostgREST, fora do harness de RPC",
    # Edge Functions (testadas em Deno pelo job de Edge Functions da CI)
    # Área da equipe (0.2.152): parte 1, na Edge Function equipe.
    ("equipeEntrada", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipePedirCodigo", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipePedirCodigo", "429"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipePedirCodigo", "503"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConfirmarCodigo", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConfirmarCodigo", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConfirmarCodigo", "429"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeAceitarTermo", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeAceitarTermo", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeAceitarTermo", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeSair", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeFila", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeFila", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeCaso", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeCaso", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeCaso", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeAssumir", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeAssumir", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeAssumir", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeAssumir", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipePassar", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipePassar", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipePassar", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipePassar", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeMostrarQuemDenunciou", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeMostrarQuemDenunciou", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeMostrarQuemDenunciou", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeMostrarQuemDenunciou", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1013) e a resposta, de supabase/functions/equipe/index_test.ts",
    # Área da equipe (0.2.155): parte 2, as ações.
    ("equipeVagasDoCaso", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeVagasDoCaso", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeVagasDoCaso", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeVagasDoCaso", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirOcultar", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirOcultar", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirOcultar", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirOcultar", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeOcultar", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeOcultar", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeOcultar", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeOcultar", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirReexibir", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirReexibir", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirReexibir", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirReexibir", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeReexibir", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeReexibir", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeReexibir", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeReexibir", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirSeparar", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirSeparar", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirSeparar", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeConferirSeparar", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeSeparar", "409"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeSeparar", "422"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeSeparar", "403"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("equipeSeparar", "404"): "Edge Function equipe: a regra é de privado.equipe_* (pgTAP 1017) e a resposta, de supabase/functions/equipe/index_test.ts",
    ("entrarDemonstracao", "404"): "código ou e-mail de demonstração inexistente é recusado pela Edge Function entrar-demonstracao",
    ("exportarMeusDados", "401"): "ausência de credencial JWT é tratada pela Edge Function exportar-meus-dados",
    ("exportarMeusDados", "404"): "usuário inexistente é tratado pela Edge Function exportar-meus-dados",
    ("exportarMeusDados", "405"): "método não permitido é decidido pela Edge Function, não pelo banco",
    ("exportarTurnos", "401"): "ausência de credencial JWT é tratada pela Edge Function exportar-turnos",
    ("exportarTurnos", "403"): "permissão de membro é tratada pela Edge Function exportar-turnos",
    ("exportarTurnos", "405"): "método não permitido é decidido pela Edge Function exportar-turnos",
    ("exportarTurnos", "422"): "validação de parâmetros de exportação é tratada pela Edge Function exportar-turnos",
    ("excluirConta", "401"): "validação de credencial JWT é feita pela Edge Function excluir-conta",
    ("excluirConta", "405"): "método não permitido é decidido pela Edge Function excluir-conta",
    ("excluirConta", "422"): "confirmação explícita no corpo ({ confirmar: true }) é exigida pela Edge Function excluir-conta",
    # A ler-midia (0.2.82) é chamada pela URL que a leitura entrega, sem sessão; as recusas são da
    # Edge Function e estão em supabase/functions/ler-midia/index_test.ts. A decisão do banco que
    # vira o 404 (privado.resolver_link_leitura_midia) está no pgTAP 858.
    ("lerMidia", "404"): "link inválido, vencido, esgotado ou sem vínculo: o 404 único é decidido pela Edge Function ler-midia (Deno + pgTAP 858)",
    ("lerMidia", "405"): "método não permitido é decidido pela Edge Function ler-midia",
    ("lerMidia", "502"): "falha do Storage ao servir a miniatura, tratada pela Edge Function ler-midia",
    ("lerMidia", "503"): "banco indisponível para a Edge Function ler-midia",
    # Autenticação com dispositivo confiável 30d (0.2.112): Edge Functions em Deno, testadas no job de Edge Functions da CI (pgTAP 901 cobre as funções privadas de banco).
    ("autenticarSenha", "401"): "credenciais inválidas ou senha não definida são tratadas pela Edge Function autenticar-senha (Deno)",
    ("autenticarSenha", "422"): "validação de e-mail, senha e cabeçalhos é feita pela Edge Function autenticar-senha (Deno)",
    ("autenticarSenha", "429"): "rate limit por e-mail/IP é aplicado pela Edge Function autenticar-senha (Deno + pgTAP 901)",
    ("autenticarSenha", "503"): "falha fechada do HMAC sem pepper e indisponibilidade/timeout do GoTrue são tratados pela Edge Function Deno, com testes em supabase/functions/autenticar-senha/; fora da colheita SQL",
    ("confirmarDispositivoOtp", "401"): "código OTP inválido ou sessão inválida são tratados pela Edge Function confirmar-dispositivo-otp (Deno)",
    ("confirmarDispositivoOtp", "409"): "desafio já consumido ou estado inválido é tratado pela Edge Function confirmar-dispositivo-otp (Deno + pgTAP 901)",
    ("confirmarDispositivoOtp", "410"): "desafio expirado ou limite de tentativas esgotado é tratado pela Edge Function confirmar-dispositivo-otp (Deno + pgTAP 901)",
    ("confirmarDispositivoOtp", "422"): "validação de finalidade, código e desafio é feita pela Edge Function confirmar-dispositivo-otp (Deno)",
    ("confirmarDispositivoOtp", "429"): "rate limit de confirmação OTP é aplicado pela Edge Function confirmar-dispositivo-otp (Deno + pgTAP 901)",
    ("reenviarDispositivoOtp", "409"): "desafio já consumido ou estado inválido é tratado pela Edge Function reenviar-dispositivo-otp (Deno + pgTAP 901)",
    ("reenviarDispositivoOtp", "410"): "desafio expirado é tratado pela Edge Function reenviar-dispositivo-otp (Deno + pgTAP 901)",
    ("reenviarDispositivoOtp", "422"): "validação de desafio_id é feita pela Edge Function reenviar-dispositivo-otp (Deno)",
    ("reenviarDispositivoOtp", "429"): "cooldown e limite de reenvio OTP são aplicados pela Edge Function reenviar-dispositivo-otp (Deno + pgTAP 901)",
    ("definirSenha", "401"): "validação de Bearer JWT e dispositivo verificado é feita pela Edge Function definir-senha (Deno)",
    ("definirSenha", "422"): "política de senha é validada pela Edge Function definir-senha (Deno)",
    ("definirSenha", "429"): "rate limit de definição de senha é aplicado pela Edge Function definir-senha (Deno)",
    ("revogarDispositivos", "401"): "validação de Bearer JWT e dispositivo verificado é feita pela Edge Function revogar-dispositivos (Deno)",
    ("revogarDispositivos", "429"): "rate limit de revogação de dispositivos é aplicado pela Edge Function revogar-dispositivos (Deno)",
    # Login social Apple e Google (0.2.117): Edge Function em Deno, testada no job de Edge Functions da CI (pgTAP 902 cobre o banco).
    ("autenticarSocial", "401"): "código PKCE ou ID token inválido/reutilizado ou identidade social ausente é tratado pela Edge Function autenticar-social (Deno + pgTAP 902)",
    ("autenticarSocial", "403"): "assinatura B-116 ausente ou inválida na Web é recusada fail-closed pela Edge Function autenticar-social (Deno)",
    ("autenticarSocial", "409"): "conflito explícito de identidade, replay de transação PKCE ou replay de id_token é tratado pela Edge Function autenticar-social (Deno + pgTAP 902)",
    ("autenticarSocial", "410"): "transação OAuth PKCE expirada é tratada pela Edge Function autenticar-social (Deno + pgTAP 902)",
    ("autenticarSocial", "422"): "validação de provedor, fluxo, plataforma e credenciais é feita pela Edge Function autenticar-social (Deno)",
    ("autenticarSocial", "429"): "rate limit por IP de login social é aplicado pela Edge Function autenticar-social (Deno)",
}


# Operações que o contrato 0.2.52 a 0.2.57 declara e que ainda não têm RPC (contratação
# direta, fatias F2 a F4). Diferente de ISENTAS: estas VÃO entrar pela colheita, e cada uma
# sai daqui no PR que a implementa. Operação pendente que ganha resposta colhida reprova.
PENDENTES = {
    **{op: "contratação direta, ainda sem implementação" for op in (
        "listarEspecialidades", "listarRegioesAdministrativas")},
    # Múltiplos membros de estabelecimento (0.2.73): as quatro operações (convidarMembro,
    # aceitarConviteMembro, removerMembro, transferirAdministracao) saíram daqui no B-052, com os
    # nomes de parâmetro do contrato.
    # Escala de evento (0.2.96): o espelho 0.2.100 entra antes da RPC, que chega no PR #537. Sai daqui
    # no PR que a implementa.
    # Upload de mídia v2 (0.2.119, frila-docs#309): espelho 0.2.120 entra antes da RPC; sai daqui no PR
    # que implementar solicitar_upload_midia_v2.
    "solicitarUploadMidiaV2": "upload de mídia v2 (0.2.119, frila-docs#309), ainda sem implementação na develop",
    # Denúncia urgente (contrato 0.2.139–0.2.141): `denunciar` já responde; as três da página pública
    # entram antes da RPC. Cada uma sai daqui no PR que a implementa, com as recusas em VIGIADAS. Não
    # vão para ISENTAS: a isenção por par seguiria valendo depois de a função nascer, sem medir a recusa.
    **{op: "denúncia urgente (0.2.139), ainda sem implementação na develop" for op in (
        "notificarConteudo", "acompanharDenuncia", "contestarDecisao")},
}

def recusas_declaradas(doc):
    """operationId -> conjunto de status de recusa que o contrato declara."""
    fora = {}
    for item in (doc.get("paths") or {}).values():
        for metodo in ("get", "post"):
            op = item.get(metodo)
            if not op:
                continue
            for codigo in (op.get("responses") or {}):
                if str(codigo)[0] in "45":
                    fora.setdefault(op["operationId"], set()).add(str(codigo))
    return fora


def schemas_por_operacao(doc):
    """operationId -> schema do corpo JSON de sucesso, para cada operação do contrato.

    Varre **todos** os caminhos, e não só `/rpc/`. As Edge Functions vivem em
    `/functions/v1/` e ficavam de fora: a resposta delas podia ganhar campo, perder campo
    obrigatório ou trocar nome, e nenhum portão avisava.

    Qualquer 2xx serve, e não só o 200: a `excluirConta` responde **202**, e exigir 200
    deixaria de fora justamente a operação que mexe em conta.
    """
    fora = {}
    for item in doc.get("paths", {}).values():
        for metodo in ("get", "post"):
            op = item.get(metodo)
            if not op:
                continue
            for codigo, resposta in (op.get("responses") or {}).items():
                if not str(codigo).startswith("2"):
                    continue
                corpo = (resposta.get("content") or {}).get("application/json", {})
                if "schema" in corpo:
                    fora[op["operationId"]] = corpo["schema"]
                    break
    return fora


def chaves_nao_declaradas(schema, valor, doc, caminho="$"):
    """Chaves presentes no corpo que o schema não declara, com o caminho de cada uma.

    Percorre só o que o contrato descreve: onde o schema não diz nada sobre a forma
    (`type` ausente, `oneOf`, objeto livre), a função não inventa exigência.
    """
    schema = resolve(schema, doc)
    achados = []

    if schema.get("type") == "object" or "properties" in schema:
        props = schema.get("properties", {})
        if isinstance(valor, dict):
            if props and schema.get("additionalProperties") is not False:
                for k in valor:
                    if k not in props:
                        achados.append(f"{caminho}.{k}")
            for k, v in valor.items():
                if k in props:
                    achados += chaves_nao_declaradas(props[k], v, doc, f"{caminho}.{k}")
    elif schema.get("type") == "array" or "items" in schema:
        if isinstance(valor, list) and "items" in schema:
            for i, v in enumerate(valor):
                achados += chaves_nao_declaradas(schema["items"], v, doc, f"{caminho}[{i}]")

    return achados


def varrer_colecoes(schema, valor, doc, caminho="$"):
    """Varre o corpo colhido confrontando com o schema para medir o tamanho de cada coleção (array).

    Retorna um dicionário {caminho: [tamanhos_encontrados]}.
    Coleção com tamanho 0 em todas as amostras colhidas significa que o schema
    de seus itens nunca foi exercitado pelo portão, deixando chaves extras,
    ausentes ou de tipos divergentes passarem sem validação.
    """
    schema = resolve(schema, doc)
    achados = {}
    if schema.get("type") == "array" or "items" in schema:
        if isinstance(valor, list):
            achados.setdefault(caminho, []).append(len(valor))
            if "items" in schema:
                for v in valor:
                    sub = varrer_colecoes(schema["items"], v, doc, f"{caminho}[]")
                    for k, s in sub.items():
                        achados.setdefault(k, []).extend(s)
    elif schema.get("type") == "object" or "properties" in schema:
        props = schema.get("properties", {})
        if isinstance(valor, dict):
            for k, v in valor.items():
                if k in props:
                    sub = varrer_colecoes(
                        props[k], v, doc, f"{caminho}.{k}" if caminho != "$" else f"$.{k}"
                    )
                    for sk, s in sub.items():
                        achados.setdefault(sk, []).extend(s)
    return achados


def resolve(schema, doc):
    """Segue um `$ref` interno até o schema de verdade. Só `#/…`, que é o que o contrato usa."""
    visto = 0
    while isinstance(schema, dict) and "$ref" in schema and visto < 20:
        ref = schema["$ref"]
        if not ref.startswith("#/"):
            return schema
        alvo = doc
        for parte in ref[2:].split("/"):
            alvo = alvo[parte]
        schema = alvo
        visto += 1
    return schema if isinstance(schema, dict) else {}


def codigos(valor):
    """Normaliza um code ou uma lista de codes aceitos pelo mesmo par de status."""
    if valor is None:
        return set()
    if isinstance(valor, (tuple, list, set)):
        return set(valor)
    return {valor}


def main():
    doc = carrega_contrato()
    por_op = schemas_por_operacao(doc)
    erro_schema = doc["components"]["schemas"]["Erro"]

    colhidas = []
    for linha in sys.stdin:
        linha = linha.strip()
        if not linha.startswith("{"):
            continue
        colhidas.append(json.loads(linha))

    if not colhidas:
        print("✗ Nenhuma resposta colhida. O harness SQL não produziu saída.", file=sys.stderr)
        return 1

    falhas = []
    validadas = set()
    colecoes_observadas = {}

    for item in colhidas:
        op, corpo = item["op"], item["corpo"]

        # As entradas da direção contrato-à-frente não são corpo de sucesso: elas trazem
        # `{"status": n}`, e quem as julga é o bloco de promessas, mais abaixo.
        if op.startswith("promete:"):
            continue

        if op.startswith("erro:"):
            codigo = op.split(":", 1)[1]
            schema = erro_schema
            rotulo = f"recusa {codigo}"
            if corpo is None:
                falhas.append(f"{rotulo}: a chamada não recusou — nenhum envelope para conferir")
                continue
            if corpo.get("code") != codigo:
                falhas.append(f"{rotulo}: o envelope veio com code '{corpo.get('code')}'")
        else:
            if op not in por_op:
                falhas.append(f"{op}: colhida, mas o contrato não descreve resposta 200 para ela")
                continue
            schema = por_op[op]
            rotulo = op
            validadas.add(op)
            achados_cols = varrer_colecoes(schema, corpo, doc)
            for cam, tam in achados_cols.items():
                colecoes_observadas.setdefault((op, cam), []).extend(tam)

        # O schema da operação é validado **com `components` pendurado na raiz**, e não
        # resolvido antes. Resolver o `$ref` de cima deixava os `$ref` de dentro sem base:
        # `#/components/schemas/Uuid` passava a ser procurado dentro do próprio sub-schema,
        # e a validação morria com `PointerToNowhere`. Medido.
        v = Draft202012Validator({"components": doc["components"], **schema})
        for e in sorted(v.iter_errors(corpo), key=lambda e: list(e.path)):
            onde = "$" + "".join(f"[{p!r}]" if isinstance(p, int) else f".{p}" for p in e.path)
            falhas.append(f"{rotulo}: {onde} {e.message}")

        for extra in chaves_nao_declaradas(schema, corpo, doc):
            falhas.append(f"{rotulo}: {extra} não está declarada no contrato")

    # ── A direção contrato-à-frente ───────────────────────────────────────────
    #
    # `promete:<operacao>:<status>` traz o status que a tentativa de fato produziu. O
    # portão não pergunta "o corpo casa"; pergunta "a recusa que o contrato promete
    # aconteceu".
    declaradas = recusas_declaradas(doc)
    observados = {}
    for item in colhidas:
        if not item["op"].startswith("promete:"):
            continue
        _, operacao, esperado = item["op"].split(":", 2)
        corpo = item["corpo"] or {}
        observados.setdefault((operacao, esperado), []).append(
            (corpo.get("status"), corpo.get("code"))
        )

    promessas_quebradas = []
    for par, codigo_esperado in sorted(VIGIADAS.items()):
        operacao, esperado = par
        if esperado not in declaradas.get(operacao, set()):
            # O contrato deixou de prometer. Não é falha do código — é a lista que
            # envelheceu, e ela tem de dizer isso em voz alta em vez de passar verde.
            promessas_quebradas.append(
                f"{operacao}: o contrato não declara mais {esperado}, e o par está em "
                f"VIGIADAS. Tire-o da lista no mesmo PR que mudou o contrato"
            )
            continue
        vistos = observados.get(par)
        if vistos is None:
            promessas_quebradas.append(
                f"{operacao}: o contrato promete {esperado} e a colheita não tentou. "
                f"Sem cenário em contrato-respostas.sql, este par não está medido"
            )
        elif not any(str(st) == esperado for st, cd in vistos):
            status_vistos = [st for st, cd in vistos]
            promessas_quebradas.append(
                f"{operacao}: o contrato promete {esperado} e o código devolveu "
                f"{', '.join(str(v) for v in status_vistos)}"
            )
        elif codigo_esperado is not None and not any(
            str(st) == esperado and bool(codigos(codigo_esperado) & codigos(cd))
            for st, cd in vistos
        ):
            codigos_vistos = [cd for st, cd in vistos if str(st) == esperado]
            promessas_quebradas.append(
                f"{operacao}: o contrato promete {esperado} com code '{codigo_esperado}', "
                f"mas o código devolveu code {codigos_vistos}"
            )

    # ISENTAS obsoleta deve reprovar: toda entrada de ISENTAS precisa ainda existir no contrato.
    for par, motivo in sorted(ISENTAS.items()):
        operacao, esperado = par
        if esperado not in declaradas.get(operacao, set()):
            promessas_quebradas.append(
                f"{operacao}: o contrato não declara mais {esperado}, e o par está em "
                f"ISENTAS. Tire-o da lista no mesmo PR que mudou o contrato"
            )

    # Todo par declarado no contrato precisa estar vigiado em VIGIADAS ou isento em ISENTAS.
    # Operação ou recusa nova solta quebra o portão.
    todas_declaradas = {(op, st) for op, sts in declaradas.items() for st in sts}
    nao_vigiados_pares = sorted(par for par in todas_declaradas - set(VIGIADAS) - set(ISENTAS)
                                if par[0] not in PENDENTES)
    for op in sorted(set(PENDENTES) & ({o for o, _ in observados} | validadas)):
        promessas_quebradas.append(f"{op}: tem resposta colhida e continua em PENDENTES. Tire-a da lista")
    nao_vigiados = len(nao_vigiados_pares)
    for operacao, esperado in nao_vigiados_pares:
        promessas_quebradas.append(
            f"{operacao}: o contrato declara recusa {esperado}, mas o par não está vigiado "
            f"em VIGIADAS nem isento em ISENTAS. Cubra-o em scripts/contrato-respostas.sql "
            f"ou justifique em ISENTAS"
        )

    vigiadas_ok = sum(
        1
        for par in VIGIADAS
        if par[1] in declaradas.get(par[0], set())
        and observados.get(par) is not None
        and any(str(st) == par[1] for st, _ in observados[par])
        and (
            VIGIADAS[par] is None
            or any(
                str(st) == par[1]
                and bool(codigos(VIGIADAS[par]) & codigos(cd))
                for st, cd in observados[par]
            )
        )
    )

    # Inventário: operação do contrato que ainda não tem implementação. Não é falha — é o
    # que falta do Sprint 2 em diante —, mas é o número que diz o quanto este portão
    # cobre, e ele tem de sair na saída para ninguém achar que cobre tudo.
    sem_cobertura = sorted(set(por_op) - validadas - set(FORA_DO_ALCANCE))
    fora_do_alcance = sorted(set(por_op) & set(FORA_DO_ALCANCE) - validadas)

    print(f"Operações do contrato com resposta 200: {len(por_op)}")
    print(f"Validadas com corpo real:               {len(validadas)}")
    print(f"Envelopes de recusa conferidos:         {sum(1 for i in colhidas if i['op'].startswith('erro:'))}")
    if sem_cobertura:
        print(f"\nAinda sem implementação ({len(sem_cobertura)}), e por isso fora deste portão:")
        for op in sem_cobertura:
            print(f"    {op}")

    # Em seção própria, e nomeando o motivo: operação que este portão nunca vai cobrir não
    # pode se parecer com operação que alguém ainda vai implementar. Sem isto, a lista de
    # "sem cobertura" encolhe sozinha com o tempo e passa a parecer que o portão cobre tudo.
    if fora_do_alcance:
        print(f"\nFora do alcance deste portão ({len(fora_do_alcance)}), e por quê:")
        for op in fora_do_alcance:
            print(f"    {op}: {FORA_DO_ALCANCE[op]}")

    print(f"\nContrato à frente do código — pares (operação, status) de recusa:")
    print(f"    declarados no contrato: {sum(len(v) for v in declaradas.values())}")
    print(f"    vigiados e alcançados:  {vigiadas_ok} de {len(VIGIADAS)}")
    print(f"    isentos, com motivo:    {len(ISENTAS)}")
    print(f"    ainda não vigiados:     {nao_vigiados}")
    print(f"    operações pendentes:    {len(PENDENTES)}")

    # ── Auditoria de coleções declaradas e exercitadas ─────────────────────────
    #
    # Uma coleção colhida vazia (`[]`) valida como array válido no JSON Schema, mas nunca
    # passa pelos schemas de seus itens nem por `chaves_nao_declaradas`: qualquer chave
    # inventada ou renomeada dentro de um item passará sem ser vista.
    colecoes_vazias = []
    colecoes_exercitadas = []
    for (op, caminho), tamanhos in sorted(colecoes_observadas.items()):
        total_itens = sum(tamanhos)
        if total_itens == 0:
            colecoes_vazias.append((op, caminho, len(tamanhos)))
        else:
            colecoes_exercitadas.append((op, caminho, total_itens, len(tamanhos)))

    if colecoes_observadas:
        print(f"\nColeções declaradas e observadas nas respostas:")
        print(f"    encontradas nas respostas: {len(colecoes_observadas)}")
        print(f"    exercitadas com itens:     {len(colecoes_exercitadas)} de {len(colecoes_observadas)}")
        print(f"    vazias (nunca exercitadas): {len(colecoes_vazias)}")

    if promessas_quebradas:
        print(
            f"\n✗ {len(promessas_quebradas)} promessa(s) do contrato que o código não cumpre:\n",
            file=sys.stderr,
        )
        for m in promessas_quebradas:
            print(f"    {m}", file=sys.stderr)
        print(
            "\n  O contrato é a fonte dos modelos do iOS, do Android e da web (B16). Uma\n"
            "  recusa prometida e não levantada chega ao usuário como chamada que falha em\n"
            "  runtime, semanas depois, sem log que ligue o defeito à mudança.",
            file=sys.stderr,
        )

    if falhas:
        print(f"\n✗ {len(falhas)} divergência(s) entre a resposta e o contrato:\n", file=sys.stderr)
        for f in falhas:
            print(f"    {f}", file=sys.stderr)
        print(
            "\n  O contrato é a fonte dos modelos do iOS, do Android e da web. Uma chave que\n"
            "  muda aqui e não muda lá é um cliente desserializando errado no aparelho de\n"
            "  alguém. Se a mudança é intencional, ela nasce em FrilaApp/frila-docs.",
            file=sys.stderr,
        )

    if colecoes_vazias:
        print(
            f"\n⚠ {len(colecoes_vazias)} coleção(ões) declarada(s) colhida(s) vazia(s) (nunca exercitadas):\n",
            file=sys.stderr,
        )
        for op, caminho, n in colecoes_vazias:
            print(f"    {op}: {caminho} (0 itens em {n} amostra(s))", file=sys.stderr)
        print(
            "\n  Coleção vazia não exercita o schema dos seus itens contra o contrato:\n"
            "  chaves não declaradas, ausentes ou com tipos divergentes passam sem validação.\n"
            "  Semeie dados para estas coleções em scripts/contrato-respostas.sql.",
            file=sys.stderr,
        )

    falhar_vazias = "--falhar-vazias" in sys.argv or "--falhar-colecoes-vazias" in sys.argv

    # Reprovação: falhas de corpo, promessas quebradas ou coleções vazias sob modo estrito.
    if falhas or promessas_quebradas or (falhar_vazias and colecoes_vazias):
        return 1

    print("\n✓ Toda resposta colhida casa com o schema do contrato, e nenhuma traz chave que ele não declare.")
    print("✓ Toda recusa vigiada que o contrato promete é alcançável no banco.")
    if colecoes_observadas and not colecoes_vazias:
        print("✓ Toda coleção declarada observada nas respostas foi exercitada com itens reais.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
