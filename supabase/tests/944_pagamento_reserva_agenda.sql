begin;
select plan(21);
insert into privado.ambiente(id,eh_teste) values(true,true) on conflict(id) do update set eh_teste=true;
-- Dados sintéticos compartilhados com a prova em várias conexões.
create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('94400000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid
$$;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.chave(i), (case i when 1 then 'contratante' else 'profissional' end)::public.perfil_conta,
       'Teste '||i, '+556199440000'||i, 'p'||i||'@example.test', '1990-01-01', '2026-09-22', now()
from generate_series(1,2) i;

insert into public.profissional(id,usuario_id,ponto_base)
values(pg_temp.chave(3),pg_temp.chave(2),'POINT(-47 -15)');
insert into public.usuario(id,perfil,nome,telefone,email,nascimento,termos_versao,termos_aceite_em)
values(pg_temp.chave(5),'profissional','Teste B','+5561994400005','p5@example.test','1990-01-01','2026-09-22',now());
insert into public.profissional(id,usuario_id,ponto_base)
values(pg_temp.chave(6),pg_temp.chave(5),'POINT(-47 -15)');
insert into public.estabelecimento(id,nome,documento,tipo,endereco,ponto)
values(pg_temp.chave(4),'Casa teste','TESTE944000000','outro','Local','POINT(-47 -15)');
insert into public.membro_estabelecimento(usuario_id,estabelecimento_id,papel)
values(pg_temp.chave(1),pg_temp.chave(4),'operador');

insert into public.vaga(id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos,posicoes,inclui_refeicao,inclui_transporte,exige_material_proprio,
  responsavel_local,modo,chave_cliente,publicado_por)
select pg_temp.chave(10+i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now()+interval '1 day', now()+interval '2 days', 'Teste', 'POINT(-47 -15)',
  13000,1,false,false,false,'Teste','urgencia',pg_temp.chave(10+i),pg_temp.chave(1)
from generate_series(1,2) i;
insert into public.posicao(id,vaga_id,inicio_em,fim_em)
select pg_temp.chave(20+i),id,inicio_em,fim_em from generate_series(1,2) i
join public.vaga on id=pg_temp.chave(10+i);

create function pg_temp.cotar(i int) returns void language sql as $$
  insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
  values(pg_temp.chave(30+i),pg_temp.chave(20+i),pg_temp.chave(1),pg_temp.chave(3))
$$;
create function pg_temp.cobrar(i int, externo text default null, para_b boolean default false) returns void language sql as $$
  insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,provedor_cobranca_id,pix_expira_em)
  values(pg_temp.chave((case when para_b then 40 else 30 end)+i),'teste','emissora','recebedora',externo,privado.agora()+interval '10 minutes')
$$;
create function pg_temp.cotar_b(i int) returns void language sql as $$
  insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
  values(pg_temp.chave(40+i),pg_temp.chave(20+i),pg_temp.chave(1),pg_temp.chave(6))
$$;
-- Fim dos dados sintéticos.

insert into privado.pagamento_configuracao(ativo,taxa_bps,pagador_taxa,tolerancia_reserva_segundos,prazo_extra_reserva_segundos)
values(true,350,'casa',0,60);
select pg_temp.cotar(1);
select pg_temp.cotar(2);
create function pg_temp.reservar_sobre_confirmada() returns void language plpgsql as $$
begin
  update public.posicao set estado='confirmada', profissional_id=pg_temp.chave(3),
    confirmado_em=now() where id=pg_temp.chave(22);
  perform pg_temp.cobrar(1);
end $$;
select throws_ok('select pg_temp.reservar_sobre_confirmada()','23P01',null,'posição confirmada impede reserva');
select pg_temp.cobrar(1);
select ok(exists(select from pg_locks where pid=pg_backend_pid() and locktype='advisory'
  and classid=hashtext('frila_agenda_prof')::oid and objid=hashtext(pg_temp.chave(3)::text)::oid
  and objsubid=2 and granted),'trava a agenda do favorecido');
select throws_ok('select pg_temp.cobrar(2)','23P01',null,'GiST recusa reservas sobrepostas');
select throws_ok($$update public.posicao set estado='confirmada',profissional_id=pg_temp.chave(3),
  confirmado_em=now() where id=pg_temp.chave(22)$$,'23P01',null,'reserva impede outra confirmação');
select set_config('frila.agora',(select pix_expira_em::text from privado.pagamento_cobranca where posicao_id=pg_temp.chave(21)),true);
select lives_ok('select pg_temp.cobrar(2)','no vencimento exato pode reservar outra vaga');
select is((select cobranca_estado from privado.pagamento_cobranca where posicao_id=pg_temp.chave(21)),
  'expirada','a reserva antiga expirou sob a trava');
select is((select count(*) from privado.pagamento_evento where estado_novo='expirada'),1::bigint,'uma transição de expiração');
update public.posicao set estado='cancelada' where id=pg_temp.chave(22);
select is((select cobranca_estado from privado.pagamento_cobranca where posicao_id=pg_temp.chave(22)),
  'revisao_manual','cancelamento retira reserva sem presumir resposta do provedor');
select pg_temp.cobrar(1);
update public.usuario set demonstracao=true where id=pg_temp.chave(2);
select is((select count(*) from privado.pagamento_cobranca where cobranca_estado='aguardando_pix'),0::bigint,
  'troca de conta retira a reserva');
select throws_ok($$insert into privado.pagamento_intencao_estorno(cobranca_id,valor_centavos)
  select id,100 from privado.pagamento_cobranca where posicao_id=pg_temp.chave(21) and cobranca_estado='revisao_manual'$$,
  '23514',null,'reserva não paga de conta marcada como demonstração em revisao_manual recusa intenção de estorno');
select is((select count(*) from privado.pagamento_intencao_estorno),0::bigint,'sem estorno automático');
select ok(not has_function_privilege('authenticated','privado.travar_agenda_pagamento(uuid)','execute'),
  'sem acesso direto à trava');
select ok(not has_function_privilege('anon','privado.travar_agenda_pagamento(uuid)','execute'),
  'anônimo sem acesso à trava');
select ok(not exists(select from pg_proc where pronamespace='privado'::regnamespace
  and proname in ('travar_agenda_pagamento','reservar_agenda_pagamento','conferir_agenda_posicao','retirar_reserva_pagamento')
  and prosrc ~* 'from public[.]profissional[^;]*for update'),'nenhuma trava exclusiva no perfil');
select is((select count(*) from privado.pagamento_evento where estado_novo='revisao_manual'),2::bigint,
  'cancelamento e mudança de conta deixam trilha');
-- Mesma posição, outro profissional. A transição anterior para revisão
-- continua protegendo aquela posição. Usar uma posição nova para a troca.
update public.usuario set demonstracao=false where id=pg_temp.chave(2);
insert into public.posicao(id,vaga_id,inicio_em,fim_em)
select pg_temp.chave(23),id,inicio_em,fim_em from public.vaga where id=pg_temp.chave(11);
select pg_temp.cotar(3);
select pg_temp.cotar_b(3);
select pg_temp.cobrar(3,'pix-a');
select throws_ok('select pg_temp.cobrar(3,null,true)','23505',null,'3. B não toma a reserva de A antes do vencimento');
select set_config('frila.agora',(select reserva_limite_em::text from privado.pagamento_cobranca
  where provedor_cobranca_id='pix-a'),true);
select lives_ok('select pg_temp.cobrar(3,null,true)','3. B ocupa a posição de A no vencimento');
select is((select cobranca_estado from privado.pagamento_cobranca where provedor_cobranca_id='pix-a'),
  'expirada','3. expira a reserva do outro profissional');
select is((select favorecido_profissional_id from privado.pagamento_cobranca
  where posicao_id=pg_temp.chave(23) and cobranca_estado='aguardando_pix'),pg_temp.chave(6),'3. só B ocupa a posição');
-- Suspensão real da conta (estado='suspensa') retira reserva não paga para revisao_manual sem liberar estorno.
insert into public.posicao(id,vaga_id,inicio_em,fim_em)
select pg_temp.chave(24),id,inicio_em,fim_em from public.vaga where id=pg_temp.chave(12);
select pg_temp.cotar(4);
select pg_temp.cobrar(4,'pix-susp');
update public.usuario set estado='suspensa' where id=pg_temp.chave(2);
select is((select cobranca_estado from privado.pagamento_cobranca where provedor_cobranca_id='pix-susp'),
  'revisao_manual','suspensão real da conta retira reserva não paga para revisao_manual');
select throws_ok($$insert into privado.pagamento_intencao_estorno(cobranca_id,valor_centavos)
  select id,100 from privado.pagamento_cobranca where provedor_cobranca_id='pix-susp'$$,
  '23514',null,'reserva não paga de conta suspensa em revisao_manual recusa intenção de estorno');
select * from finish();
rollback;
