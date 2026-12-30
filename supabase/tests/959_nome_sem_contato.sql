-- 959_nome_sem_contato.sql
--
-- O nome em criar_conta não leva contato nem chave Pix (contrato 0.2.134), e nome legítimo continua passando.
-- Só dados sintéticos.
begin;
select plan(8);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95900000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create temp table nomes (n int primary key, nome text, vale boolean);
insert into nomes (n, nome, vale)
select row_number() over (), nome, vale
  from (select unnest(array['Jó', 'Li', 'Maria da Conceição', 'João 2', 'José Silva 3º', 'D''Ávila Souza', 'Ana-Clara Sá', 'J. P. Souza', 'Dr. Me Silva',
                            'Ana Ponto Lima', 'Sete Dois Um', 'Zé do Pix', 'Maria Co', 'Bruno 1990', 'Ângela Três Corações', 'Maria.Clara Lima']) as nome, true as vale
        union all
        select unnest(array['Maria 61 99999-0000', 'Maria 61999990000', 'Zé zap 99999-0000', 'maria@exemplo.test', 'Maria @mariagarcom', 'Maria arroba exemplo ponto com',
                            'www.exemplo.com', 'Maria exemplo.com.br', 'Maria wa.me/5561', 'Pix 123e4567-e89b-12d3-a456-426614174000',
                            'Maria seis um nove nove nove nove nove zero zero zero', 'Maria 111.444.777-35']), false) x;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c959-' || n || '@frila.test', now(), now(), false, false from nomes;

create function pg_temp.criar(conta int, nome text) returns jsonb language plpgsql as $$
declare r jsonb; msg text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    r := public.criar_conta('profissional', nome, nascimento => '1990-01-01', termos_versao => '2026-11-13');
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text;
    r := msg::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
create temp table respostas as select n, nome, vale, pg_temp.criar(n, nome) as r from nomes order by n;

select is((select string_agg(nome, ' | ' order by n) from respostas where vale and r ? 'code'), null, 'nenhum nome legítimo é recusado');
select is((select count(*)::int from public.usuario u join nomes n on u.id = pg_temp.id(n.n) where n.vale and u.nome = n.nome), 16, 'e os 16 são gravados como vieram');
select is((select string_agg(nome, ' | ' order by n) from respostas where not vale and not (r ? 'code')), null, 'nenhum nome com telefone, e-mail, link, rede social ou Pix passa');
select is((select array_agg(distinct (r - 'message' - 'hint')::text) from respostas where not vale), array['{"code": "campo_invalido", "details": "nome"}'], 'a recusa é a que os apps já tratam: campo_invalido, nome');
select is((select count(*)::int from public.usuario u join nomes n on u.id = pg_temp.id(n.n) where not n.vale), 0, 'e nenhuma conta nasce');
select is(pg_temp.criar(20, '') - 'message' - 'hint', '{"code": "campo_obrigatorio", "details": "nome"}'::jsonb, 'nome vazio continua sendo campo obrigatório');
select is(pg_temp.criar(20, 'Maria Sintética')->>'nome', 'Maria Sintética', 'a mesma conta corrige o nome e entra');
-- Quem já tem conta não é reconferido.
update public.usuario set nome = 'Maria 61999990000' where id = pg_temp.id(1);
select ok(not (pg_temp.criar(1, 'Maria 61999990000') ? 'code'), 'repetir criar_conta de quem já existe devolve a conta, sem recusa');

select * from finish();
rollback;
