-- Semente: o catálogo de funções, e nada mais.
--
-- Dado de teste não entra aqui. Vive em supabase/tests/, para que um seed acidental
-- em produção não crie estabelecimento fantasma.
--
-- As 32 funções em 7 categorias (mais 6 de Casa e Festa, abaixo) saem dos setores mapeados no Documento de Visão e em
-- 02-O-NEGOCIO. São dado de partida [H]: precisam ser conferidas em campo, e a lista
-- muda por migração, não à mão no painel.

insert into public.funcao (nome, categoria) values
  -- Salão
  ('garçom',                    'Salão'),
  ('garçonete',                 'Salão'),
  ('maître',                    'Salão'),
  ('hostess',                   'Salão'),
  ('runner',                    'Salão'),
  ('cumim',                     'Salão'),
  -- Bar
  ('bartender',                 'Bar'),
  ('barista',                   'Bar'),
  ('auxiliar de bar',           'Bar'),
  -- Cozinha
  ('chapeiro',                  'Cozinha'),
  ('pizzaiolo',                 'Cozinha'),
  ('auxiliar de cozinha',       'Cozinha'),
  ('copeiro',                   'Cozinha'),
  ('confeiteiro',               'Cozinha'),
  -- Evento
  ('montador',                  'Evento'),
  ('desmontador',               'Evento'),
  ('recepcionista',             'Evento'),
  ('credenciamento',            'Evento'),
  ('segurança de sala',         'Evento'),
  -- Apoio
  ('limpeza pós-evento',        'Apoio'),
  ('carregador',                'Apoio'),
  ('manobrista',                'Apoio'),
  ('estoquista',                'Apoio'),
  -- Varejo
  ('vendedor extra',            'Varejo'),
  ('promotor de degustação',    'Varejo'),
  ('empacotador',               'Varejo'),
  ('repositor de gôndola',      'Varejo'),
  ('inventariante',             'Varejo'),
  -- Logística
  ('chapa (carga e descarga)',  'Logística'),
  ('separador de pedidos',      'Logística'),
  ('etiquetador',               'Logística'),
  ('conferente auxiliar',       'Logística')
on conflict (nome) do update set categoria = excluded.categoria;

-- ── Casa e Festa e eventos sociais (contrato 0.2.52, RN44, decisão D9) ───────
--
-- Seis funções novas, todas no formato `servico`. Valem também para vaga normal: o
-- despacho continua por `funcao_id` (RN05). A migração 20261107010000 já as cria; repeti-las
-- aqui mantém o catálogo inteiro num só lugar e é idempotente.
insert into public.funcao (nome, categoria, formato_padrao) values
  ('faxina residencial',  'Casa',                    'servico'),
  ('passadeira',          'Casa',                    'servico'),
  ('faxina comercial',    'Casa',                    'servico'),
  ('churrasqueiro',       'Festa e eventos sociais', 'servico'),
  ('cozinheiro de festa', 'Festa e eventos sociais', 'servico'),
  ('auxiliar de festa',   'Festa e eventos sociais', 'servico')
on conflict (nome) do update
  set categoria      = excluded.categoria,
      formato_padrao = excluded.formato_padrao;

-- Garçom e garçonete aparecem juntos na busca. Isto depende das funções antigas, que num
-- banco novo só existem depois da migração; por isso mora aqui e não lá.
update public.funcao
   set grupo_busca = 'garcom_garconete'
 where nome in ('garçom', 'garçonete');

-- Especialidades do bartender, pelo mesmo motivo.
insert into public.especialidade (funcao_id, nome)
select f.id, e.nome
  from (values
    ('bartender', 'drinks autorais'),
    ('bartender', 'bar móvel'),
    ('bartender', 'coquetelaria clássica'),
    ('bartender', 'flair')
  ) as e (funcao, nome)
  join public.funcao f on f.nome = e.funcao
on conflict (funcao_id, nome) do nothing;

-- ── A lista de termos bloqueados (diretriz 1.2 da App Store) ─────────────────
--
-- Dado de produto, como o catálogo acima: precisa existir em todo ambiente, e muda por
-- arquivo, nunca à mão no painel. Guardado já normalizado — o CHECK da tabela recusa
-- termo com acento ou maiúscula, porque um termo mal gravado não casa com nada e o
-- filtro passa a parecer instalado sem estar.
--
-- Revisão ggEzge6h de 13/10/2026 aprovada por João Paulo (decisões J1 a J6):
-- 81 termos bloqueados cobrindo palavrão, inglês, insulto, ódio, fora de escopo,
-- golpe/fraude e exigência discriminatória racial.
--
-- ── O que está deliberadamente FORA ──────────────────────────────────────────
--
-- Termos que também são sobrenome, topônimo ou palavra comum no português do DF. A
-- comparação é por palavra inteira, o que já resolve `cu` dentro de Cunha — mas não
-- resolve o termo que **é** o sobrenome de alguém.
--
--   pinto          sobrenome comuníssimo, e nome de rua
--   pau            "pau de arara", "meio-pau", e sobrenome
--   rola           verbo de uso diário: "a fila rola"
--   boceta         grafia de uso regional para caixinha, em contexto de artesanato
--   foda           isolada é gíria elogiosa corrente ("você é foda"); entra apenas "foda se"
--   acompanhante   isolada é legítima em vagas ("acompanhante de idosos")
--   programa       isolada é legítima em vagas ("programa de treinamento")
--   sexo           descritor comum em anúncios ("sexo feminino")
--   paraiba        estado, rio e sobrenome frequente (risco alto de falso positivo)
--   louco          adjetivo de uso corrente informal
--   piranha        peixe e prato da culinária
--   ameaça         frases de ameaça puniriam quem relata o que ouviu; coberto por denúncia/bloqueio
--
-- Recusar esses termos custaria cadastro de gente real todo dia, e o que eles deixam
-- passar tem denúncia e bloqueio atrás (RF26). Se algum entrar depois, que entre com o
-- caso que justificou.

-- Termos tirados em 13/10/2026 (revisão ggEzge6h). O seed é upsert: sem este delete,
-- um banco já semeado continuaria recusando "pagamento retardado" e "frango crioulo".
delete from privado.termo_bloqueado where termo in ('retardado', 'crioulo', 'corno');

insert into privado.termo_bloqueado (termo, categoria) values
  ('caralho',                     'palavrao'),
  ('porra',                       'palavrao'),
  ('buceta',                      'palavrao'),
  ('foda se',                     'palavrao'),
  ('vai se foder',                'palavrao'),
  ('filho da puta',               'palavrao'),
  ('puta que pariu',              'palavrao'),
  ('cu',                          'palavrao'),
  ('cuzao',                       'palavrao'),
  ('merda',                       'palavrao'),
  ('bosta',                       'palavrao'),
  ('punheta',                     'palavrao'),
  ('puta',                        'palavrao'),
  ('putaria',                     'palavrao'),
  ('foder',                       'palavrao'),
  ('fodido',                      'palavrao'),
  ('fodida',                      'palavrao'),
  ('arrombado',                   'palavrao'),
  ('arrombada',                   'palavrao'),
  ('fdp',                         'palavrao'),
  ('pqp',                         'palavrao'),
  ('vtnc',                        'palavrao'),
  ('vsf',                         'palavrao'),
  ('fuck',                        'ingles'),
  ('fucking',                     'ingles'),
  ('shit',                        'ingles'),
  ('bitch',                       'ingles'),
  ('nigger',                      'ingles'),
  ('faggot',                      'ingles'),
  ('otario',                      'insulto'),
  ('babaca',                      'insulto'),
  ('imbecil',                     'insulto'),
  ('escroto',                     'insulto'),
  ('vagabunda',                   'insulto'),
  ('vagabundo',                   'insulto'),
  ('vadia',                       'insulto'),
  ('viado',                       'odio'),
  ('bicha',                       'odio'),
  ('sapatao',                     'odio'),
  ('traveco',                     'odio'),
  ('macaco',                      'odio'),
  ('preto imundo',                'odio'),
  ('favelado',                    'odio'),
  ('mongoloide',                  'odio'),
  ('aleijado',                    'odio'),
  ('nordestino burro',            'odio'),
  ('veado',                       'odio'),
  ('viadinho',                    'odio'),
  ('bichona',                     'odio'),
  ('sapatona',                    'odio'),
  ('baitola',                     'odio'),
  ('boiola',                      'odio'),
  ('retardado mental',            'odio'),
  ('debil mental',                'odio'),
  ('macumbeiro',                  'odio'),
  ('macumbeira',                  'odio'),
  ('negro imundo',                'odio'),
  ('preto sujo',                  'odio'),
  ('negro sujo',                  'odio'),
  ('acompanhante de luxo',        'fora_de_escopo'),
  ('programa sexual',             'fora_de_escopo'),
  ('garota de programa',          'fora_de_escopo'),
  ('garoto de programa',          'fora_de_escopo'),
  ('mulher de programa',          'fora_de_escopo'),
  ('acompanhante sexual',         'fora_de_escopo'),
  ('sugar daddy',                 'fora_de_escopo'),
  ('sugar baby',                  'fora_de_escopo'),
  ('onlyfans',                    'fora_de_escopo'),
  ('nudes',                       'fora_de_escopo'),
  ('massagem com final feliz',    'fora_de_escopo'),
  ('pix antecipado',              'golpe_fraude'),
  ('deposito antecipado',         'golpe_fraude'),
  ('taxa de inscricao',           'golpe_fraude'),
  ('taxa de cadastro',            'golpe_fraude'),
  ('taxa de adesao',              'golpe_fraude'),
  ('pague para trabalhar',        'golpe_fraude'),
  ('dinheiro facil',              'golpe_fraude'),
  ('nao aceitamos negros',        'exigencia_discriminatoria'),
  ('nao aceitamos pretos',        'exigencia_discriminatoria'),
  ('apenas pessoas brancas',      'exigencia_discriminatoria'),
  ('somente pessoas brancas',     'exigencia_discriminatoria')
on conflict (termo) do update set categoria = excluded.categoria;


-- ── As contas de revisão da App Store ─────────────────────────────────────────────────
--
-- Cartão `7gpPBgTH`. O revisor da Apple precisa entrar e ver o produto funcionando, e o
-- Frila entra por código no e-mail — ele não tem a caixa de entrada de ninguém. A porta é
-- a Edge Function `entrar-demonstracao`; o que está aqui é o outro lado dela: as contas
-- que ela aceita e os dados que elas enxergam.
--
-- **Isto entra em produção de propósito**, e é a única exceção do `seed.sql`, que fora
-- daqui só tem catálogo. Vive isolado: `usuario.demonstracao` separa as duas populações
-- em `vagas_abertas`, `detalhe_vaga`, `candidatar` e, desde 25/09, na própria política de
-- leitura de `vaga`. Vaga publicada pelo revisor não notifica nem aparece para
-- profissional de verdade, e o contrário também não.
--
-- São **duas** contas porque RN25 dá um perfil por conta e a revisão precisa dos dois
-- lados. O contrato fala em uma; a divergência está registrada no cartão e no
-- `docs/ESTADO.md`.

-- As colunas de token do GoTrue vão como string vazia, e não NULL. Medido em 25/09: com
-- NULL, `POST /auth/v1/admin/generate_link` responde 500 "Database error finding user" —
-- o GoTrue lê essas colunas em campos que não aceitam nulo. É o que hoje impede as contas
-- do `cenarios.sql` de usarem qualquer fluxo administrativo do Auth.
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                        is_sso_user, is_anonymous,
                        confirmation_token, recovery_token, email_change,
                        email_change_token_new, email_change_token_current,
                        phone_change, phone_change_token, reauthentication_token)
select '00000000-0000-0000-0000-000000000000', c.id, 'authenticated', 'authenticated',
       c.email, privado.agora(), '{"provider":"email","providers":["email"]}'::jsonb,
       '{}'::jsonb, privado.agora(), privado.agora(), false, false,
       '', '', '', '', '', '', '', ''
  from (values
    ('de000000-0000-4000-8000-000000000001'::uuid, 'revisao-contratante@frilabr.com'),
    ('de000000-0000-4000-8000-000000000002'::uuid, 'revisao-profissional@frilabr.com')
  ) as c(id, email)
on conflict (id) do nothing;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento,
                            termos_versao, termos_aceite_em, demonstracao)
values
  ('de000000-0000-4000-8000-000000000001','contratante','Casa de Demonstração',
   '+5561999990901','revisao-contratante@frilabr.com','1985-01-01','2026-09-22', privado.agora(), true),
  ('de000000-0000-4000-8000-000000000002','profissional','Perfil de Demonstração',
   '+5561999990902','revisao-profissional@frilabr.com','1995-01-01','2026-09-22', privado.agora(), true)
on conflict (id) do nothing;

insert into public.profissional (usuario_id, ponto_base)
values ('de000000-0000-4000-8000-000000000002',
        'POINT(-47.8825 -15.7940)'::extensions.geography)
on conflict (usuario_id) do nothing;

insert into public.profissional_funcao (profissional_id, funcao_id)
select p.id, f.id
  from public.profissional p, public.funcao f
 where p.usuario_id = 'de000000-0000-4000-8000-000000000002'
   and f.nome in ('garçom','bartender')
on conflict do nothing;

insert into public.estabelecimento (id, nome, documento, tipo, endereco, regiao_administrativa, ponto)
values ('de000000-0000-4000-8000-000000000010','Bar da Revisão','19131243000197',
        'food_service','CLS 405, Asa Sul, Brasília','Plano Piloto',
        'POINT(-47.8880 -15.8020)'::extensions.geography)
on conflict (id) do nothing;

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values ('de000000-0000-4000-8000-000000000001',
        'de000000-0000-4000-8000-000000000010','administrador')
on conflict do nothing;

-- Uma vaga aberta, para a lista não nascer vazia (diretriz 4.2), e uma vaga já preenchida
-- que vira o turno confirmado — é nele que o revisor vê o contato liberado e o check-in.
-- Semeados e renovados via rotina idempotente e parametrizada (cartão RzllRo3o, item 6).
select privado.renovar_dados_demonstracao();

-- ── A tabela da convenção, para comparar ao publicar a vaga (contrato 0.2.141) ───────
--
-- Os mesmos valores da migração 20261225100000, que num banco novo roda antes de o catálogo existir. O teste 992 confere os dez.
insert into privado.valor_para_comparar (funcao_id, titulo, valor_no_estabelecimento_centavos, valor_fora_centavos, horas_limite, fonte_url, valido_ate)
select f.id, 'Para comparar: ' || f.nome || ' em serviço de bufê no DF', v.no_estabelecimento, v.fora, 7,
       'https://sindhobar.com.br/wp-content/uploads/2026/06/CCT-2026-2028.pdf', '2027-04-30'
  from (values ('garçom', 17800, 25200), ('garçonete', 17800, 25200), ('chapeiro', 17800, 25200), ('bartender', 17800, 25200),
               ('auxiliar de cozinha', 14600, 20200), ('auxiliar de bar', 14600, 20200), ('copeiro', 14600, 20200),
               ('churrasqueiro', 22000, 30500), ('cozinheiro de festa', 22000, 30500), ('maître', 26500, 37500)) v (nome, no_estabelecimento, fora)
  join public.funcao f on f.nome = v.nome
on conflict (funcao_id) do nothing;
