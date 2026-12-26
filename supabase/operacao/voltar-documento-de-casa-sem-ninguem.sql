-- Volta de 20261225300000 (documento de estabelecimento sem ninguém). Volte junto o `scripts/moderar.sh`.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-documento-de-casa-sem-ninguem.sql
--
-- O que a volta cobre: o cadastro volta a responder como antes. Nenhum documento passa mais a um cadastro novo, e a recusa deixa de
-- ter limite por hora. O documento que já saiu NÃO volta: o CNPJ com turno feito consta no registro fechado; o CPF, não.
-- O resto fica de propósito, porque é quem cuida do que já foi trocado: as colunas, a marca de saída, a limpeza dos 15 dias, o passo
-- que apaga o registro no prazo e as operações da equipe.
--
-- RECUSA, sem mudar nada, se alguma das duas funções não estiver como a ida a deixou: outra migração a mudou, e esta volta apagaria
-- o que ela fez.
begin;
do $guarda$
declare f record;
begin
  for f in select * from (values
    ('public.cadastrar_estabelecimento(text,text,public.tipo_estabelecimento,text,jsonb,text)', 'f44adfdc43a384ad8917adaaed8261ff'),
    ('privado.exigir_resposta_inteira()', 'd9bd02f57305e9beb5702aa78863d62f')
  ) as v(funcao, marca) loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = f.funcao::regprocedure) is distinct from f.marca then
      raise exception 'voltar_documento_de_casa: % não está como a ida deixou', f.funcao;
    end if;
  end loop;
end $guarda$;

do $troca$
declare
  v_def text := pg_get_functiondef('public.cadastrar_estabelecimento(text,text,public.tipo_estabelecimento,text,jsonb,text)'::regprocedure);
begin
  v_def := replace(v_def,
    E'  if privado.preparar_cadastro_de_casa(v_uid, v_doc) then\n    return privado.recusar_cadastro_de_casa(v_uid);\n  end if;\n\n', '');
  execute replace(v_def, 'return privado.recusar_cadastro_de_casa(v_uid);', 'perform public.erro(409, ''documento_ja_cadastrado'');');
  execute replace(pg_get_functiondef('privado.exigir_resposta_inteira()'::regprocedure),
    '(informar_documento|criar_conta|cadastrar_estabelecimento))', '(informar_documento|criar_conta))');
end $troca$;

comment on function public.cadastrar_estabelecimento(text, text, public.tipo_estabelecimento, text, jsonb, text) is
  'Cria o estabelecimento com quem chama como administrador (RF02, RF21). Só conta de contratante (RN25). CPF ou CNPJ conferido pelo dígito verificador; regiao_administrativa obrigatória (0.2.20) e conferida contra o catálogo ativo (RN44).';
commit;
