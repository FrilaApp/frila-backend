-- 984_denuncia_decisao.sql
--
-- A equipe decide o conteúdo escondido por denúncia urgente (20261224300000): retirar ou manter, com motivo, e um e-mail por lado.
--   Contas: 1 e 4 administram a casa 21; 2 é da casa 22; 8 é da equipe; 9 é da equipe e da casa 21.
--   11 tem foto (51) e textos; 12 recebeu a chamada 41 da casa 21; 13 desistiu do turno; 14 e 15 só denunciam.
-- `correio` faz o papel da Edge Function: lê o pedido, pergunta os dados, registra e arquiva. Só dados sintéticos.
begin;
-- A resposta sobre o endereço, que a retirada de texto de vaga exige (20261225376000).
set local frila.problema_no_endereco = 'nao';
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-984';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(313);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98400000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb; msg text; det text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text, det = pg_exception_detail;
    r := msg::jsonb || det::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;

-- ── Massa ─────────────────────────────────────────────────────────────────────
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, nome, 'c984-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from (values (1, 'Dona Um'), (2, 'Vizinha Dois'), (4, 'Socia Quatro'), (8, 'Equipe Oito'), (9, 'Equipe Nove'), (11, 'Marcela Onze'), (12, 'Tadeu Doze'),
               (13, 'Rebeca Treze'), (14, 'Janaína Catorze'), (15, 'Otávio Quinze')) x (n, nome);
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), nome, '984000000001' || n, 'food_service', 'Rua Sintética 984', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from (values (21, 'Cantina Sintética'), (22, 'Padaria Vizinha')) x (n, nome);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel, criado_em)
values (pg_temp.id(1), pg_temp.id(21), 'administrador', '2026-12-01'), (pg_temp.id(4), pg_temp.id(21), 'administrador', '2026-12-02'),
       (pg_temp.id(9), pg_temp.id(21), 'operador', '2026-11-01'), (pg_temp.id(2), pg_temp.id(22), 'administrador', '2026-12-01');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 15]) n;
update public.profissional set apresentacao = 'Sobre mim sintético', onde_trabalhei = 'Lugares sintéticos', cursos = array['Curso um', 'Curso dois'] where id = pg_temp.id(111);
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(111), f.id from public.funcao f where f.nome = 'garçom';
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, inclui)
select pg_temp.id(111), f.id, 'hora', 5000, 'Inclui sintético' from public.funcao f where f.nome = 'garçom';
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'Rua Sintética 984',
       'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 5, true, false, false, 'Recebe Sintético', 'Traje sintético', 'Observação sintética', 'urgencia', gen_random_uuid(),
       pg_temp.id(1), '2027-01-10 12:00+00', 'publicada' from unnest(array[31, 32, 33, 34]) v;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + n), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(100 + n), '2027-01-10 13:00+00' from unnest(array[13, 14]) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) select pg_temp.id(400 + n), pg_temp.id(300 + n), 15000, 'pendente' from unnest(array[13, 14]) n;
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
values (pg_temp.id(41), pg_temp.id(31), pg_temp.id(112), pg_temp.id(21), pg_temp.id(1), 'aberta', 'Recado sintético', '2027-01-12 12:00+00', '2027-01-11 11:00+00', gen_random_uuid());
update privado.recurso set ligado = true where chave in ('chamada_direta', 'busca_profissionais', 'perfil_rico');
update privado.configuracao_app set foto_de_perfil = true;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(51), pg_temp.id(11), null, 'profissional', 'foto_perfil', 'perfil/984-51.jpg', 'image/jpeg', 1000, 'aprovada'),
       (pg_temp.id(52), pg_temp.id(1), pg_temp.id(21), 'estabelecimento', 'foto_perfil', 'perfil/984-52.jpg', 'image/jpeg', 1000, 'aprovada');
select pg_temp.como(13, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(313), 'Motivo sintético da desistência'));

create temp table g (k text primary key, v jsonb);
create function pg_temp.denunciar(chave text, conta int, corpo jsonb) returns text language plpgsql as $$
declare r jsonb;
begin
  r := pg_temp.como(conta, 'select public.denunciar(' ||
    (select string_agg(format('%I => %L', k, v), ', ')
       from jsonb_each_text(jsonb_build_object('relato', 'Vi que a foto mostra a colega de trabalho e a foto mostra nudez', 'chave', gen_random_uuid(), 'motivo', 'violencia_mulher', 'parece_menor', 'nao') || corpo) e (k, v)) || ')');
  insert into g values (denunciar.chave, r);
  return coalesce(r ->> 'conteudo_oculto', r ->> 'code');
end $$;
create function pg_temp.pessoa(n int, extra jsonb) returns jsonb language sql as
  $$ select jsonb_build_object('alvo_tipo', 'profissional', 'alvo_id', pg_temp.id(100 + n)) || extra $$;
create function pg_temp.casa(extra jsonb) returns jsonb language sql as
  $$ select jsonb_build_object('alvo_tipo', 'estabelecimento', 'alvo_id', pg_temp.id(21)) || extra $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select (v ->> 'ocorrencia_id')::uuid from g where g.k = oc.k $$;
create function pg_temp.esc(k text) returns privado.conteudo_escondido language sql as
  $$ select e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = pg_temp.oc(k) $$;
-- A resposta da operação, ou o código e o detalhe da recusa.
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  execute sql into r;
  return r::text;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
-- Como quem decide faz: pede, lê a prévia e confirma com o código dela. `previa` é só o primeiro passo.
create function pg_temp.previa(k text, decisao text, op int default 8, motivo text default 'O texto está dentro das regras', outras text[] default '{}', codigo text default null, publico boolean default false, regra text default 'ofensa') returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, %L, %L, %L, %L)', pg_temp.oc(k), decisao, motivo, pg_temp.id(op), (select coalesce(array_agg(pg_temp.oc(x)), '{}') from unnest(outras) x), codigo, publico, case decisao when 'retirar' then regra end)) $$;
create function pg_temp.decidir(k text, decisao text, op int default 8, motivo text default 'O texto está dentro das regras', outras text[] default '{}', publico boolean default false, regra text default 'ofensa') returns text language plpgsql as $$
declare v text := pg_temp.previa(k, decisao, op, motivo, outras, null, publico, regra);
begin
  if v like '{%' and v::jsonb ? 'confirmacao' then
    v := pg_temp.previa(k, decisao, op, motivo, outras, v::jsonb ->> 'confirmacao', publico, regra);
  end if;
  return v;
end $$;
create function pg_temp.encerrar(k text) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_encerrar_denuncia(%L, %L, %L)', pg_temp.oc(k), 'Analisada, caso sintético', pg_temp.id(8))) $$;
-- Liberar um caso separado pede a escolha na mesma transação (20261224321000).
-- Desde 20261225372500, o "liberar" só solta caso separado que alguém marcou.
create function pg_temp.olhar(oc uuid) returns void language sql as $$
  insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  select c.id, 'nao_menor', pg_temp.id(8), privado.agora(), 'Olhada por uma pessoa, caso sintético'
    from privado.casos_do_conteudo(oc) c (id) join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
   where d.separada_em is not null
  on conflict on constraint guarda_menor_pkey do update set marcado_em = excluded.marcado_em $$;
create function pg_temp.liberar(oc uuid, just text, op uuid) returns jsonb language sql as $$
  select pg_temp.olhar(oc);
  select privado.operacao_liberar_com_regra(oc, just, op, coalesce(
    (select coalesce(nullif(t.classificacao, 'pendente'), 'termos') from privado.retiradas() t where t.retirada in (select privado.retiradas_ligadas(oc)) limit 1),
    'sem-retirada')) $$;
create function pg_temp.separar(k text, op int default 8, separar boolean default true, just text default 'Roteiro próprio, caso sintético') returns text language sql as
  $$ select pg_temp.tenta(case when separar then format('select privado.operacao_separar_denuncia(%L, %L, %L, true)', pg_temp.oc(k), just, pg_temp.id(op))
                               else format('select pg_temp.liberar(%L, %L, %L)', pg_temp.oc(k), just, pg_temp.id(op)) end) $$;
create temp table carta (n serial, tipo text, para int, dados jsonb);
-- O consumidor da fila, na ordem dela. Devolve o que saiu: `modelo>conta`.
create function pg_temp.correio() returns text language plpgsql as $$
declare q record; d jsonb; de_onde int := coalesce((select max(n) from carta), 0);
begin
  for q in select msg_id, message from pgmq.q_email order by msg_id loop
    if q.message ->> 'tipo' in ('conteudo_escondido', 'decisao_conteudo', 'decisao_denuncia') then
      d := privado.dados_do_email_da_decisao(q.message ->> 'tipo', coalesce(q.message ->> 'escondido_id', q.message ->> 'ocorrencia_id')::uuid);
      if d ? 'aguardar' then continue; end if;
      if d is not null then
        insert into carta (tipo, para, dados) values (d ->> 'modelo', (regexp_match(d ->> 'para', '^c984-(\d+)@frila.test$'))[1]::int, d);
        perform privado.registrar_email_da_decisao(q.message ->> 'tipo', coalesce(q.message ->> 'escondido_id', q.message ->> 'ocorrencia_id')::uuid);
      end if;
    end if;
    perform pgmq.delete('email', q.msg_id);
  end loop;
  return coalesce((select string_agg(tipo || '>' || para, ' ' order by tipo, para) from carta where n > de_onde), 'nada');
end $$;
create function pg_temp.avisos(codigo text) returns int language sql as
  $$ select count(*)::int from pgmq.q_email q where q.message ->> 'tipo' = 'alerta' and q.message ->> 'codigo' like codigo $$;
create function pg_temp.foto(m int) returns text language sql as $$ select estado from privado.midia where id = pg_temp.id(m) $$;
create function pg_temp.perfil() returns text language sql as
  $$ select concat_ws('|', p.apresentacao, p.onde_trabalhei, p.cursos::text, s.inclui) from public.profissional p left join public.profissional_servico s on s.profissional_id = p.id where p.id = pg_temp.id(111) $$;
create function pg_temp.vaga(v int) returns text language sql as $$ select concat_ws('|', responsavel_local, traje, observacoes) from public.vaga where id = pg_temp.id(v) $$;
create temp table antes as select pg_temp.perfil() as perfil, pg_temp.vaga(31) as vaga;

-- ── A. A condição, e a chave desligada ────────────────────────────────────────
select is((select cumprida_em from privado.denuncia_urgente_condicao where codigo = 'decisao'), null, 'A0 sem a função de e-mail que sabe mandar as decisões, a condição não se cumpre');
select privado.confirmar_correio_das_decisoes();
select isnt((select cumprida_em from privado.denuncia_urgente_condicao where codigo = 'decisao'), null, 'A1 quando ela roda, sim');
select is((select string_agg(codigo, ',' order by codigo) from privado.denuncia_urgente_condicao where cumprida_em is not null), 'decisao', 'A2 e só ela');
select ok(not (select ligada from privado.denuncia_urgente_chave), 'A3 a chave continua desligada');
select is((select cumprida from privado.condicoes_da_denuncia_urgente() where codigo = 'decisao' and falta like '%enviar-email%'), true, 'A3b e a função de e-mail já não falta');
select throws_ok($$ select privado.mudar_denuncia_urgente(true, 'Teste sintético') $$, '55000', 'condicoes_em_falta', 'A4 e o servidor recusa ligar');
select is(pg_temp.denunciar('desligada', 14, pg_temp.pessoa(11, '{"conteudo": "foto_perfil"}')), 'false', 'A5 desligada, a denúncia não esconde');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' in ('conteudo_escondido', 'decisao_conteudo', 'decisao_denuncia')), 0, 'A6 nem cria e-mail novo');
select is(pg_temp.decidir('desligada', 'retirar'), 'denuncia_urgente_desligada -', 'A7 não há o que decidir');
select is(pg_temp.decidir('desligada', 'fora_do_frila', motivo => 'O link é de outro aplicativo'), 'denuncia_urgente_desligada -', 'A7b nem por fora do Frila');
select ok(pg_temp.encerrar('desligada') like '%"ja_estava_encerrada": false%', 'A8 e a denúncia se encerra como antes');
select is(pg_temp.foto(51), 'aprovada', 'A9 com a foto no ar');
select is(pg_temp.correio(), 'nada', 'A10 e ninguém recebe nada novo');

-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select pg_temp.agora('2027-01-11 13:00:00');

-- ── B. O aviso a quem publicou (T10) ──────────────────────────────────────────
select is(pg_temp.denunciar('foto', 14, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "motivo": "conteudo_intimo", "papel": "outra_pessoa"}')), 'true', 'B1 ligada, a foto sai do ar');
select is((select array_agg(message) from pgmq.q_email where message ->> 'tipo' = 'conteudo_escondido'), array[jsonb_build_object('tipo', 'conteudo_escondido', 'escondido_id', (pg_temp.esc('foto')).id)], 'B2 a fila leva só o tipo e o id');
select is(privado.dados_do_email_da_decisao('conteudo_escondido', (pg_temp.esc('foto')).id),
  '{"modelo": "escondido", "para": "c984-11@frila.test", "conteudo": "foto_perfil", "regra": "conteudo_intimo", "inicio_em": null}'::jsonb, 'B3 os dados do e-mail: sem protocolo, sem relato e sem quem denunciou');
select is(pg_temp.denunciar('foto2', 15, pg_temp.pessoa(11, '{"conteudo": "foto_perfil"}')), 'true', 'B4 outra pessoa denuncia a mesma foto');
select is(pg_temp.correio(), 'escondido>11', 'B5 e quem publicou recebe um aviso só');
select is(privado.dados_do_email_da_decisao('conteudo_escondido', (pg_temp.esc('foto')).id), null, 'B6 que não se repete');

-- ── C. Quem não decide, e o que o motivo não pode dizer ───────────────────────
select is(pg_temp.decidir('foto', 'retirar', 14), 'sem_permissao operador_id', 'C1 quem denunciou não decide');
select is(pg_temp.decidir('foto', 'retirar', 2), 'sem_permissao operador_id', 'C2 nem quem não é da equipe');
select is(pg_temp.decidir('foto', 'retirar', 99), 'campo_invalido operador_id', 'C3 nem conta que não existe');
select is(pg_temp.decidir('foto', 'apagar'), 'campo_invalido decisao', 'C4 a decisão é uma das duas');
select is(pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, null, %L, %L)', pg_temp.oc('foto'), 'Motivo sintético', pg_temp.id(8))), 'campo_invalido decisao', 'C5 e não pode faltar');
select is(pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L)', pg_temp.id(999), 'manter', 'Motivo sintético', pg_temp.id(8))), 'nao_encontrado ocorrencia_id', 'C6 protocolo que não existe');
select is(pg_temp.decidir('foto', 'retirar', motivo => m, outras => array['foto2']), codigo, 'C7 motivo recusado: ' || nome)
  from (values ('vazio', '  ', 'campo_obrigatorio motivo'), ('curto', 'Nudez.', 'justificativa_insuficiente -'), ('longo', repeat('foto ', 101), 'campo_invalido motivo'),
               ('fala da denúncia', 'A foto foi denunciada e mostra nudez', 'motivo_revela denuncia'), ('fala da vítima', 'A foto expõe a vítima sem roupa', 'motivo_revela denuncia'),
               ('traz o motivo escolhido', 'Foto com violência contra a mulher', 'motivo_revela denuncia'), ('traz contato', 'Mostra nudez, fale com a@frila.test', 'motivo_revela contato'),
               ('nome de quem denunciou', 'A foto mostra a JANAINA sem roupa', 'motivo_revela nome'), ('nome da outra que denunciou', 'A foto mostra Otávio sem roupa', 'motivo_revela nome'),
               ('nome de quem publicou', 'A foto da Marcela mostra nudez', 'motivo_revela nome'), ('fala de quem avisou', 'Quem avisou disse que a foto tem nudez', 'motivo_revela denuncia'), ('foi reportada', 'A foto foi reportada por uma pessoa', 'motivo_revela denuncia'),
               ('alguém reclamou', 'Uma pessoa reclamou desta foto', 'motivo_revela denuncia'), ('recebemos um aviso', 'Recebemos um aviso sobre esta foto', 'motivo_revela denuncia'),
               ('a pessoa exposta', 'A mulher exposta na foto não autorizou', 'motivo_revela denuncia'), ('alguém pediu', 'Quem aparece pediu para tirar', 'motivo_revela denuncia'),
               ('trecho do relato', 'A foto mostra a colega de trabalho sem roupa', 'motivo_revela relato')) x (nome, m, codigo);
select ok(pg_temp.previa('foto', 'retirar', motivo => m, outras => array['foto2']) like '{%', 'C7b motivo aceito: ' || m)
  from unnest(array['A foto mostra nudez', 'Imagem íntima sem autorização', 'O texto avisa que vai bater em alguém', 'A foto mostra partes íntimas expostas']) m;
select is((select count(*)::int from privado.conteudo_escondido where decisao is not null), 0, 'C8 nada foi decidido');
select ok((select bool_and(resolvido_em is null) from public.ocorrencia where id in (pg_temp.oc('foto'), pg_temp.oc('foto2'))), 'C9 nem encerrado');

-- ── D. Nada se encerra com o conteúdo por decidir ─────────────────────────────
select is(pg_temp.encerrar('foto'), 'conteudo_sem_decisao ocorrencia_id', 'D1 encerrar sem decidir é recusado');
select throws_like(format('update public.ocorrencia set resolvido_em = privado.agora() where id = %L', pg_temp.oc('foto')), '%conteudo_sem_decisao%', 'D2 também direto na tabela');
select is(pg_temp.denunciar('vaga', 14, pg_temp.casa(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(31), 'turno_id', pg_temp.id(414)))), 'true', 'D3 o texto da vaga sai do ar');
select is(pg_temp.decidir('vaga', 'manter', 9), 'sem_permissao operador_id', 'D4 alguém da equipe que é da casa não decide');
select is(pg_temp.tenta(format('select privado.operacao_moderar_texto(%L, %L, %L, %L)', pg_temp.id(31), 'reexibir', 'Teste sintético', pg_temp.id(8))), 'conteudo_em_denuncia vaga_id', 'D5 reexibir o texto não passa na frente da decisão');
select ok(pg_temp.tenta(format('select privado.operacao_moderar_conteudo(%L, %L, %L, %L)', pg_temp.id(31), 'ocultar', 'Teste sintético', pg_temp.id(8))) like '%"oculta": true%', 'D6 ocultar a vaga inteira é permitido');
select is((select resolvido_em from public.ocorrencia where id = pg_temp.oc('vaga')), null, 'D7 e a denúncia continua aberta, à espera da decisão');
select privado.operacao_moderar_conteudo(pg_temp.id(31), 'reexibir', 'Teste sintético', pg_temp.id(8));
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em) values (pg_temp.id(315), pg_temp.id(32), '2027-01-14 21:00+00', '2027-01-15 02:00+00', 'confirmada', pg_temp.id(115), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(415), pg_temp.id(315), 15000, 'pendente');
select pg_temp.denunciar('fototurno', 15, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'turno_id', pg_temp.id(415))));
select privado.operacao_moderar_texto(pg_temp.id(32), 'ocultar', 'Teste sintético', pg_temp.id(8));
select is((select resolvido_em from public.ocorrencia where id = pg_temp.oc('fototurno')), null, 'D8 ocultar o texto da vaga também não encerra a denúncia da foto');
select privado.operacao_moderar_texto(pg_temp.id(32), 'reexibir', 'Teste sintético', pg_temp.id(8));
select pg_temp.decidir('fototurno', 'manter');
delete from privado.conteudo_escondido where id = (pg_temp.esc('fototurno')).id;
delete from pgmq.q_email where message ->> 'tipo' like 'decisao%';

-- ── E. Retirar ────────────────────────────────────────────────────────────────
-- A regra é a que a equipe escolhe pelo conteúdo. A foto foi denunciada como imagem íntima, e quem decide aplica outra.
select is(pg_temp.previa('foto', 'retirar', outras => array['foto2'], regra => null), 'campo_obrigatorio regra', 'E0 retirar pede a regra');
select is(pg_temp.previa('foto', 'retirar', outras => array['foto2'], regra => 'violencia_mulher'), 'campo_invalido regra', 'E0b o motivo de uma denúncia não é regra');
select is(pg_temp.tenta(format('select privado.operacao_decidir_denuncia(%L, %L, %L, %L, regra => %L)', pg_temp.oc('foto'), 'manter', 'Motivo sintético', pg_temp.id(8), 'ofensa')), 'campo_invalido regra', 'E0c quem mantém não aplica regra');
select is(pg_temp.decidir('foto', 'retirar'), 'outras_denuncias_abertas ' || pg_temp.oc('foto2'), 'E1 há outra denúncia da mesma foto: a recusa diz qual, para alguém a ler');
select is(pg_temp.decidir('foto', 'retirar', outras => array['foto2', 'vaga']), 'campo_invalido outras_ids', 'E2 denúncia de outro conteúdo não entra na mesma decisão');
create temp table previa as select pg_temp.previa('foto', 'retirar', 8, 'A foto mostra nudez', array['foto2'], regra => 'dado_de_terceiro')::jsonb as v;
select is((select v -> 'emails' from previa), jsonb_build_array('{"lado": "quem_publicou", "modelo": "retirado", "conteudo": "foto_perfil", "regra": "dado_de_terceiro", "inicio_em": null, "motivo": "A foto mostra nudez"}'::jsonb)
  || (select jsonb_agg(jsonb_build_object('lado', 'quem_denunciou', 'modelo', 'denuncia_retirado', 'protocolo', x, 'motivo', 'A foto mostra nudez') order by x) from unnest(array[pg_temp.oc('foto'), pg_temp.oc('foto2')]) x),
  'E2b antes de decidir, a resposta mostra o que cada lado vai ler, sem endereço');
select is(row((select v ->> 'confirmada' from previa), (pg_temp.esc('foto')).decisao, (select count(*) from public.ocorrencia where resolvido_em is not null and id in (pg_temp.oc('foto'), pg_temp.oc('foto2'))),
              (select count(*) from pgmq.q_email where message ->> 'tipo' like 'decisao%'))::text, '(false,,0,0)', 'E2c e nada mudou');
select is((pg_temp.previa('foto', 'retirar', 8, 'A foto mostra outra coisa', array['foto2'], (select v ->> 'confirmacao' from previa), regra => 'dado_de_terceiro'))::jsonb ->> 'confirmada', 'false', 'E2d o código de um texto não confirma outro');
select is((pg_temp.previa('foto', 'manter', 8, 'A foto mostra nudez', array['foto2'], (select v ->> 'confirmacao' from previa)))::jsonb ->> 'confirmada', 'false', 'E2e nem a decisão contrária');
select is((pg_temp.previa('foto', 'retirar', 8, 'A foto mostra nudez', array['foto2'], (select v ->> 'confirmacao' from previa), regra => 'ofensa'))::jsonb ->> 'confirmada', 'false', 'E2f nem a mesma decisão com outra regra');
select is(pg_temp.decidir('foto', 'retirar', 8, E'  A foto mostra nudez.\n ', array['foto2'], regra => 'dado_de_terceiro')::jsonb - 'decidida_em' - 'emails',
  jsonb_build_object('ocorrencia_id', pg_temp.oc('foto'), 'ja_estava_decidida', false, 'confirmada', true, 'decisao', 'retirar', 'conteudo_no_ar', false,
                     'motivo_publico', false, 'regra', 'dado_de_terceiro', 'denuncias_encerradas', (select jsonb_agg(x order by x) from unnest(array[pg_temp.oc('foto'), pg_temp.oc('foto2')]) x)), 'E3 lidas as duas, a decisão vale para as duas');
select is((select row(decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)::text from privado.conteudo_escondido where id = (pg_temp.esc('foto')).id),
  row('retirar', 'A foto mostra nudez', privado.agora(), pg_temp.id(8), null)::text, 'E4 fica quem decidiu, quando e por quê');
select is(pg_temp.foto(51), 'ocultada', 'E5 a foto segue fora do ar');
select is((select array_agg(distinct row(resolvido_em, resultado)::text) from public.ocorrencia where id in (pg_temp.oc('foto'), pg_temp.oc('foto2'))),
  array[row(privado.agora(), 'Denúncia analisada e encerrada pela Equipe Frila.')::text], 'E6 as duas encerradas, com o texto fixo');
select is((select count(*)::int from public.ocorrencia where tipo = 'suporte' and autor_id = pg_temp.id(8) and motivo like 'Encerramento da denúncia %: conteúdo retirado. A foto mostra nudez'), 2, 'E7 com uma linha de auditoria cada');
select is((select count(*)::int from pgmq.q_email q where q.message ->> 'tipo' like 'decisao%' and (select count(*) from jsonb_object_keys(q.message)) = 2), 3, 'E8 três pedidos na fila, só com o tipo e o id');
select ok(pg_temp.decidir('foto', 'retirar', outras => array['foto2']) like '%"ja_estava_decidida": true%', 'E9 repetir responde que já estava decidida');
select is(pg_temp.decidir('foto', 'manter'), 'denuncia_ja_decidida -', 'E10 e a decisão contrária é recusada');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' like 'decisao%'), 3, 'E11 sem e-mail novo');
select is(pg_temp.correio(), 'denuncia_retirado>14 denuncia_retirado>15 escondido>1 retirado>11', 'E12 um e-mail por lado: quem publicou e cada pessoa que denunciou');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc('foto')), null, 'E12b e nenhum se repete para quem denunciou');
select is((select dados from carta where tipo = 'retirado'), '{"modelo": "retirado", "para": "c984-11@frila.test", "conteudo": "foto_perfil", "regra": "dado_de_terceiro", "inicio_em": null, "motivo": "A foto mostra nudez"}'::jsonb, 'E13 a quem publicou: o conteúdo, o motivo da decisão e a regra que a equipe escolheu, e não o motivo da denúncia');
select is((select dados from carta where tipo = 'denuncia_retirado' and para = 15), jsonb_build_object('modelo', 'denuncia_retirado', 'para', 'c984-15@frila.test', 'protocolo', pg_temp.oc('foto2'), 'motivo', 'A foto mostra nudez'), 'E14 a quem denunciou: o próprio protocolo e o motivo');
select throws_like(format('select privado.devolver_conteudo(%L)', (pg_temp.esc('foto')).id), '%conteudo_retirado%', 'E14b o que foi retirado não volta pela devolução');
select ok(not has_function_privilege('service_role', 'privado.devolver_conteudo(uuid)', 'execute'), 'E14c que a conta de serviço nem executa: devolver é consequência da decisão');
-- Denúncia nova de conteúdo já retirado: responde-se a ela, sem avisar de novo quem publicou.
select is(pg_temp.denunciar('foto3', 12, pg_temp.pessoa(11, '{"conteudo": "foto_perfil"}')), 'true', 'E15 outra denúncia da foto já retirada: está fora do ar');
select is(pg_temp.decidir('foto3', 'manter'), 'conteudo_ja_decidido -', 'E16 não se mantém o que já foi retirado');
select ok(pg_temp.decidir('foto3', 'retirar') like '%"ja_estava_decidida": false%', 'E17 a decisão a alcança');
select is(pg_temp.correio(), 'denuncia_retirado>12', 'E18 e só quem denunciou recebe');

-- ── F. Manter ─────────────────────────────────────────────────────────────────
select ok(pg_temp.decidir('vaga', 'manter')::jsonb @> '{"decisao": "manter", "conteudo_no_ar": true}', 'F1 a equipe mantém o texto da vaga');
select is(pg_temp.vaga(31), (select vaga from antes), 'F2 que volta idêntico');
select is((select row(original, voltou, devolvido_em)::text from privado.conteudo_escondido where id = (pg_temp.esc('vaga')).id), row('{}'::jsonb, true, privado.agora())::text, 'F3 sem cópia guardada');
select is(pg_temp.correio(), 'denuncia_mantido>14 voltou>1', 'F4 um e-mail por lado');
select is((select dados - 'inicio_em' from carta where tipo = 'voltou'), '{"modelo": "voltou", "para": "c984-1@frila.test", "conteudo": "texto_vaga", "regra": "violencia_mulher"}'::jsonb, 'F5 a quem publicou, sem o motivo escrito pela equipe');
select is((select (dados ->> 'inicio_em')::timestamptz from carta where tipo = 'voltou'), '2027-01-12 21:00+00'::timestamptz, 'F6 e com a data da vaga');

-- "Voltou" só para quem soube que tinha saído, e depois do primeiro aviso.
select is(pg_temp.denunciar('recado', 12, pg_temp.casa(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41)))), 'true', 'F7 o recado sai do ar');
select ok(pg_temp.decidir('recado', 'manter') like '%"conteudo_no_ar": true%', 'F8 e a equipe o mantém antes de o primeiro aviso sair');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', (pg_temp.esc('recado')).id), '{"aguardar": true}'::jsonb, 'F9 com o primeiro aviso na fila, o segundo espera');
select is(privado.dados_do_email((pg_temp.oc('recado'))) ->> 'autor_pendente', 'false', 'F10 o recebimento não sai depois da decisão');
select is(pg_temp.correio(), 'denuncia_mantido>12', 'F11 quem publicou não recebe nem um nem outro');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', (pg_temp.esc('recado')).id), null, 'F12 e o pedido se arquiva');

-- ── G. O que já foi analisado e mantido ───────────────────────────────────────
-- Foto da casa (52): uma denúncia comum antes, de quando a chave estava desligada, uma urgente mantida, e depois a mesma de novo.
select pg_temp.agora('2027-01-11 14:00:00');
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select pg_temp.denunciar('comum', 13, pg_temp.casa(jsonb_build_object('motivo', 'assedio', 'midia_id', pg_temp.id(52))));
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select is(pg_temp.denunciar('casa1', 14, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52)))), 'true', 'G1 a foto da casa sai do ar');
select ok(pg_temp.decidir('casa1', 'manter', motivo => 'A foto mostra o salão vazio') like '%"conteudo_no_ar": true%', 'G2 e é mantida');
select is(pg_temp.correio(), 'denuncia_mantido>14', 'G3 decidida antes do primeiro aviso, só quem denunciou recebe');
select pg_temp.agora('2027-01-11 15:00:00');
select is(pg_temp.denunciar('casa2', 15, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52)))), 'false', 'G4 a mesma denúncia, de outra pessoa, não esconde');
select is(pg_temp.foto(52), 'aprovada', 'G5 nem somada à comum de antes');
select is(pg_temp.avisos('denuncia\_urgente\_%'), 0, 'G6 sem alerta de urgência');
select is((select row((v ->> 'decidir_ate')::timestamptz)::text from g where k = 'casa2'), row('2027-01-12 15:00+00'::timestamptz)::text, 'G7 a equipe a lê em 24 horas');
select ok(exists (select 1 from privado.moderacao_pendente() where ocorrencia_id = pg_temp.oc('casa2')), 'G8 e ela está na fila');
select is(privado.dados_do_email(pg_temp.oc('casa2')) ->> 'equipe_pendente', 'true', 'G9 com o e-mail da equipe');
select is(privado.dados_do_email(pg_temp.oc('casa2')) ->> 'autor_pendente', 'true', 'G10 e o recebimento a quem denunciou');
select is(pg_temp.correio(), 'nada', 'G11 sem resposta automática: ninguém leu esta denúncia ainda');
delete from privado.alerta_emitido;
select privado.verificar_saude();
select is(pg_temp.avisos('denuncia\_urgente\_aberta'), 0, 'G12 o vigia não a trata como conteúdo por tirar do ar');
delete from pgmq.q_email;
select ok(pg_temp.decidir('casa2', 'manter', motivo => 'A foto mostra o salão vazio', publico => true) like '%"conteudo_no_ar": true%', 'G13 lida, a equipe decide');
select is(pg_temp.correio(), 'denuncia_mantido>15', 'G14 e só então quem denunciou recebe; quem publicou não soube de nada');
-- A resposta pronta: só com o motivo liberado por quem decidiu, quem avisa dito e a pessoa adulta.
create function pg_temp.pronta(k text) returns text language sql as
  $$ select coalesce(e ->> 'mantido_antes', '-') || ' ' || coalesce(e ->> 'resposta_pronta', '-') from privado.dados_do_email(pg_temp.oc(k)) e $$;
create function pg_temp.repete(k text, conta int, corpo jsonb) returns text language sql as
  $$ select pg_temp.denunciar(k, conta, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52)) || corpo)) $$;
select is(array[pg_temp.repete('rp1', 2, '{"papel": "outra_pessoa"}'), pg_temp.repete('rp2', 2, '{}'), pg_temp.repete('rp3', 2, '{"papel": "outra_pessoa", "parece_menor": "nao_sei"}'),
  pg_temp.repete('rp4', 2, '{"papel": "outra_pessoa", "parece_menor": null}')], array_fill('false'::text, array[4]), 'G14b quatro repetidas: nenhuma esconde');
select is(pg_temp.pronta('rp1'), 'true A foto mostra o salão vazio', 'G14c quem disse que o conteúdo não é sobre si recebe a decisão anterior na hora');
select is(array[pg_temp.pronta('rp2'), pg_temp.pronta('rp3'), pg_temp.pronta('rp4')], array_fill('true -'::text, array[3]), 'G14d sem dizer quem é, ou com dúvida de idade, só o recebimento');
select is(pg_temp.pronta('comum'), '- -', 'G14e a denúncia comum não muda');
select is(pg_temp.correio(), 'nada', 'G14f a resposta vai no próprio recebimento, e não num segundo e-mail');
update privado.midia set estado = 'ocultada' where id = pg_temp.id(52);
select is(pg_temp.pronta('rp1'), 'true -', 'G14g foto que saiu do ar por outro caminho: só o recebimento');
update privado.midia set estado = 'aprovada' where id = pg_temp.id(52);
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('rp1');
select is(privado.motivo_da_resposta_pronta(pg_temp.oc('rp1')), null, 'G14h caso separado: nenhuma resposta pronta');
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.oc('rp1');
select is(pg_temp.pronta('rp1'), 'true A foto mostra o salão vazio', 'G14i desfeitos os dois, ela volta');
-- Os três fatos novos.
select is(pg_temp.denunciar('vit1', 12, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52), 'papel', 'vitima'))), 'true', 'G15 a pessoa exposta avisa pela primeira vez: esconde');
select is(pg_temp.pronta('rp1'), 'true -', 'G15b com a foto escondida outra vez, a resposta pronta deixa de valer');
select pg_temp.agora(to_char(privado.agora() at time zone 'UTC' + interval '1 second', 'YYYY-MM-DD HH24:MI:SS'));
select ok(pg_temp.decidir('vit1', 'manter') like '%"conteudo_no_ar": true%', 'G16 a equipe mantém de novo');
select is(pg_temp.denunciar('vit2', 12, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52), 'papel', 'vitima'))), 'false', 'G17 a mesma pessoa repete: não esconde');
select is(pg_temp.pronta('vit2'), 'true -', 'G17b e esta decisão não liberou o motivo: só o recebimento');
create function pg_temp.texto(k text, conta int, corpo jsonb) returns text language sql as
  $$ select pg_temp.denunciar(k, conta, pg_temp.casa(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(34)) || corpo)) $$;
select pg_temp.texto('tx1', 14, '{}');
select pg_temp.decidir('tx1', 'manter', motivo => 'O texto só descreve o traje', publico => true);
select is(pg_temp.texto('tx2', 2, '{"papel": "outra_pessoa"}') || ' ' || pg_temp.pronta('tx2'), 'false true O texto só descreve o traje', 'G17c o texto da vaga também tem resposta na hora');
select is(pg_temp.texto('tx3', 12, '{"papel": "vitima"}') || ' ' || pg_temp.pronta('tx2'), 'true true -', 'G17d e a perde enquanto estiver escondido outra vez');
select pg_temp.decidir('tx3', 'manter');
select pg_temp.correio();
select is(pg_temp.denunciar('rep', 11, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52), 'papel', 'representante', 'representacao', 'advogado'))), 'true', 'G18 quem representa outra pessoa exposta: esconde');
select ok(pg_temp.decidir('rep', 'manter') like '%"conteudo_no_ar": true%', 'G19 e a equipe mantém');
create function pg_temp.volta_a_esconder(k text, conta int, corpo jsonb) returns text language plpgsql as $$
declare v text := pg_temp.texto(k, conta, corpo);
begin
  if v = 'true' then perform pg_temp.decidir(k, 'manter'); end if;
  return v;
end $$;
select is(array(select pg_temp.volta_a_esconder('rep_' || r, n, jsonb_build_object('papel', 'representante', 'representacao', r))
                  from (values (13, 'autoridade'), (14, 'responsavel_legal'), (15, 'pessoa_autorizada')) x (n, r) order by n), array_fill('true'::text, array[3]), 'G19b os outros três tipos de representante valem igual');
select is(pg_temp.volta_a_esconder('pessoa', 11, '{"papel": "vitima"}'), 'true', 'G19c o representante avisou antes, e a própria pessoa avisa depois: esconde');
select is(pg_temp.volta_a_esconder('rep_de_novo', 13, '{"papel": "representante", "representacao": "autoridade"}'), 'false', 'G19d a mesma conta vale uma vez');
select pg_temp.correio();
select is(pg_temp.denunciar('outro', 15, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52), 'motivo', 'conteudo_intimo', 'papel', 'outra_pessoa'))), 'true', 'G20 outro motivo: esconde');
select ok(pg_temp.decidir('outro', 'manter') like '%"conteudo_no_ar": true%', 'G21 e a equipe mantém');
select pg_temp.correio();
select is(pg_temp.denunciar('vaga2', 15, pg_temp.casa(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(31)))), 'false', 'G22 o texto da vaga já mantido: não esconde');
select is(pg_temp.vaga(31), (select vaga from antes), 'G23 e continua no ar');
update public.vaga set observacoes = 'Observação trocada' where id = pg_temp.id(31);
select is(pg_temp.denunciar('vaga3', 11, pg_temp.casa(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(31)))), 'true', 'G24 o conteúdo mudou: esconde');
-- A denúncia já respondida que, lida, pede outra decisão: quem denunciou recebe a nova.
select ok(pg_temp.decidir('vaga3', 'manter') like '%"conteudo_no_ar": true%', 'G24c a equipe mantém o texto novo');
select pg_temp.correio();
select ok(pg_temp.separar('vaga2') like '%"conteudo_oculto": true%', 'G24d a repetida, lida, vira caso separado, e o texto sai do ar');
select pg_temp.separar('vaga2', separar => false);
select ok(pg_temp.decidir('vaga2', 'retirar', motivo => 'O texto ameaça uma pessoa') like '%"decisao": "retirar"%', 'G24e desfeito, a equipe retira');
select is(pg_temp.correio(), 'denuncia_retirado>15 retirado>1', 'G24f e os dois lados recebem a decisão nova');
-- As comuns, depois da decisão e com a chave desligada: duas pessoas novas ainda ocultam a foto, e a repetição urgente não soma.
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select pg_temp.agora('2027-01-11 16:00:00');
select pg_temp.denunciar('comum2', 11, pg_temp.casa(jsonb_build_object('motivo', 'assedio', 'midia_id', pg_temp.id(52))));
select pg_temp.denunciar('casa3', 2, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52))));
select is(pg_temp.foto(52), 'aprovada', 'G25 uma comum e uma repetida depois da decisão: a foto fica');
select pg_temp.denunciar('comum3', 14, pg_temp.casa(jsonb_build_object('motivo', 'discriminacao', 'midia_id', pg_temp.id(52))));
select is(pg_temp.foto(52), 'ocultada', 'G26 duas comuns depois da decisão ocultam, como sempre');
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select is(pg_temp.denunciar('casa4', 13, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(52)))), 'true', 'G27 com a foto já fora do ar, ninguém responde que ela ficou no ar');
select is((pg_temp.esc('casa4')).decisao, null, 'G28 e a equipe decide');

-- ── H. O que a pessoa apagou durante a análise ────────────────────────────────
delete from pgmq.q_email;
select is(pg_temp.denunciar('perfil', 14, pg_temp.pessoa(11, '{"conteudo": "texto_perfil"}')), 'true', 'H1 os textos do perfil saem do ar');
savepoint vazio;
select pg_temp.como(11, $$ select public.atualizar_apresentacao_profissional('{"apresentacao": null, "onde_trabalhei": null, "cursos": [], "idiomas": []}') $$);
select is((pg_temp.esc('perfil')).apagado, '{}'::text[], 'H1b');
select ok(pg_temp.decidir('perfil', 'manter') like '%"conteudo_no_ar": true%', 'H1c');
select is(pg_temp.perfil(), (select perfil from antes), 'H1d');
rollback to savepoint vazio;
select pg_temp.como(11, $$ select public.atualizar_apresentacao_profissional('{"apresentacao": "Texto escrito durante a análise"}') $$);
select pg_temp.como(11, $$ select public.atualizar_apresentacao_profissional('{"apresentacao": null, "idiomas": []}') $$);
select is((pg_temp.esc('perfil')).apagado, array['apresentacao'], 'H2');
select ok((pg_temp.esc('perfil')).original ->> 'apresentacao' = 'Sobre mim sintético', 'H3 que fica guardado até a equipe decidir');
select pg_temp.como(11, $$ select public.atualizar_apresentacao_profissional('{"onde_trabalhei": "Lugar novo", "cursos": []}') $$);
select ok(pg_temp.decidir('perfil', 'manter') like '%"conteudo_no_ar": true%', 'H4 a equipe mantém');
select is(pg_temp.perfil(), 'Lugar novo|{"Curso um","Curso dois"}|Inclui sintético', 'H5');
select is((pg_temp.esc('perfil')).original, '{}'::jsonb, 'H6 e o apagado sai da guarda');
select pg_temp.correio();
select pg_temp.como(11, $$ select public.atualizar_apresentacao_profissional('{"onde_trabalhei": null}') $$);
select is((pg_temp.esc('perfil')).apagado, array['apresentacao', 'onde_trabalhei'], 'H6b');
select is(pg_temp.denunciar('perfil2', 14, pg_temp.pessoa(11, '{"conteudo": "texto_perfil"}')), 'true', 'H7 os textos mudaram: a denúncia nova esconde');
select pg_temp.como(11, $$ select public.atualizar_apresentacao_profissional('{"apresentacao": "Escrito de novo", "onde_trabalhei": "Outro lugar", "cursos": ["Curso um", "Curso dois"]}') $$);
select pg_temp.como(11, $$ select public.atualizar_apresentacao_profissional('{"apresentacao": null, "onde_trabalhei": null, "cursos": []}') $$);
select pg_temp.como(11, 'select public.definir_servicos(''[]'')');
select is(pg_temp.correio(), 'escondido>11', 'H8 quem publicou recebe o primeiro aviso');
select ok(pg_temp.decidir('perfil2', 'manter')::jsonb @> '{"decisao": "manter", "conteudo_no_ar": false}', 'H9 apagado tudo, nada volta, e a resposta diz');
select is(pg_temp.perfil(), '', 'H10 o perfil fica vazio');
select is(pg_temp.correio(), 'apagado>11 denuncia_apagado>14', 'H11 e cada lado recebe o texto de quem não tem mais conteúdo no ar');
-- Quem apagou escreve o mesmo de novo: aquele "manter" não chegou a valer, porque nada voltou ao ar.
update public.profissional set cursos = array['Curso um', 'Curso dois'] where id = pg_temp.id(111);
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, inclui) select pg_temp.id(111), f.id, 'hora', 5000, 'Inclui sintético' from public.funcao f where f.nome = 'garçom';
select is(pg_temp.denunciar('perfil2b', 15, pg_temp.pessoa(11, '{"conteudo": "texto_perfil"}')), 'true', 'H11b escrito de novo, a denúncia esconde');
select pg_temp.como(11, format('select public.definir_servicos(%L)', jsonb_build_array(jsonb_build_object('funcao_id', (select id from public.funcao where nome = 'garçom'), 'unidade', 'hora', 'valor_centavos', 6000))));
select pg_temp.decidir('perfil2b', 'manter');
select is(pg_temp.perfil(), '{"Curso um","Curso dois"}|Inclui sintético', 'H11c');
select pg_temp.correio();
update public.profissional set apresentacao = 'Texto para retirar' where id = pg_temp.id(111);
select pg_temp.denunciar('perfil3', 14, pg_temp.pessoa(11, '{"conteudo": "texto_perfil"}'));
select pg_temp.como(11, $$ select public.atualizar_apresentacao_profissional('{"apresentacao": ""}') $$);
select ok(pg_temp.decidir('perfil3', 'retirar', motivo => 'O texto ameaça uma pessoa') like '%"decisao": "retirar"%', 'H12 retirado');
select is((pg_temp.esc('perfil3')).original ->> 'apresentacao', 'Texto para retirar', 'H13 o original continua guardado, mesmo apagado pela pessoa');

-- ── I. Conteúdo no ar, conteúdo que não existe e texto que a equipe já ocultou ─
create function pg_temp.quebra() returns trigger language plpgsql as $$ begin raise exception 'falha sintética'; end $$;
create trigger quebra_984 before update on public.vaga for each row execute function pg_temp.quebra();
select is(pg_temp.denunciar('falhou', 14, pg_temp.casa(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(32)))), 'false', 'I1 esconder falhou: o texto ficou no ar');
drop trigger quebra_984 on public.vaga;
delete from pgmq.q_email;
select ok(pg_temp.decidir('falhou', 'retirar', motivo => 'O texto ameaça uma pessoa') like '%"decisao": "retirar"%' and pg_temp.vaga(32) = 'Texto não disponível', 'I2 retirar tira do ar na hora da decisão');
select is(array(select privado.sem_marca_de_removido(x) from unnest(array['Texto não disponível', 'Nome do evento não disponível', '[removido pela moderação]', 'Pessoa Sintética']) x), array[null, null, null, 'Pessoa Sintética'], 'I2b e a frase no lugar dele não vai para uma vaga nova');
select is(pg_temp.correio(), 'denuncia_retirado>14 retirado>1', 'I3 com um e-mail por lado');
select pg_temp.denunciar('nenhum', 14, pg_temp.casa('{"conteudo": "nenhum"}'));
select is(pg_temp.decidir('nenhum', 'manter'), 'sem_conteudo_para_decidir -', 'I4 sem conteúdo do Frila, não há o que decidir');
select is(pg_temp.decidir('nenhum', 'fora_do_frila', motivo => 'Curta'), 'justificativa_insuficiente -', 'I5 "não está no Frila" pede justificativa');
select ok(pg_temp.decidir('nenhum', 'fora_do_frila', motivo => 'O link é de outro aplicativo') like '%"ja_estava_decidida": false%', 'I5b e encerra a denúncia');
select ok(pg_temp.decidir('nenhum', 'fora_do_frila', motivo => 'O link é de outro aplicativo') like '%"ja_estava_decidida": true%', 'I5c repetir não muda nada');
select is(pg_temp.decidir('nenhum', 'manter'), 'denuncia_ja_decidida -', 'I5d e outra decisão é recusada');
select is(pg_temp.correio(), 'denuncia_fora>14', 'I5e só quem denunciou recebe, uma vez');
select is((select dados from carta where tipo = 'denuncia_fora'), jsonb_build_object('modelo', 'denuncia_fora', 'para', 'c984-14@frila.test', 'protocolo', pg_temp.oc('nenhum')), 'I5f sem a justificativa da equipe');
select pg_temp.denunciar('nome', 14, pg_temp.casa('{"conteudo": "nome"}'));
select is(pg_temp.decidir('nome', 'fora_do_frila', motivo => 'O link é de outro aplicativo'), 'conteudo_no_frila -', 'I5g o nome do perfil está no Frila');
create trigger quebra_984 before update on public.vaga for each row execute function pg_temp.quebra();
select pg_temp.denunciar('existe', 14, pg_temp.casa(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(33))));
drop trigger quebra_984 on public.vaga;
select is(pg_temp.decidir('existe', 'fora_do_frila', motivo => 'O link é de outro aplicativo'), 'conteudo_no_frila -', 'I5h o texto da vaga também');
select is(pg_temp.vaga(33), (select vaga from antes), 'I5i e a recusa não o esconde');
select pg_temp.denunciar('nenhum2', 14, pg_temp.casa('{"conteudo": "nenhum"}'));
select ok(pg_temp.encerrar('nenhum2') like '%"ja_estava_encerrada": false%', 'I5j encerrar sem responder continua possível');
select is(pg_temp.decidir('nenhum2', 'manter'), 'denuncia_encerrada -', 'I6 encerrada sem decisão não ganha uma depois');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'analisada' where id in (pg_temp.oc('nome'), pg_temp.oc('existe'));
select pg_temp.denunciar('semfoto', 13, pg_temp.casa('{"motivo": "assedio"}'));
select is(pg_temp.decidir('semfoto', 'retirar'), 'campo_invalido ocorrencia_id', 'I7 motivo comum sem foto não passa por aqui');
select privado.operacao_moderar_texto(pg_temp.id(33), 'ocultar', 'Teste sintético', pg_temp.id(8));
select pg_temp.denunciar('equipe', 14, pg_temp.casa(jsonb_build_object('conteudo', 'texto_vaga', 'vaga_id', pg_temp.id(33))));
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'conteudo_escondido'), 0, 'I8 texto que a equipe já tinha ocultado: sem aviso de "escondemos"');
select is(pg_temp.decidir('equipe', 'manter'), 'texto_ocultado_pela_equipe -', 'I9 e só a mão da equipe o devolve');
select ok(pg_temp.decidir('equipe', 'retirar') like '%"decisao": "retirar"%', 'I10 retirar vale');
select pg_temp.correio();

-- ── J. O caso com roteiro próprio ─────────────────────────────────────────────
update privado.midia set estado = 'removida' where id = pg_temp.id(51);
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(53), pg_temp.id(12), 'profissional', 'foto_perfil', 'perfil/984-53.jpg', 'image/jpeg', 1000, 'aprovada');
select pg_temp.denunciar('sep1', 14, pg_temp.pessoa(12, '{"conteudo": "foto_perfil", "motivo": "conteudo_intimo", "papel": "outra_pessoa"}'));
select is(pg_temp.separar('sep1', 14), 'sem_permissao operador_id', 'J1 só a equipe separa');
select is(pg_temp.separar('vaga', 9), 'sem_permissao operador_id', 'J1b sem relação com o caso');
select is(pg_temp.separar('sep1', just => 'Curta'), 'justificativa_insuficiente -', 'J2 com justificativa');
select is(pg_temp.separar('sep1')::jsonb, jsonb_build_object('ocorrencia_id', pg_temp.oc('sep1'), 'separada', true, 'mudou', true, 'conteudo_oculto', true, 'quem_publicou_avisado_em', null,
  'quem_denunciou', jsonb_build_array(jsonb_build_object('ocorrencia_id', pg_temp.oc('sep1'), 'recebimento_em', null, 'decisao_em', null))), 'J3 separado antes de o aviso sair');
select is(pg_temp.denunciar('sep2', 15, pg_temp.pessoa(12, '{"conteudo": "foto_perfil"}')), 'true', 'J4 outra denúncia da mesma foto');
select is(array[privado.dados_do_email(pg_temp.oc('sep1')) ->> 'autor_pendente', privado.dados_do_email(pg_temp.oc('sep2')) ->> 'autor_pendente', privado.dados_do_email(pg_temp.oc('sep1')) ->> 'equipe_pendente'],
  array['true', 'true', 'true'], 'J5 as duas pessoas e a equipe recebem');
select is(array[privado.dados_do_email(pg_temp.oc('sep1')) ->> 'separada', privado.dados_do_email(pg_temp.oc('sep2')) ->> 'separada', privado.dados_do_email(pg_temp.oc('casa2')) ->> 'separada'], array['true', 'true', null], 'J5b as duas, só o recibo neutro');
select is(pg_temp.avisos('caso\_separado\_' || left(pg_temp.oc('sep1')::text, 8)), 1, 'J5c e a equipe é avisada na hora, só com o começo do protocolo');
select is(pg_temp.correio(), 'nada', 'J6 e quem publicou não recebe aviso');
select is(array[pg_temp.decidir('sep1', 'retirar', outras => array['sep2']), pg_temp.decidir('sep2', 'manter')], array['caso_separado -', 'caso_separado -'], 'J7 a decisão comum é recusada nas duas');
select is(pg_temp.encerrar('sep1'), 'conteudo_sem_decisao ocorrencia_id', 'J8 e a denúncia não se encerra');
select ok(pg_temp.separar('sep1') like '%"mudou": false%', 'J9 repetir não muda nada');
select is((select count(*)::int from public.ocorrencia where tipo = 'suporte' and autor_id = pg_temp.id(8) and motivo like 'Caso separado, denúncia ' || pg_temp.oc('sep1') || ':%'), 1, 'J10 uma linha de auditoria');
select ok(pg_temp.separar('sep1', separar => false) like '%"separada": false%', 'J11 separado por engano, volta à fila comum');
select ok(not privado.denuncia_separada(pg_temp.oc('sep2')), 'J11b com a outra denúncia da mesma foto');
select ok(pg_temp.decidir('sep1', 'retirar', motivo => 'A foto mostra nudez', outras => array['sep2']) like '%"decisao": "retirar"%', 'J12 e se decide');
select pg_temp.separar('sep2');
select is(pg_temp.correio(), 'nada', 'J13 separado depois da decisão: os e-mails ainda na fila não saem');
select pg_temp.separar('sep2', separar => false);
select is(pg_temp.correio(), 'denuncia_retirado>14 denuncia_retirado>15 retirado>12', 'J13a desfeito, saem os que ficaram devidos, um por lado');
select ok(pg_temp.separar('sep2')::jsonb @> jsonb_build_object('quem_publicou_avisado_em', privado.agora(), 'quem_denunciou', jsonb_build_array(jsonb_build_object('ocorrencia_id', pg_temp.oc('sep1'), 'decisao_em', privado.agora()))), 'J13a2 e separar de novo diz o que cada lado já recebeu');
select pg_temp.separar('sep2', separar => false);
-- Denúncia já encerrada, com o texto mantido: separar esconde de novo, e o engano desfeito devolve.
select ok(pg_temp.separar('recado') like '%"conteudo_oculto": true%', 'J13b separar uma denúncia já encerrada esconde o recado que tinha ficado');
select ok(pg_temp.separar('recado', separar => false) like '%"conteudo_oculto": false%', 'J13c e desfazer o põe de volta');
select is((select recado from public.chamada where id = pg_temp.id(41)), 'Recado sintético', 'J13d idêntico');
-- No ar, separar esconde.
update public.profissional set apresentacao = 'Texto sintético novo' where id = pg_temp.id(112);
create trigger quebra_984 before update on public.profissional for each row execute function pg_temp.quebra();
select is(pg_temp.denunciar('sep3', 14, pg_temp.pessoa(12, '{"conteudo": "texto_perfil"}')), 'false', 'J14 partida: o texto ficou no ar');
select ok(pg_temp.separar('sep3')::jsonb @> '{"separada": true, "mudou": true, "conteudo_oculto": false}' and pg_temp.separar('sep3') like '%NADA FOI ESCONDIDO%', 'J14b separar com o servidor falhando: a separação vale, e a resposta grita');
drop trigger quebra_984 on public.profissional;
select ok(pg_temp.separar('sep3') like '%"conteudo_oculto": true%', 'J15 separar tira o conteúdo do ar');
select is((select apresentacao from public.profissional where id = pg_temp.id(112)), null, 'J15b de verdade');
select is(pg_temp.correio(), 'nada', 'J16 sem avisar ninguém');
select pg_temp.denunciar('sepcomum', 15, pg_temp.casa('{"motivo": "outro"}'));
select ok(pg_temp.separar('sepcomum')::jsonb @> '{"separada": true, "conteudo_oculto": false}' and pg_temp.separar('sepcomum') like '%NADA FOI ESCONDIDO%', 'J17 denúncia de motivo comum também se separa; sem conteúdo apontado, a resposta grita que nada foi escondido');
select is(privado.dados_do_email(pg_temp.oc('sepcomum')) ->> 'separada', 'true', 'J17b e o recebimento dela vira o recibo neutro');
-- O roteiro inteiro do caso separado sem conteúdo apontado: a equipe tira à mão, e nada o encerra.
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em) values (pg_temp.id(317), pg_temp.id(34), '2027-01-16 21:00+00', '2027-01-17 02:00+00', 'confirmada', pg_temp.id(115), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(417), pg_temp.id(317), 15000, 'pendente');
select pg_temp.denunciar(k, 15, pg_temp.casa(jsonb_build_object('motivo', 'outro', 'turno_id', pg_temp.id(417)))) from unnest(array['septurno', 'turnocomum']) k;
select ok(pg_temp.separar('septurno') like '%tire à mão%', 'J17c denúncia comum de um turno: a resposta manda tirar à mão');
select privado.operacao_moderar_texto(pg_temp.id(34), 'ocultar', 'Teste sintético', pg_temp.id(8));
select is(array(select o.resolvido_em is null from unnest(array['septurno', 'turnocomum']) with ordinality x (k, n) join public.ocorrencia o on o.id = pg_temp.oc(k) order by n), array[true, true], 'J17d ocultar o texto não encerra nem a denúncia comum do turno, nem a separada');
select is(pg_temp.tenta(format('select privado.operacao_moderar_texto(%L, %L, %L, %L)', pg_temp.id(34), 'reexibir', 'Teste sintético', pg_temp.id(8))), 'conteudo_em_denuncia vaga_id', 'J17d2 com caso separado ligado à vaga, o texto não volta');
-- Para seguir o roteiro, a separação sai e volta.
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.oc('septurno');
select privado.operacao_moderar_texto(pg_temp.id(34), 'reexibir', 'Teste sintético', pg_temp.id(8));
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('septurno');
select pg_temp.denunciar('turnocomum3', 15, pg_temp.casa(jsonb_build_object('motivo', 'outro', 'turno_id', pg_temp.id(417))));
select privado.operacao_moderar_conteudo(pg_temp.id(34), 'ocultar', 'Teste sintético', pg_temp.id(8));
select is(array(select o.resolvido_em is null from unnest(array['septurno', 'turnocomum3']) with ordinality x (k, n) join public.ocorrencia o on o.id = pg_temp.oc(k) order by n), array[true, true], 'J17e ocultar a vaga inteira também não');
select is(pg_temp.tenta(format('select privado.operacao_moderar_conteudo(%L, %L, %L, %L)', pg_temp.id(34), 'reexibir', 'Teste sintético', pg_temp.id(8))), 'conteudo_em_denuncia vaga_id', 'J17e2 nem a vaga inteira');
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.oc('septurno');
select privado.operacao_moderar_conteudo(pg_temp.id(34), 'reexibir', 'Teste sintético', pg_temp.id(8));
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('septurno');
select is(pg_temp.encerrar('septurno'), 'caso_separado ocorrencia_id', 'J17f encerrar é recusado');
select throws_like(format('update public.ocorrencia set resolvido_em = privado.agora() where id = %L', pg_temp.oc('septurno')), '%caso_separado%', 'J17g também direto na tabela');
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em, falta) values (pg_temp.id(316), pg_temp.id(33), '2027-01-10 21:00+00', '2027-01-11 02:00+00', 'cancelada', pg_temp.id(115), '2027-01-09 13:00+00', true);
select is(pg_temp.tenta(format('select privado.anular_falta(%L, %L, %L, %L)', pg_temp.id(316), 'Falta anulada, caso sintético', pg_temp.id(8), pg_temp.oc('septurno'))), 'caso_separado ocorrencia_id', 'J17h anular uma falta não o encerra de carona');
select ok((select falta from public.posicao where id = pg_temp.id(316)), 'J17i e a recusa não deixa a anulação pela metade');
select pg_temp.correio();
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select pg_temp.denunciar('sepdes', 14, pg_temp.casa(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41))) || '{"alvo_tipo": "estabelecimento"}');
select is((select v ->> 'code' from g where k = 'sepdes'), 'campo_invalido', 'J18 recado de outra pessoa: a recusa de sempre');
delete from g where k = 'sepdes';
select pg_temp.denunciar('sepdes', 12, pg_temp.casa(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41))));
select is((select v ->> 'conteudo_oculto' from g where k = 'sepdes'), 'false', 'J18b partida: com a chave desligada, a denúncia não esconde');
select ok(pg_temp.separar('sepdes')::jsonb @> '{"conteudo_oculto": true}' and not pg_temp.separar('sepdes')::jsonb ? 'ATENCAO', 'J19 separar esconde mesmo com a chave desligada');
select is((select recado from public.chamada where id = pg_temp.id(41)), null, 'J19b de verdade');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values (pg_temp.id(56), pg_temp.id(15), 'profissional', 'foto_perfil', 'perfil/984-56.jpg', 'image/jpeg', 1000, 'aprovada');
select pg_temp.denunciar('sepfoto', 1, pg_temp.pessoa(15, jsonb_build_object('motivo', 'assedio', 'midia_id', pg_temp.id(56), 'parece_menor', null)));
select ok(pg_temp.separar('sepfoto')::jsonb @> '{"conteudo_oculto": true}', 'J19c e esconde a foto denunciada por motivo comum');
select is(pg_temp.foto(56), 'ocultada', 'J19d de verdade');
select ok(pg_temp.separar('sepfoto', separar => false)::jsonb @> '{"conteudo_oculto": false}', 'J19e não era: a denúncia comum não tem decisão a esperar, e a foto volta');
select is(pg_temp.foto(56), 'aprovada', 'J19f ao ar');
select ok(pg_temp.encerrar('sepfoto') like '%"ja_estava_encerrada": false%', 'J19g e a denúncia se encerra');
select is(pg_temp.correio(), 'nada', 'J19h sem e-mail novo');
update privado.midia set estado = 'removida' where id = pg_temp.id(56);
select pg_temp.separar('sepdes', separar => false);
select ok(pg_temp.decidir('sepdes', 'manter') like '%"conteudo_no_ar": true%', 'J19i escondido por separação e liberado, decide-se também com a chave desligada');
select pg_temp.correio();
select ok(pg_temp.decidir('casa4', 'manter', motivo => 'A foto mostra o salão vazio') like '%"conteudo_no_ar": true%', 'J20 desligada, o que já estava escondido ainda se decide');
select privado.mudar_denuncia_urgente(true, 'Teste sintético');

-- ── N. "A pessoa que aparece no conteúdo parece ter menos de 18 anos?" ─────────
select is(pg_temp.denunciar('inv', 14, pg_temp.pessoa(12, '{"conteudo": "foto_perfil", "parece_menor": "talvez"}')), 'campo_invalido', 'N1 resposta fora da lista');
delete from g where k = 'inv';
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(60 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/984-6' || n || '.jpg', 'image/jpeg', 1000, 'aprovada' from unnest(array[11, 14, 15]) n;
delete from pgmq.q_email;
-- "Não sei": esconde, e o aviso a quem publicou espera alguém olhar.
select is(pg_temp.denunciar('nsei', 14, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "parece_menor": "nao_sei"}')), 'true', 'N2 "não sei" esconde do mesmo jeito');
select is(row(privado.dados_do_email(pg_temp.oc('nsei')) ->> 'autor_pendente', privado.dados_do_email(pg_temp.oc('nsei')) ->> 'aviso_segurado', privado.dados_do_email(pg_temp.oc('nsei')) ->> 'separada')::text, '(true,true,)', 'N3 quem denunciou recebe na hora, e a equipe lê que o aviso está segurado');
select is(pg_temp.correio(), 'nada', 'N4 quem publicou ainda não recebe');
select ok(pg_temp.separar('nsei', separar => false)::jsonb @> '{"separada": false, "mudou": true, "conteudo_oculto": true, "quem_publicou_avisado_em": null}', 'N5 alguém olha e libera');
select is(pg_temp.correio(), 'escondido>11', 'N6 e o aviso sai');
select is(pg_temp.separar('nsei', separar => false), 'caso_nao_separado ocorrencia_id', 'N7 liberar de novo é recusado, e nada muda');
select is(privado.dados_do_email(pg_temp.oc('nsei')) ->> 'aviso_segurado', null, 'N8 nada mais segurado');
-- "Sim" depois do aviso: separa todas, e a hora do aviso fica.
select pg_temp.denunciar('sim1', 12, pg_temp.pessoa(11, '{"conteudo": "foto_perfil", "parece_menor": "sim"}'));
select ok(privado.denuncia_separada(pg_temp.oc('sim1')) and privado.denuncia_separada(pg_temp.oc('nsei')), 'N9 "sim" separa o caso ao nascer, com as outras do mesmo conteúdo');
select is(pg_temp.avisos('caso\_separado\_' || left(pg_temp.oc('sim1')::text, 8)), 1, 'N10 e avisa a equipe na hora');
select is(pg_temp.decidir('sim1', 'retirar', outras => array['nsei']), 'caso_separado -', 'N11 sem decisão comum');
select isnt((pg_temp.esc('sim1')).email_escondido_em, null, 'N12 a hora do aviso que já tinha saído está guardada');
-- "Sim" primeiro: quem publicou não recebe nada, até alguém dizer que não é o caso.
delete from pgmq.q_email;
select is(pg_temp.denunciar('sim2', 12, pg_temp.pessoa(14, '{"conteudo": "foto_perfil", "parece_menor": "sim"}')), 'true', 'N13 "sim" esconde');
select is(row(privado.dados_do_email(pg_temp.oc('sim2')) ->> 'autor_pendente', privado.dados_do_email(pg_temp.oc('sim2')) ->> 'separada')::text, '(true,true)', 'N14 quem denunciou recebe só o recibo');
select is(pg_temp.correio(), 'nada', 'N15 e quem publicou, nada');
select ok(pg_temp.separar('sim2', separar => false) like '%"mudou": true%', 'N16 não era');
select is(pg_temp.correio(), 'escondido>14', 'N17 volta ao caminho comum, e o aviso sai');
-- Em branco, com a decisão antes de liberar.
select is(pg_temp.denunciar('branco', 12, pg_temp.pessoa(15, '{"conteudo": "foto_perfil", "parece_menor": null}')), 'true', 'N18 em branco esconde');
select is(pg_temp.correio(), 'nada', 'N19 e segura o aviso');
select pg_temp.agora('2027-01-11 17:00:00');
select ok(pg_temp.decidir('branco', 'manter', motivo => 'A foto mostra o salão vazio') like '%"conteudo_no_ar": true%', 'N20 uma hora depois, a equipe mantém');
select is(pg_temp.correio(), 'denuncia_mantido>12 voltou_sem_aviso>15', 'N21 quem publicou fica sabendo do período e da volta num e-mail só');
select is(pg_temp.denunciar('rep1', 2, pg_temp.pessoa(15, '{"conteudo": "foto_perfil", "parece_menor": "nao_sei"}')), 'false', 'N22 a foto mantida, denunciada de novo: não esconde');
select is(pg_temp.denunciar('rep2', 1, pg_temp.pessoa(15, '{"conteudo": "foto_perfil", "parece_menor": "sim"}')), 'true', 'N23 com "sim", esconde sempre');
select ok(privado.denuncia_separada(pg_temp.oc('rep2')) and not privado.denuncia_separada(pg_temp.oc('rep1')), 'N24 e separa só o que está escondido agora');
delete from pgmq.q_email;
-- Uma pessoa disse que é adulta, a outra não sabe: espera.
update privado.midia set estado = 'aprovada' where id = pg_temp.id(53);
delete from privado.conteudo_escondido where referencia = pg_temp.id(53);
select pg_temp.denunciar('mix1', 1, pg_temp.pessoa(12, '{"conteudo": "foto_perfil"}'));
select pg_temp.denunciar('mix2', 2, pg_temp.pessoa(12, '{"conteudo": "foto_perfil", "parece_menor": "nao_sei"}'));
select is(pg_temp.correio(), 'nada', 'N25 uma dúvida basta para segurar o aviso que ainda não saiu');
select ok(pg_temp.decidir('mix1', 'retirar', motivo => 'A foto mostra nudez', outras => array['mix2']) like '%"decisao": "retirar"%', 'N26 decidir é olhar');
select is(pg_temp.correio(), 'denuncia_retirado>1 denuncia_retirado>2 retirado>12', 'N27 e a decisão sai para os dois lados');
select is(pg_temp.denunciar('simcomum', 15, pg_temp.casa('{"motivo": "outro", "parece_menor": "sim"}')), null, 'N28 em motivo comum, a resposta é a de sempre');
select ok(privado.denuncia_separada(pg_temp.oc('simcomum')) and pg_temp.avisos('caso\_separado\_' || left(pg_temp.oc('simcomum')::text, 8)) = 1, 'N29 mas o caso nasce separado');
select throws_ok(format($$ update privado.denuncia_detalhe set parece_menor = 'talvez' where ocorrencia_id = %L $$, pg_temp.oc('sim1')), '23514', null, 'N30 denuncia_detalhe_parece_menor');

-- ── K. A equipe é avisada antes de o prazo acabar ─────────────────────────────
delete from pgmq.q_email;
update privado.conteudo_escondido set decisao = 'retirar', regra_aplicada = 'ofensa', decisao_motivo = 'Limpeza do teste', decidido_em = privado.agora() where decisao is null and id <> (pg_temp.esc('sep3')).id;
update privado.denuncia_detalhe set separada_em = null where separada_em is not null and ocorrencia_id <> pg_temp.oc('sep3');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'analisada' where tipo = 'denuncia' and resolvido_em is null and id <> pg_temp.oc('sep3');
select pg_temp.agora('2027-01-12 10:00:00');
select is(pg_temp.denunciar('alerta', 11, pg_temp.casa(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41)))), 'campo_invalido', 'K1 partida: a chamada é de outra pessoa');
delete from g where k = 'alerta';
select is(pg_temp.denunciar('alerta', 12, pg_temp.casa(jsonb_build_object('conteudo', 'recado_chamada', 'chamada_id', pg_temp.id(41), 'motivo', 'conteudo_intimo', 'papel', 'vitima'))), 'true', 'K2 escondido às 10h');
create function pg_temp.vigia(em text) returns text language plpgsql as $$
begin
  perform pg_temp.agora(em); delete from privado.alerta_emitido where codigo not like 'denuncia\_2%'; delete from pgmq.q_email; perform privado.verificar_saude();
  return coalesce((select string_agg(replace(message ->> 'codigo', '_' || left(pg_temp.oc('alerta')::text, 8), ''), ' ' order by message ->> 'codigo') from pgmq.q_email
                    where message ->> 'codigo' ~ '^(denuncia_2|moderacao_vencida|denuncia_urgente_aberta)'), 'nada');
end $$;
select pg_temp.separar('sep3', separar => false);
select pg_temp.decidir('sep3', 'retirar', motivo => 'O texto ameaça uma pessoa');
select is(pg_temp.vigia('2027-01-13 05:59:59'), 'nada', 'K3 a mais de 4 horas do fim, silêncio');
select is(pg_temp.vigia('2027-01-13 06:00:00'), 'denuncia_20_horas', 'K4 às 20 horas, a equipe é avisada');
select is(pg_temp.vigia('2027-01-13 07:30:00'), 'nada', 'K4b uma vez só');
select is(pg_temp.vigia('2027-01-13 09:00:00'), 'denuncia_23_horas', 'K5 às 23 horas, outra vez');
select is(pg_temp.vigia('2027-01-13 10:00:00'), 'nada', 'K5b também uma vez só');
select is(pg_temp.vigia('2027-01-13 10:00:01'), 'moderacao_vencida', 'K6 vencido, vale o alerta de sempre');
delete from privado.alerta_emitido;
select pg_temp.separar('alerta');
select is(pg_temp.vigia('2027-01-13 07:00:00'), 'nada', 'K7 caso separado não entra nesta conta');
select pg_temp.separar('alerta', separar => false);
select pg_temp.decidir('alerta', 'manter');
delete from privado.alerta_emitido;
select is(pg_temp.vigia('2027-01-13 07:00:00'), 'nada', 'K8 decidido, também não');

-- ── L. Quem publicou, quando a pessoa saiu ────────────────────────────────────
select is(privado.quem_publicou('texto_vaga', pg_temp.id(32)), pg_temp.id(1), 'L1 quem escreveu o texto da vaga');
select is(privado.quem_publicou('foto_perfil', pg_temp.id(52)), pg_temp.id(1), 'L2 quem pôs a foto da casa');
select is(privado.quem_publicou('recado_chamada', pg_temp.id(41)), pg_temp.id(1), 'L3 quem escreveu o recado');
select is(privado.quem_publicou('texto_perfil', pg_temp.id(111)), pg_temp.id(11), 'L4 o dono do perfil');
select is(privado.quem_publicou('motivo_cancelamento', (select id from public.ocorrencia where tipo = 'cancelamento' and posicao_id = pg_temp.id(313))), pg_temp.id(13), 'L5 quem escreveu o motivo');
delete from public.membro_estabelecimento where usuario_id = pg_temp.id(1);
select is(privado.quem_publicou('texto_vaga', pg_temp.id(32)), pg_temp.id(4), 'L6 quem publicou saiu da casa: quem administra, e nunca o operador');
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora(), nome = 'Conta encerrada', email = null where id in (pg_temp.id(13), pg_temp.id(14));
select is(privado.quem_publicou('motivo_cancelamento', (select id from public.ocorrencia where tipo = 'cancelamento' and posicao_id = pg_temp.id(313))), null, 'L7 motivo de quem encerrou a conta não vai para a casa do turno');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc('sep3')), null, 'L8 quem denunciou e encerrou a conta não recebe');

-- ── M. Sigilo e permissões ────────────────────────────────────────────────────
select ok((select string_agg(privado.meus_dados(pg_temp.id(n))::text || pg_temp.como(n, 'select public.situacao_da_conta()')::text, ' ') from unnest(array[4, 11, 12]) n)
  not like all (array['%Janaína%', '%c984-14@%', '%c984-15@%', '%A foto mostra%', '%O texto ameaça%', '%Caso separado%', '%conteúdo retirado%']), 'M1 nem a exportação nem a conta de quem publicou falam de quem denunciou, da decisão ou da auditoria');
select ok((select string_agg(dados::text, ' ') from carta where tipo not like 'denuncia%') not like all (array['%protocolo%', '%relato%', '%Janaína%', '%Otávio%', '%papel%', '%vitima%'])
  and (select count(*) from carta where tipo in ('escondido', 'retirado', 'voltou')) > 5, 'M2 nem os e-mails');
select ok((select string_agg(dados::text, ' ') from carta where tipo like 'denuncia%') not like all (array['%relato%', '%Marcela%', '%Cantina%', '%conteudo_intimo%']), 'M3 e quem denunciou não lê nada de quem publicou');
select ok(not bool_or(has_function_privilege(r, p.oid, 'execute')), 'M4 o app não executa nenhuma função nova')
  from unnest(array['anon', 'authenticated']) r, pg_proc p
 where p.pronamespace = 'privado'::regnamespace
   and p.proname in ('denuncia_espera_decisao', 'denuncia_de_conteudo_mantido', 'conteudo_separado', 'denuncia_separada', 'impressao_do_escondido', 'decisao_anterior', 'quem_publicou',
                     'aplicar_decisao', 'emails_da_decisao', 'confirmar_correio_das_decisoes', 'avisar_decisao_perto_do_prazo', 'conferir_motivo_da_decisao', 'exigir_equipe_sem_relacao', 'travar_conteudo', 'conteudo_no_ar', 'operacao_decidir_denuncia', 'operacao_separar_denuncia',
                     'motivo_do_caso', 'motivo_da_resposta_pronta', 'aviso_segurado', 'avisar_caso_separado', 'denuncia_exige_decisao', 'dados_do_email_da_decisao', 'registrar_email_da_decisao', 'marcar_texto_apagado');
select ok(bool_and(has_function_privilege('service_role', f, 'execute')), 'M5 a operação e o correio, só com a conta de serviço')
  from unnest(array['privado.operacao_decidir_denuncia(uuid,text,text,uuid,uuid[],text,boolean,text,text[])', 'privado.confirmar_correio_das_decisoes()', 'privado.operacao_separar_denuncia(uuid,text,uuid,boolean)',
                    'privado.dados_do_email_da_decisao(text,uuid)', 'privado.registrar_email_da_decisao(text,uuid)']) f;
select throws_ok($$ insert into privado.conteudo_escondido (conteudo, referencia, original, decisao, decisao_motivo, decidido_em) values ('foto_perfil', gen_random_uuid(), '{}', 'apagar', 'x', privado.agora()) $$, '23514', null, 'M6 conteudo_escondido_decisao: só as duas decisões');
select throws_ok($$ insert into privado.conteudo_escondido (conteudo, referencia, original, decisao) values ('foto_perfil', gen_random_uuid(), '{}', 'manter') $$, '23514', null, 'M7 e nunca sem motivo e hora');
select throws_ok($$ insert into privado.conteudo_escondido (conteudo, referencia, original, decisao, decisao_motivo, decidido_em) values ('foto_perfil', gen_random_uuid(), '{}', 'retirar', 'x', privado.agora()) $$, '23514', null, 'M7b nem retirada sem regra');
select throws_ok($$ insert into privado.conteudo_escondido (conteudo, referencia, original, regra_aplicada) values ('foto_perfil', gen_random_uuid(), '{}', 'conteudo') $$, '23514', null, 'M7c nem regra fora da lista');
-- Decidir trava como esconder e devolver. A disputa em si está em scripts/corrida-denuncia-urgente.sh.
select ok(pg_get_functiondef('privado.travar_conteudo(text,uuid)'::regprocedure) !~* 'for\s+update', 'M8 decidir não pede trava que espere outra denúncia');

-- ── O. O tempo e as limpezas não encerram o caso separado ─────────────────────
select pg_temp.denunciar('septempo', 15, pg_temp.casa(jsonb_build_object('motivo', 'outro', 'turno_id', pg_temp.id(417))));
select pg_temp.separar('septempo');
select pg_temp.agora('2027-01-28 13:00:00');
select is(pg_temp.vigia('2027-01-28 13:00:00'), 'moderacao_vencida', 'O1 passado o prazo, o vigia cobra o caso separado de hora em hora');
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora(), nome = 'Conta encerrada', email = null where id = pg_temp.id(15);
select pg_temp.agora('2027-03-20 12:00:00');
select privado.executar_retencao_diaria();
select is((select row(o.motivo, o.relato)::text from public.ocorrencia o where o.id = pg_temp.oc('septempo')), '("[removido por exclusão de conta]",)', 'O2 partida: quem denunciou excluiu a conta, e a limpeza passou');
select ok((select o.resolvido_em is null and privado.denuncia_separada(o.id) from public.ocorrencia o where o.id = pg_temp.oc('septempo')), 'O3 o caso continua aberto e separado');
select is(pg_temp.encerrar('septempo'), 'caso_separado ocorrencia_id', 'O4 e continua sem encerrar');
select is(pg_temp.vigia('2027-03-20 13:00:00'), 'moderacao_vencida', 'O5 e cobrado');
select ok(pg_temp.separar('septempo', separar => false) like '%"separada": false%', 'O6 só sai depois que alguém o libera');
select ok(pg_temp.encerrar('septempo') like '%"ja_estava_encerrada": false%', 'O7 e aí se encerra');

-- ── P. Quem denunciou excluiu a conta com o caso aberto ───────────────────────
-- Três denúncias da mesma conta: o texto da vaga por decidir, a foto num caso separado e um texto de perfil que não se escondeu.
update privado.midia set estado = 'removida' where estabelecimento_id = pg_temp.id(21) and estado = 'aprovada';
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(57), pg_temp.id(1), pg_temp.id(21), 'estabelecimento', 'foto_perfil', 'perfil/984-57.jpg', 'image/jpeg', 1000, 'aprovada');
update public.vaga set responsavel_local = 'Recebe Sintético P', traje = 'Traje P', observacoes = 'Observação P' where id = pg_temp.id(34);
update public.profissional set apresentacao = 'Texto sintético P' where id = pg_temp.id(111);
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select is(array[pg_temp.texto('saiu_vaga', 2, '{}'), pg_temp.denunciar('saiu_foto', 2, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(57))))],
  array['true', 'true'], 'P1 partida: os dois conteúdos saem do ar');
select pg_temp.separar('saiu_foto');
select privado.mudar_denuncia_urgente(false, 'Teste sintético');
select is(pg_temp.denunciar('saiu_perfil', 2, pg_temp.pessoa(11, '{"conteudo": "texto_perfil"}')), 'false', 'P2 e o texto do perfil continua no ar');
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora(), nome = 'Conta encerrada', email = null where id = pg_temp.id(2);
select pg_temp.agora('2027-04-06 13:00:00');
select privado.executar_retencao_diaria();
select is(array(select o.motivo || ' ' || privado.motivo_do_caso(o.id) from public.ocorrencia o where o.id in (pg_temp.oc('saiu_vaga'), pg_temp.oc('saiu_foto'), pg_temp.oc('saiu_perfil'))),
  array_fill('[removido por exclusão de conta] violencia_mulher'::text, array[3]), 'P3 17 dias depois a limpeza trocou o motivo, e o caso continua com o dele');
select ok(pg_temp.separar('saiu_foto', separar => false)::jsonb @> '{"separada": false, "conteudo_oculto": true}', 'P4 liberar não devolve a foto: falta a decisão');
select is(pg_temp.foto(57), 'ocultada', 'P4b de verdade');
select is(pg_temp.encerrar('saiu_foto'), 'conteudo_sem_decisao ocorrencia_id', 'P5 nem se encerra sem ela');
select ok(pg_temp.decidir('saiu_foto', 'manter') like '%"conteudo_no_ar": true%', 'P6 manter decide');
select ok(pg_temp.decidir('saiu_vaga', 'retirar', motivo => 'O texto ameaça uma pessoa') like '%"decisao": "retirar"%', 'P7 retirar também');
select is(array[(pg_temp.esc('saiu_foto')).regra::text, (pg_temp.esc('saiu_vaga')).regra::text], array_fill('violencia_mulher'::text, array[2]), 'P8 e a decisão guarda a regra certa');
select ok(pg_temp.separar('saiu_perfil')::jsonb @> '{"separada": true, "conteudo_oculto": true}', 'P9 separar esconde o texto que estava no ar');
select is((select apresentacao from public.profissional where id = pg_temp.id(111)), null, 'P9b de verdade');
select is((pg_temp.esc('saiu_perfil')).regra::text, 'violencia_mulher', 'P9c com a regra certa');
-- Decidido o caso, a guarda se apaga. O motivo passa a vir da decisão, e a denúncia igual continua a não esconder.
select pg_temp.agora('2027-04-30 13:00:00');
select privado.executar_retencao_diaria();
select is((select count(*)::int from privado.guarda_da_apuracao g where g.origem_id = pg_temp.oc('saiu_foto')), 0, 'P10 decidido, a cópia do motivo sai da guarda');
select is(privado.motivo_do_caso(pg_temp.oc('saiu_foto')), 'violencia_mulher', 'P11 e o motivo do caso vem da decisão');
select privado.mudar_denuncia_urgente(true, 'Teste sintético');
select is(pg_temp.denunciar('igual', 12, pg_temp.casa(jsonb_build_object('conteudo', 'foto_perfil', 'midia_id', pg_temp.id(57), 'papel', 'outra_pessoa'))), 'false', 'P12 a denúncia igual não esconde outra vez');

select * from finish();
rollback;
