-- 954_checkin_por_codigo_no_android.sql
--
-- O app Android recebe a chave do código de chegada a partir da 1.2.0 (20261224140000). O teste não liga nada: o estado
-- de partida é o que a migração deixou.
begin;
select plan(9);

create function pg_temp.chave(p text, v text) returns text language sql as
  $$ select public.configuracao_do_app(p, v) #>> '{recursos,checkin_por_codigo}' $$;

select ok(privado.recurso_ligado('checkin_por_codigo'), 'a chave global está ligada: o servidor exige o código em qualquer aparelho');
select is((select versao_minima from privado.recurso_versao_minima where recurso = 'checkin_por_codigo' and plataforma = 'android'), '1.2.0', 'versão mínima do Android: 1.2.0');
select is(pg_temp.chave('android', '1.2.0'), 'true', 'Android 1.2.0: o campo do código aparece');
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
