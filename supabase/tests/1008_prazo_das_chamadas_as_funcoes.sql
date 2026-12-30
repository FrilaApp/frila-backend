-- 1008_prazo_das_chamadas_as_funcoes.sql
--
-- O prazo das chamadas do banco às funções (20261225260000). Ele é o teto do atraso do lote seguinte do pg_net: subir mais pede
-- medir de novo. A moderar-midia recebe o prazo de quem a chama.
begin;
select plan(2);

create temp view chamadas as
  select p.proname::text as funcao, p.prosrc
    from pg_proc p
   where p.pronamespace in ('public'::regnamespace, 'privado'::regnamespace) and p.prosrc ~ 'net\.http_post';

select is(
  (select string_agg(c.funcao || '=' || m[1], ', ' order by c.funcao collate "C")
     from chamadas c cross join lateral regexp_matches(c.prosrc, 'timeout_milliseconds\s*=>\s*(\w+)', 'g') m),
  'chamar_moderar_midia=p_limite_ms, conferir_toque=10000, disparar_despacho=10000, disparar_email=10000, disparar_expurgo_midias=10000, '
  || 'disparar_limpeza_contas_orfas=10000, disparar_push=10000, tocar=10000, tocar_avisos_sem_confirmacao=10000',
  'A1 cada chamada do banco tem o prazo esperado');

select is(
  (select coalesce(string_agg(c.funcao, ', ' order by c.funcao), '') from chamadas c
    where regexp_count(c.prosrc, 'net\.http_post\s*\(') <> regexp_count(c.prosrc, 'timeout_milliseconds\s*=>')),
  '', 'A2 nenhuma chamada fica com o prazo de fábrica do pg_net');

select * from finish();
rollback;
