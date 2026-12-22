begin;
select plan(50);
-- Dados sintéticos compartilhados com a prova em várias conexões.
create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('94300000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.chave(i), (case i when 1 then 'contratante' else 'profissional' end)::public.perfil_conta,
       'Teste '||i, '+556199430000'||i, 'p'||i||'@example.test', '1990-01-01', '2026-09-22', now()
from generate_series(1,2) i;

insert into public.profissional(id,usuario_id,ponto_base)
values(pg_temp.chave(3),pg_temp.chave(2),'POINT(-47 -15)');
insert into public.estabelecimento(id,nome,documento,tipo,endereco,ponto)
values(pg_temp.chave(4),'Casa teste','TESTE943000000','outro','Local','POINT(-47 -15)');
insert into public.membro_estabelecimento(usuario_id,estabelecimento_id,papel)
values(pg_temp.chave(1),pg_temp.chave(4),'operador');

insert into public.vaga(id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos,posicoes,inclui_refeicao,inclui_transporte,exige_material_proprio,
  responsavel_local,modo,chave_cliente,publicado_por)
select pg_temp.chave(10+i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i * interval '2 days'), now() + (i * interval '2 days') + interval '1 day', 'Teste', 'POINT(-47 -15)',
  13000,1,false,false,false,'Teste','urgencia',pg_temp.chave(10+i),pg_temp.chave(1)
from generate_series(1,2) i;
insert into public.posicao(id,vaga_id,inicio_em,fim_em)
select pg_temp.chave(20+i),id,inicio_em,fim_em from generate_series(1,2) i
join public.vaga on id=pg_temp.chave(10+i);

create function pg_temp.cotar(i int) returns void language sql as $$
  insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
  values(pg_temp.chave(30+i),pg_temp.chave(20+i),pg_temp.chave(1),pg_temp.chave(3))
$$;
create function pg_temp.cobrar(i int, externo text default null) returns void language sql as $$
  insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,provedor_cobranca_id,pix_expira_em)
  values(pg_temp.chave(30+i),'teste','emissora','recebedora',externo,privado.agora()+interval '10 minutes')
$$;
-- Fim dos dados sintéticos.

select throws_ok('select pg_temp.cotar(1)','PGRST',null,'sem configuração, falha fechado');
insert into privado.pagamento_configuracao(taxa_bps,pagador_taxa) values(375,'casa');
select throws_ok('select pg_temp.cotar(1)','PGRST',null,'desligado por padrão');
select throws_ok($$insert into privado.pagamento_configuracao(id,taxa_bps,pagador_taxa) values(false,0,'casa')$$,
  '23514',null,'uma só configuração');
select throws_ok('update privado.pagamento_configuracao set taxa_bps=-1','23514',null,'taxa negativa');
update privado.pagamento_configuracao set ativo=true;
update public.usuario set demonstracao=true where id=pg_temp.chave(1);
select throws_ok('select pg_temp.cotar(1)','PGRST',null,'Casa demo não cota');
update public.usuario set demonstracao=false where id=pg_temp.chave(1);
update public.usuario set demonstracao=true where id=pg_temp.chave(2);
select throws_ok('select pg_temp.cotar(1)','PGRST',null,'profissional demo não cota');
update public.usuario set demonstracao=false where id=pg_temp.chave(2);
select throws_ok($$insert into privado.pagamento_cotacao(posicao_id,contratante_id,favorecido_profissional_id)
  values(pg_temp.chave(21),null,pg_temp.chave(3))$$,'PGRST',null,'Casa ausente');
select throws_ok($$insert into privado.pagamento_cotacao(posicao_id,contratante_id,favorecido_profissional_id)
  values(pg_temp.chave(21),pg_temp.chave(1),pg_temp.chave(999))$$,'P0002',null,'profissional inexistente');
select pg_temp.cotar(1);
update privado.pagamento_configuracao set taxa_bps=200,pagador_taxa='profissional';
select pg_temp.cotar(2);
select results_eq(
  'select taxa_bps,pagador_taxa,taxa_centavos,valor_total_centavos,repasse_centavos from privado.pagamento_cotacao order by id',
  $$values (375,'casa'::text,488::bigint,13488::bigint,13000::bigint),(200,'profissional',260,13000,12740)$$,
  'cotação guarda a regra de cada instante, inclusive arredondamento');
select throws_ok('update privado.pagamento_cotacao set taxa_centavos=0','23514',null,'cotação imutável');
select throws_ok('delete from privado.pagamento_cotacao','23514',null,'cotação permanente');

update public.usuario set demonstracao=true where id=pg_temp.chave(2);
select throws_ok('select pg_temp.cobrar(1)','PGRST',null,'revalida profissional');
update public.usuario set demonstracao=false where id=pg_temp.chave(2);
update public.usuario set estado='suspensa' where id=pg_temp.chave(1);
select throws_ok('select pg_temp.cobrar(1)','PGRST',null,'Casa suspensa sem auth.uid()');
update public.usuario set estado='ativa',demonstracao=true where id=pg_temp.chave(1);
select throws_ok('select pg_temp.cobrar(1)','PGRST',null,'revalida Casa');
update public.usuario set demonstracao=false where id=pg_temp.chave(1);
select throws_ok($$select pg_temp.cobrar(1,'')$$,'23514',null,'identificador externo não vazio');
select pg_temp.cobrar(1,'id-1');
select throws_ok('select pg_temp.cobrar(1)','23505',null,'uma cobrança ativa por posição');
select throws_ok('update privado.pagamento_cobranca set numero_fatura_provedor=null, conta_emissora_id=null',
  '23514',null,'emissora não muda');
select throws_ok($$update privado.pagamento_cobranca set cobranca_estado='estornada'$$,'23514',null,'salto inválido');
select set_config('frila.confirmando_cobranca_id', (select id::text from privado.pagamento_cobranca where posicao_id=pg_temp.chave(21)), true);
update public.posicao set estado='confirmada', profissional_id=pg_temp.chave(3), confirmado_em=privado.agora() where id=pg_temp.chave(21);
insert into public.turno(id, posicao_id, valor_acordado_centavos) values (pg_temp.chave(71), pg_temp.chave(21), 13000);
update privado.pagamento_cobranca set cobranca_estado='recebida', turno_id=pg_temp.chave(71), numero_fatura_provedor='fatura-1';
select set_config('frila.confirmando_cobranca_id', '', true);
select throws_ok($$select pg_temp.cobrar(2,'id-1')$$,'23505',null,'identidade externa única');
select is((select count(*) from privado.pagamento_evento),2::bigint,'emissão e recebimento');
select throws_ok('delete from privado.pagamento_evento','23514',null,'não apaga eventos');
select throws_ok($$update privado.pagamento_evento set estado_novo='x'$$,'23514',null,'não reescreve eventos');

create function pg_temp.estornar(valor bigint) returns void language sql as $$
  insert into privado.pagamento_intencao_estorno(cobranca_id,valor_centavos)
  select id,valor from privado.pagamento_cobranca where posicao_id=pg_temp.chave(21)
$$;
select throws_ok('select pg_temp.estornar(13489)','23514',null,'não supera o total');
select pg_temp.estornar(13000);
select throws_ok('select pg_temp.estornar(100)','23505',null,'intenção registrada já ocupa a cobrança');
update privado.pagamento_intencao_estorno set estado='desconhecida';
select throws_ok('select pg_temp.estornar(100)','23505',null,'resultado desconhecido bloqueia nova tentativa');
update privado.pagamento_intencao_estorno set estado='pendente_autorizacao';
select throws_ok('select pg_temp.estornar(100)','23505',null,'pendente ainda não é conclusão');
select is((select count(*) from privado.pagamento_evento where intencao_id is not null),3::bigint,'trilha da intenção');
update privado.pagamento_intencao_estorno set estado='concluida';
select throws_ok($$update privado.pagamento_intencao_estorno set estado='registrada'$$,'23514',null,'sem reabrir');
select throws_ok('delete from privado.pagamento_intencao_estorno','23514',null,'preserva intenção');
select is((select count(*) from pg_class c where relnamespace='privado'::regnamespace
  and relname in ('pagamento_configuracao','pagamento_cotacao','pagamento_cobranca','pagamento_intencao_estorno','pagamento_evento')
  and relrowsecurity and not exists (select from unnest(array['anon','authenticated','service_role']) r
    where has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE'))),5::bigint,'RLS e sem acesso direto');
select throws_ok('select pg_temp.estornar(489)','23514',null,'soma não ultrapassa o total');
select lives_ok('select pg_temp.estornar(488)','nova intenção só até o saldo restante');
-- Pix antigo chega após reemissão. O substituto continua ocupando a posição.
-- Antes, prova que cobrança `recebida` (posição 21) bloqueia nova cobrança do mesmo profissional no mesmo horário.
insert into public.vaga(id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos,posicoes,inclui_refeicao,inclui_transporte,exige_material_proprio,
  responsavel_local,modo,chave_cliente,publicado_por)
select pg_temp.chave(13), estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, pg_temp.chave(13), publicado_por
from public.vaga where id = pg_temp.chave(11);
insert into public.posicao(id,vaga_id,inicio_em,fim_em)
select pg_temp.chave(23), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(13);
select pg_temp.cotar(3);
select throws_ok($$select pg_temp.cobrar(3,'conflito-horario')$$,'23P01',null,
  'cobrança recebida bloqueia nova cobrança do mesmo profissional no mesmo horário');

select throws_ok($$insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_recebedora_id,pix_expira_em,revisao_tardia)
  values(pg_temp.chave(32),'teste','recebedora',privado.agora()+interval '10 minutes',true)$$,
  '23514',null,'4. não se pode criar uma reserva fora do índice');
select pg_temp.cobrar(2,'antiga');
select throws_ok($$insert into privado.pagamento_intencao_estorno(cobranca_id,valor_centavos)
  select id,100 from privado.pagamento_cobranca where provedor_cobranca_id='antiga'$$,
  '23514',null,'2. Pix aguardando continua inelegível');
update privado.pagamento_cobranca set cobranca_estado='expirada' where provedor_cobranca_id='antiga';
select pg_temp.cobrar(2,'nova');
select lives_ok($$update privado.pagamento_cobranca set cobranca_estado='revisao_manual'
  where provedor_cobranca_id='antiga'$$,'4. concilia Pix tardio mesmo com cobrança nova ativa');
select is((select cobranca_estado from privado.pagamento_cobranca where provedor_cobranca_id='antiga'),
  'revisao_manual','4. tardia permanece identificável na revisão');
select is((select cobranca_estado from privado.pagamento_cobranca where provedor_cobranca_id='nova'),
  'aguardando_pix','4. a cobrança nova continua ativa');
select is((select estado::text from public.posicao where id=pg_temp.chave(22)),
  'aberta','4. sem confirmar o turno');
select throws_ok('select pg_temp.cobrar(2)','23505',null,'4. a posição continua protegida');

-- A nova também vence e recebe um Pix atrasado, agora sem substituta.
update privado.pagamento_cobranca set cobranca_estado='expirada' where provedor_cobranca_id='nova';
update privado.pagamento_cobranca set cobranca_estado='revisao_manual' where provedor_cobranca_id='nova';
select lives_ok($$insert into privado.pagamento_intencao_estorno(cobranca_id,valor_centavos)
  select id,100 from privado.pagamento_cobranca where provedor_cobranca_id='nova'$$,
  '2. admite intenção de estorno do Pix tardio em revisão');

-- Uma revisão que nunca expirou continua ocupando a posição.
select pg_temp.cobrar(2,'comum');
update privado.pagamento_cobranca set cobranca_estado='revisao_manual' where provedor_cobranca_id='comum';
select throws_ok('select pg_temp.cobrar(2)','23505',null,'4. revisão comum não libera reemissão');

-- A barreira continua valendo na emissão, mas não impede a devolução.
update privado.pagamento_intencao_estorno set estado='recusada' where estado='registrada';
update privado.pagamento_configuracao set ativo=false;
select lives_ok('select pg_temp.estornar(100)','1. desligar novas cobranças preserva devolução');
select throws_ok('select pg_temp.cobrar(2)','PGRST',null,'1. pagamento desligado continua impedindo emissão');
update privado.pagamento_intencao_estorno set estado='recusada' where estado='registrada';
update privado.pagamento_configuracao set ativo=true;
update public.usuario set estado='suspensa' where id=pg_temp.chave(1);
select lives_ok('select pg_temp.estornar(100)','1. Casa suspensa não impede devolução');
select throws_ok('select pg_temp.cobrar(2)','PGRST',null,'1. Casa suspensa não pode emitir');
update privado.pagamento_intencao_estorno set estado='recusada' where estado='registrada';
update public.usuario set estado='ativa' where id=pg_temp.chave(1);
update public.usuario set estado='anonimizada', anonimizado_em=now(), telefone=null, email=null
  where id=pg_temp.chave(2);
select lives_ok('select pg_temp.estornar(100)','1. profissional excluído não impede devolução');
select throws_ok('select pg_temp.cobrar(2)','PGRST',null,'1. profissional excluído não pode receber nova cobrança');

set local role anon;
select throws_ok('select * from privado.pagamento_cobranca','42501',null,'anônimo sem acesso');
reset role;
set local role authenticated;
select throws_ok('delete from privado.pagamento_evento','42501',null,'autenticado sem escrita');
reset role;
select * from finish();
rollback;
