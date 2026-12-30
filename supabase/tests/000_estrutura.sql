-- As tabelas da v1 existem, com os nomes de coluna da Modelagem.
--
-- Este arquivo não testa comportamento: testa que o contrato entre a Modelagem e o
-- esquema não se desfez em silêncio. Renomear uma coluna "para ficar melhor" quebra os
-- três clientes, e é o tipo de mudança que passa numa revisão apressada.

begin;
select plan(38);

-- ── As dezoito tabelas marcadas v1, mais `evento` ──────────────────────────────
--
-- `evento` está como "Depois" na tabela v1/v2 da Modelagem: só a escala em lote (RF19)
-- agrupa vagas, e isso é pós-MVP. A tabela entra agora porque `vaga.evento_id` aponta
-- para ela, e uma chave estrangeira pendurada no ar seria pior que uma tabela vazia.
select has_table('public', 'usuario',                'usuario existe');
select has_table('public', 'profissional',           'profissional existe');
select has_table('public', 'estabelecimento',        'estabelecimento existe');
select has_table('public', 'membro_estabelecimento', 'membro_estabelecimento existe');
select has_table('public', 'equipe_confianca',       'equipe_confianca existe');
select has_table('public', 'funcao',                 'funcao existe');
select has_table('public', 'profissional_funcao',    'profissional_funcao existe');
select has_table('public', 'disponibilidade',        'disponibilidade existe');
select has_table('public', 'evento',                 'evento existe');
select has_table('public', 'vaga',                   'vaga existe');
select has_table('public', 'posicao',                'posicao existe');
select has_table('public', 'dispositivo',            'dispositivo existe');
select has_table('public', 'notificacao',            'notificacao existe');
select has_table('public', 'despacho',               'despacho existe');
select has_table('public', 'candidatura',            'candidatura existe');
select has_table('public', 'turno',                  'turno existe');
select has_table('public', 'avaliacao',              'avaliacao existe');
select has_table('public', 'bloqueio',               'bloqueio existe');
select has_table('public', 'ocorrencia',             'ocorrencia existe');

-- ── Colunas cujo nome o contrato promete ao cliente ────────────────────────────
-- `publicado_por` não está na Modelagem: nasceu com `publicar_vaga`, porque um
-- estabelecimento tem vários membros e RF04 pergunta quem publicou. Divergência
-- registrada em docs/ESTADO.md.
select columns_are('public', 'vaga', array[
  'id','estabelecimento_id','evento_id','funcao_id','inicio_em','fim_em','local','ponto',
  'valor_centavos','posicoes','inclui_refeicao','inclui_transporte','exige_material_proprio',
  'responsavel_local','traje','participa_rateio','observacoes','modo','alerta_antecedencia',
  'estado','publicado_em','chave_cliente','publicado_por','regiao_administrativa',
  'rodada_despacho','republicada_de','origem','vaga_origem_id','regiao_id','ponto_publico','mostra_endereco','busca_encerrada_em'
], 'vaga tem exatamente as colunas da Modelagem, mais quem publicou, regiao_administrativa, rodada_despacho, republicada_de, origem, vaga_origem_id, regiao_id (0.2.88), ponto_publico, mostra_endereco (0.2.131) e busca_encerrada_em (0.2.138)');

-- `checkin_recebido_em` e `checkout_recebido_em` não estão na Modelagem: nasceram com
-- o registro de presença. `checkin_em` é a hora do toque e `checkin_recebido_em` a hora
-- em que o servidor recebeu — sem as duas, um turno registrado às 18:00 e sincronizado
-- às 23:00 seria indistinguível de um registrado às 23:00. Divergência em ESTADO.md.
-- `a_caminho_em` também não: é o aviso "estou a caminho" (US14, contrato 0.2.25), um
-- instante e nunca uma localização.
select columns_are('public', 'turno', array[
  'id','posicao_id','checkin_em','checkin_tipo','checkin_distancia_m','checkin_confirmado_em',
  'checkin_recebido_em','checkout_em','checkout_distancia_m','checkout_recebido_em',
  'verificacao','valor_acordado_centavos','a_caminho_em'
], 'turno tem exatamente as colunas da Modelagem, mais a hora em que o servidor recebeu e o aviso a caminho');

-- `reaberta_por_atraso_de` não está na Modelagem: veio de `reabrir_por_atraso` (cartão
-- e8XpOZJN), que precisa saber qual posição aceita candidato depois do início e qual
-- posição nova já nasceu de uma falta. Divergência registrada em docs/ESTADO.md.
select columns_are('public', 'posicao', array[
  'id','vaga_id','estado','profissional_id','confirmado_em','falta','inicio_em','fim_em',
  'reaberta_por_atraso_de'
], 'posicao tem exatamente as colunas da Modelagem, mais a marca da reabertura por atraso');

select columns_are('privado', 'anulacao_falta', array[
  'posicao_id','operador_id','motivo','ocorrencia_origem_id','ocorrencia_auditoria_id','anulada_em'
], 'privado.anulacao_falta tem as colunas de auditoria da anulação de falta (RN12)');

-- `termos_versao` e `termos_aceite_em` não estão na Modelagem: vieram do cartão da
-- entrada por código, que manda gravar o aceite. Guardar "aceitou" como booleano não
-- responde a pergunta que a LGPD e a App Store fazem, que é *o que* e *quando*.
-- `demonstracao` também não está na Modelagem: é a marca da conta de revisão da App
-- Store (diretrizes 2.1 e 4.2), e existe para que as duas populações dividam o banco
-- sem se enxergar. `sinal_idade`, `idade_aferida_por` e `idade_aferida_em` também não:
-- são a prova de como a idade foi aferida no cadastro (ECA Digital, cartão LQlwDaYZ) —
-- só a faixa que o aparelho respondeu, o método e o instante, nunca data ou identificador
-- do aparelho. Divergência registrada em docs/ESTADO.md.
select columns_are('public', 'usuario', array[
  'id','perfil','nome','telefone','email','nascimento','estado','criado_em','anonimizado_em',
  'termos_versao','termos_aceite_em','demonstracao',
  'sinal_idade','idade_aferida_por','idade_aferida_em'
], 'usuario tem exatamente as colunas da Modelagem, mais o aceite dos termos, a marca de demonstração e o sinal de idade');

-- `perfil` repetido aqui é RN25: a coluna existe para a chave estrangeira composta
-- apontar para o par (id, perfil) de usuario. Remover "porque é redundante" desliga a
-- última linha de defesa da regra.
-- `identidade_verificada` é o selo do nível 3 da RN14 (cartão aEqry9vB): voluntário, e
-- informação de reputação, nunca ordenação nem filtro (RN06). Não está na Modelagem
-- porque a verificação progressiva nasceu depois dela.
select columns_are('public', 'profissional', array[
  'id','usuario_id','perfil','ponto_base','taxa_comparecimento','turnos_realizados',
  'aval_positivas','aval_total','identidade_verificada','atende_todo_df',
  'apresentacao','onde_trabalhei','experiencia_faixa','cursos','idiomas'
], 'profissional tem exatamente as colunas da Modelagem, mais o selo da RN14, atendimento em todo o DF e a apresentação (F2)');

select columns_are('public', 'candidatura', array[
  'id','posicao_id','profissional_id','criada_em','estado'
], 'candidatura tem exatamente as colunas da Modelagem');

select columns_are('public', 'avaliacao', array[
  'id','turno_id','autor_id','alvo_tipo','alvo_id','resposta','criada_em'
], 'avaliacao tem exatamente as colunas da Modelagem');

select columns_are('public', 'estabelecimento', array[
  'id','nome','documento','tipo','endereco','ponto','criado_em','aval_positivas','aval_total','regiao_administrativa',
  'sem_membros_em','anonimizado_em','documento_liberado_em','documento_liberado_tipo'
], 'estabelecimento tem exatamente as colunas da Modelagem, mais regiao_administrativa, sem_membros_em, anonimizado_em e as duas da troca do documento');

-- ── O que NÃO pode existir ─────────────────────────────────────────────────────
--
-- A ausência é decisão, não lacuna. Um marketplace normalmente teria estas tabelas; a
-- ausência delas é o que honra RN01, RN07, RN09 e RN10 no lugar onde a regra não se
-- perde: não há onde representar o proibido.
select hasnt_table('public', 'pagamento',  'RN09: o Frila registra o valor, não custodia dinheiro');
select hasnt_table('public', 'carteira',   'RN09: sem carteira');
select hasnt_table('public', 'comissao',   'RN01: não há onde descontar do valor do turno');
select hasnt_table('public', 'mensagem',   'RN10: o contato é por WhatsApp ou e-mail, não por chat interno');
select hasnt_table('public', 'nota',       'RN07: avaliação é binária, nunca nota de 1 a 5');
select hasnt_table('public', 'comentario', 'RN07: sem comentário aberto');

-- Rastreamento contínuo está no escopo não contemplado, com a marca mais dura do
-- documento. O check-in guarda a distância do toque, e nada mais.
select hasnt_column('public', 'turno', 'checkin_latitude',
  'RN22: a coordenada do profissional não trafega e não é gravada');
select hasnt_column('public', 'turno', 'checkin_longitude',
  'RN22: a coordenada do profissional não trafega e não é gravada');

-- RN06: notificação e posição na lista não podem ser compradas. O jeito de garantir é
-- não existir coluna onde guardar o que foi comprado.
select hasnt_column('public', 'vaga', 'patrocinada',
  'RN06: não há coluna de patrocínio');
select hasnt_column('public', 'vaga', 'prioridade',
  'RN06: não há coluna de prioridade');

select * from finish();
rollback;
