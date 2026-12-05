begin;
select plan(39);
insert into privado.ambiente (id, eh_teste) values (true, true)
  on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2026-12-03T12:00:00Z', true);

-- Amostra regional dos DDDs; a lista completa está na função e citada na migração.
select ok(privado.telefone_brasileiro_valido('+55' || ddd || '987654321'), 'DDD oficial ' || ddd)
from (values ('11'), ('21'), ('24'), ('28'), ('38'), ('49'), ('55'), ('69'), ('79'), ('89'), ('99')) as d(ddd);
select ok(not privado.telefone_brasileiro_valido(t), 'telefone recusado ' || coalesce(t, 'NULL'))
from (values ('+5520987654321'), ('+5523987654321'), ('+5552987654321'),
             ('+5511887654321'), ('+551161234567'), ('+5511999999999'), ('+551133333333'),
             (null)) as n(t);
select ok(privado.telefone_cadastro_valido('+351912345678'), 'aceita +351 sem impor regra brasileira');
select ok(privado.telefone_cadastro_valido('+14155550100'), 'aceita +1 sem impor regra brasileira');
select ok(not privado.telefone_cadastro_valido('+11111111111'), 'recusa E.164 estrangeiro todo repetido');
select ok(privado.telefone_brasileiro_valido('+555533334444'), 'preserva fixo com DDD 55');

insert into auth.users (id, email, email_confirmed_at)
values ('f9280000-0000-4000-8000-000000000001', 'cadastro928@frila.test', now());
select set_config('request.jwt.claims', '{"sub":"f9280000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;

select throws_ok($$select public.criar_conta('profissional','Teste','+5511987654321','1000-01-01','2026-11-16')$$,
 'PGRST', '{"code" : "campo_invalido", "message" : "campo_invalido", "details" : "nascimento", "hint" : null}', 'recusa ano 1000');
select throws_ok($$select public.criar_conta('contratante','Teste','+5511987654321','1925-12-03','2026-11-16')$$,
 'PGRST', '{"code" : "campo_invalido", "message" : "campo_invalido", "details" : "nascimento", "hint" : null}', 'recusa exatamente 101 anos também no contratante');
select throws_ok($$select public.criar_conta('profissional','Teste','+5511987654321','2026-12-04','2026-11-16')$$,
 'PGRST', '{"code" : "campo_invalido", "message" : "campo_invalido", "details" : "nascimento", "hint" : null}', 'recusa futuro');
select throws_ok($$select public.criar_conta('profissional','Teste','+5511987654321','infinity','2026-11-16')$$,
 'PGRST', '{"code" : "campo_invalido", "message" : "campo_invalido", "details" : "nascimento", "hint" : null}', 'recusa infinity');
select throws_ok($$select public.criar_conta('profissional','Teste','+5511987654321','-infinity','2026-11-16')$$,
 'PGRST', '{"code" : "campo_invalido", "message" : "campo_invalido", "details" : "nascimento", "hint" : null}', 'recusa menos infinity');
select throws_ok($$select public.criar_conta('profissional','Teste','+5511987654321','1995-02-30','2026-11-16')$$,
 '22008', null, 'tipo date recusa data inexistente antes da RPC');
select throws_ok($$select public.criar_conta('profissional','Teste','+5511987654321','2008-12-04','2026-11-16')$$,
 'PGRST', '{"code" : "menor_de_idade", "message" : "menor_de_idade", "details" : null, "hint" : null}', 'preserva recusa de menor');
select throws_ok($$select public.criar_conta('profissional','Teste','+5520987654321','1990-01-01','2026-11-16')$$,
 'PGRST', '{"code" : "campo_invalido", "message" : "campo_invalido", "details" : "telefone", "hint" : null}', 'recusa DDD inexistente na RPC');
select throws_ok($$select public.criar_conta('contratante','Teste','+5511999999999','1990-01-01','2026-11-16')$$,
 'PGRST', '{"code" : "campo_invalido", "message" : "campo_invalido", "details" : "telefone", "hint" : null}', 'recusa assinante repetido no contratante');
select is(public.criar_conta('contratante','Teste','+555533334444','1925-12-04','2026-11-16')->>'telefone', '+555533334444', 'aceita 100 anos completos e fixo');
reset role;
-- Simula conta antiga que não atenderia à regra nova; reenvio continua idempotente.
update public.usuario set nascimento = '1000-01-01', telefone = '+5520999999999'
where id = 'f9280000-0000-4000-8000-000000000001';
set local role authenticated;
select is(public.criar_conta('contratante','Teste','+5520999999999','1000-01-01','2026-11-16')->>'id',
 'f9280000-0000-4000-8000-000000000001', 'conta existente não é invalidada');
reset role;
-- Outro usuário testa os aniversários de 18 e 100, em transações aninhadas sem gravar contas extras.
create function pg_temp.aceita(data date, telefone text default '+5511987654321') returns boolean language plpgsql as $$
begin
  delete from public.usuario where id = 'f9280000-0000-4000-8000-000000000001';
  perform public.criar_conta('profissional','Teste',telefone,data,'2026-11-16');
  return true;
end $$;
select ok(pg_temp.aceita('1990-01-01', '+351912345678'), 'RPC aceita estrangeiro');
select ok(pg_temp.aceita('2008-12-03'), 'aceita aniversário de 18');
select ok(pg_temp.aceita('1926-12-03'), 'aceita aniversário de 100');
select set_config('frila.agora', '2025-02-28T12:00:00Z', true);
select ok(pg_temp.aceita('1924-02-29'), '29/02 ainda tem 100 em 28/02');
select set_config('frila.agora', '2025-03-01T12:00:00Z', true);
select throws_ok($$select pg_temp.aceita('1924-02-29')$$,
 'PGRST', '{"code" : "campo_invalido", "message" : "campo_invalido", "details" : "nascimento", "hint" : null}', '29/02 completa 101 em 01/03');
select * from finish();
rollback;
