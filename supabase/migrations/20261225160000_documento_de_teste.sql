-- Documento reservado para teste: um CPF ou CNPJ que não é de ninguém, para provar a entrada e o cadastro sem número de pessoa.
--
-- Só entra na tabela o que começa com a família de noves (9 noves no CPF, 12 no CNPJ) E não passa em privado.documento_valido.
-- A tabela nasce vazia: sem linha, nada muda. A equipe põe a linha quando vai testar e a tira depois; o vigia avisa enquanto
-- houver alguma.
-- Volta: supabase/operacao/voltar-documento-de-teste.sql.

select set_config('lock_timeout', '2s', true);

create table privado.documento_de_teste (
  documento text primary key,
  criado_em timestamptz not null default privado.agora(),
  constraint documento_de_teste_reservado
    check (documento ~ '^(9{9}[0-9]{2}|9{12}[0-9]{2})$' and not privado.documento_valido(documento))
);
comment on table privado.documento_de_teste is
  'Números reservados para teste que as operações de documento aceitam. Só a família de noves que não passa na validação. Vazia fora de um teste.';
alter table privado.documento_de_teste enable row level security;
revoke all on table privado.documento_de_teste from public, anon, authenticated, service_role;

create function privado.documento_aceito(doc text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(privado.documento_valido(doc), false) or exists (select 1 from privado.documento_de_teste t where t.documento = doc);
$$;
comment on function privado.documento_aceito(text) is
  'O que as operações aceitam como documento: o que passa em privado.documento_valido, ou o número reservado que está em privado.documento_de_teste.';
revoke all on function privado.documento_aceito(text) from public, anon, authenticated, service_role;

-- As operações passam a perguntar por privado.documento_aceito. A troca é sobre o texto em vigor de cada uma.
do $portas$
declare
  c_antes constant text := 'privado.documento_valido(';
  c_novo  constant text := 'privado.documento_aceito(';
  v_funcao text;
  v_def    text;
begin
  foreach v_funcao in array array[
    'privado.conta_do_documento(text,public.perfil_conta)',
    'privado.resolver_login_por_documento(text,text)',
    'public.cadastrar_estabelecimento(text,text,public.tipo_estabelecimento,text,jsonb,text)',
    'public.criar_conta(public.perfil_conta,text,text,date,text,text,text,text,text)',
    'public.informar_documento(text)'
  ] loop
    v_def := pg_get_functiondef(v_funcao::regprocedure);
    if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
      raise exception '% mudou: confira onde o documento é validado', v_funcao;
    end if;
    execute replace(v_def, c_antes, c_novo);
  end loop;
end $portas$;

do $vigia$
declare
  c_ancora constant text := '  -- 7. Denúncias abertas além do prazo do tipo';
  c_bloco  constant text := $bloco$  -- Documento de teste: avisa sempre que houver linha na tabela.
  declare v_documentos_de_teste integer;
  begin
    select count(*) into v_documentos_de_teste from privado.documento_de_teste;
    if v_documentos_de_teste > 0 and privado.emitir_alerta('documento_de_teste_no_banco', v_documentos_de_teste) then
      v_alertas := v_alertas + 1;
    end if;
  end;

$bloco$;
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_ancora, '')) <> length(c_ancora) then
    raise exception 'verificar_saude mudou: confira onde entra o aviso do documento de teste';
  end if;
  execute replace(v_def, c_ancora, c_bloco || c_ancora);
end $vigia$;
