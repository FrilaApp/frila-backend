-- 817_recursos_do_app.sql
--
-- ConfiguracaoDoApp.recursos (contrato 0.2.54/0.2.60): cada interruptor do servidor chega ao app
-- lido da chave real, e desligado responde false. Achado do Prisma em 08/11/2026: antes só
-- `foto_de_perfil` chegava, e só quando ligada.

begin;
-- 20261113220000 liga foto, chamada direta e perfil rico para todos; este teste parte das chaves
-- desligadas, como nasceram, e liga o que precisar.
update privado.recurso set ligado = false where chave in ('chamada_direta', 'perfil_rico');
update privado.configuracao_app set foto_de_perfil = false;
delete from privado.recurso_versao_minima where recurso in ('foto_de_perfil', 'chamada_direta', 'perfil_rico');
select plan(14);

-- Este arquivo mede as outras três chaves. O check-in por código nasce ligado desde 20261112230000 (vale
-- para todos; a prova é o 852 e o 819), então aqui se desliga para ele ficar false como nas asserções.
update privado.recurso set ligado = false where chave = 'checkin_por_codigo';

-- Desde 0.2.65 (20261108150000), um recurso só liga com a chave e um mínimo por plataforma, para
-- a versao_app que o app manda. Este arquivo mede as chaves com o mínimo alcançado (1.2.0 nas
-- duas plataformas); sem versão, malformada ou sem mínimo é o 819.
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima)
select r, p::public.plataforma, '1.2.0'
  from unnest(array['foto_de_perfil', 'chamada_direta', 'perfil_rico']) r, unnest(array['ios', 'android']) p;

create function pg_temp.recursos() returns jsonb language sql as $$
  select public.configuracao_do_app('ios', '1.2.0')->'recursos' $$;

-- 1. A chave nova existe e nasce desligada.
select is((select ligado from privado.recurso where chave = 'perfil_rico'), false, 'perfil_rico nasce desligada');
select is((select ligado from privado.recurso where chave = 'chamada_direta'), false, 'chamada_direta segue desligada');

-- 2. Tudo desligado: os quatro chegam, e chegam false.
update privado.configuracao_app set foto_de_perfil = false;
select is(pg_temp.recursos(), '{"foto_de_perfil": false, "chamada_direta": false, "perfil_rico": false, "checkin_por_codigo": false, "busca_profissionais": false, "documento_profissional_obrigatorio": false}'::jsonb,
  'tudo desligado: os cinco vêm false (checkin_por_codigo desde a 0.2.68, busca_profissionais desde a 0.2.88)');

-- 3. Cada chave, sozinha, chega ao app; as outras continuam false.
update privado.recurso set ligado = true where chave = 'perfil_rico';
select is(pg_temp.recursos()->>'perfil_rico', 'true', 'perfil_rico ligado chega ao app');
select is(pg_temp.recursos()->>'chamada_direta', 'false', 'com perfil_rico ligado, chamada_direta continua false');
select is(pg_temp.recursos()->>'foto_de_perfil', 'false', 'com perfil_rico ligado, foto_de_perfil continua false');
update privado.recurso set ligado = false where chave = 'perfil_rico';

update privado.recurso set ligado = true where chave = 'chamada_direta';
select is(pg_temp.recursos()->>'chamada_direta', 'true', 'chamada_direta ligada chega ao app');
select is(pg_temp.recursos()->>'perfil_rico', 'false', 'com chamada_direta ligada, perfil_rico continua false');
update privado.recurso set ligado = false where chave = 'chamada_direta';

insert into privado.configuracao_app (plataforma, versao_minima, versao_recomendada, url_da_loja)
values ('android', '0.1.0', '0.1.0', 'https://play.google.com/store/apps/details?id=br.com.frila')
on conflict (plataforma) do nothing;
update privado.configuracao_app set foto_de_perfil = true where plataforma = 'ios';
select is(pg_temp.recursos()->>'foto_de_perfil', 'true', 'foto_de_perfil ligada no iOS chega ao app iOS');
select is(public.configuracao_do_app('android', '1.2.0')#>>'{recursos,foto_de_perfil}', 'false',
  'foto_de_perfil segue por plataforma: o Android continua false');
update privado.configuracao_app set foto_de_perfil = false;

-- 4. Desligar de novo volta a false (nada fica em cache).
update privado.recurso set ligado = true where chave in ('perfil_rico', 'chamada_direta');
update privado.recurso set ligado = false where chave in ('perfil_rico', 'chamada_direta');
select is(pg_temp.recursos(), '{"foto_de_perfil": false, "chamada_direta": false, "perfil_rico": false, "checkin_por_codigo": false, "busca_profissionais": false, "documento_profissional_obrigatorio": false}'::jsonb,
  'religar e desligar volta a false');

-- 5. Sem a linha da chave, o app recebe false, e não erro.
delete from privado.recurso where chave = 'perfil_rico';
select is(pg_temp.recursos()->>'perfil_rico', 'false', 'chave ausente no banco: false');

-- 6. A leitura continua aberta ao app antes do login e a tabela continua fechada.
select ok(has_function_privilege('anon', 'public.configuracao_do_app(text, text)', 'EXECUTE'), 'anon lê a configuração do app');
select ok(not has_table_privilege('authenticated', 'privado.recurso', 'SELECT,UPDATE'), 'privado.recurso fechada ao cliente');

select * from finish();
rollback;
