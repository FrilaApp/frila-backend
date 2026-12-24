-- 954_checkin_por_codigo_no_android.sql
--
-- O app Android só recebe a chave do código de chegada quando alguém a liga à mão, com a versão da loja (20261224244000). O estado de
-- partida é o que as migrações deixam: desligada. Depois o teste liga, como se fará em cada servidor.
begin;
select plan(10);

create function pg_temp.chave(p text, v text) returns text language sql as
  $$ select public.configuracao_do_app(p, v) #>> '{recursos,checkin_por_codigo}' $$;

select ok(privado.recurso_ligado('checkin_por_codigo'), 'a chave global está ligada: o servidor exige o código em qualquer aparelho');
select is((select count(*)::int from privado.recurso_versao_minima where recurso = 'checkin_por_codigo' and plataforma = 'android'), 0, 'as migrações deixam o Android sem a linha');
select is(pg_temp.chave('android', '1.2.0') || pg_temp.chave('android', '9.0.0'), 'falsefalse', 'e nenhuma versão do Android recebe a chave');
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('checkin_por_codigo', 'android', '1.2.0');
select is(pg_temp.chave('android', '1.2.0'), 'true', 'ligada a partir da 1.2.0, o campo do código aparece');
select is(pg_temp.chave('android', '1.3.0'), 'true', 'e nas versões seguintes');
select is(pg_temp.chave('android', '1.1.9'), 'false', 'Android anterior, sem as telas: não');
select is(pg_temp.chave('android', null), 'false', 'nem o app que não diz a versão');
select is(pg_temp.chave('ios', '1.2.0'), 'true', 'o iPhone continua como estava');
select is(public.configuracao_do_app('android', '1.2.0') #>> '{recursos,foto_de_perfil}', 'false', 'a foto de perfil no Android continua desligada');
-- A mesma chave global desligada recua o Android também.
update privado.recurso set ligado = false where chave = 'checkin_por_codigo';
select is(pg_temp.chave('android', '1.2.0'), 'false', 'com a chave global desligada, o Android também recua');

select * from finish();
rollback;
