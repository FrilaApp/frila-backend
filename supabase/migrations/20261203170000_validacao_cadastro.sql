-- contrato: corpo-sem-mudanca-de-superficie public.criar_conta 0.2.121
-- Cadastro: plausibilidade, sem SMS, sem alterar contas existentes.
-- DDDs oficiais Anatel (Códigos Nacionais):
-- https://www.anatel.gov.br/Portal/verificaDocumentos/documento.asp?documentoPath=telefonia_fixa%2Fstfc%2Fcod_prestadoras%2Flista_csp_codigos_nacionais.pdf&numeroPublicacao=141766&filtro=1
create or replace function privado.telefone_brasileiro_valido(telefone text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(
    telefone ~ '^\+55[0-9]{10,11}$'
    and substring(telefone from 4 for 2) = any (array['11','12','13','14','15','16','17','18','19','21','22','24','27','28','31','32','33','34','35','37','38','41','42','43','44','45','46','47','48','49','51','53','54','55','61','62','63','64','65','66','67','68','69','71','73','74','75','77','79','81','82','83','84','85','86','87','88','89','91','92','93','94','95','96','97','98','99'])
    and substring(telefone from 6) ~ '^(9[0-9]{8}|[2-5][0-9]{7})$'
    and substring(telefone from 6) !~ '^([0-9])\1+$', false);
$$;
revoke all on function privado.telefone_brasileiro_valido(text) from public, anon, authenticated;

create or replace function public.criar_conta(
  perfil        public.perfil_conta,
  nome          text,
  telefone      text,
  nascimento    date,
  termos_versao text,
  sinal_idade   text default null
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_uid         uuid := (select auth.uid());
  v_email       text;
  v_linha       public.usuario%rowtype;
  v_hoje_sp     date;
  v_aferida_por text;
  v_aferida_em  timestamptz;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  select * into v_linha from public.usuario u where u.id = v_uid;
  if found then
    if v_linha.perfil is distinct from criar_conta.perfil then
      perform public.erro(409, 'conta_existente', 'perfil_divergente');
    end if;
    return public.conta_em_json(v_linha);
  end if;

  if criar_conta.nome is null or length(btrim(criar_conta.nome)) < 2 then
    perform public.erro(422, 'campo_obrigatorio', 'nome');
  end if;

  -- Diretriz 1.2: o nome aparece para a contraparte no turno e no perfil público.
  if not privado.texto_aceitavel(criar_conta.nome) then
    perform public.erro(422, 'campo_invalido', 'nome');
  end if;

  if criar_conta.telefone is null then
    perform public.erro(422, 'campo_obrigatorio', 'telefone');
  end if;
  if criar_conta.nascimento is null then
    perform public.erro(422, 'campo_obrigatorio', 'nascimento');
  end if;
  if criar_conta.termos_versao is null or btrim(criar_conta.termos_versao) = '' then
    perform public.erro(422, 'campo_obrigatorio', 'termos_versao');
  end if;

  -- Sinal de idade (cartão LQlwDaYZ): opcional; presente, só os três valores do contrato.
  -- `abaixo_de_18` não está na lista de propósito — o app bloqueia antes de chamar, e um
  -- valor que o servidor não sabe gravar como prova é erro do cliente, não dado.
  if criar_conta.sinal_idade is not null then
    if criar_conta.sinal_idade not in ('dezoito_ou_mais', 'recusou', 'indisponivel') then
      perform public.erro(422, 'campo_invalido', 'sinal_idade');
    end if;
    v_aferida_por := case when criar_conta.sinal_idade = 'dezoito_ou_mais'
                          then 'aparelho' else 'declaracao' end;
    v_aferida_em  := privado.agora();
  end if;

  v_hoje_sp := (privado.agora() at time zone 'America/Sao_Paulo')::date;
  -- Sem CHECK na tabela nem revisão de contas antigas: só novos cadastros.
  -- Anos civis completos; 29/02 completa anos em 01/03 nos anos não bissextos.
  if not isfinite(criar_conta.nascimento) or criar_conta.nascimento > v_hoje_sp then
    perform public.erro(422, 'campo_invalido', 'nascimento');
  end if;
  if (extract(year from v_hoje_sp)::int - extract(year from criar_conta.nascimento)::int
        - case when to_char(v_hoje_sp, 'MMDD') < to_char(criar_conta.nascimento, 'MMDD') then 1 else 0 end) > 100 then
    perform public.erro(422, 'campo_invalido', 'nascimento');
  end if;
  if criar_conta.nascimento > (v_hoje_sp - interval '18 years') then
    perform public.erro(422, 'menor_de_idade');
  end if;

  if criar_conta.telefone !~ '^\+[1-9][0-9]{7,14}$' then
    perform public.erro(422, 'campo_obrigatorio', 'telefone');
  end if;

  -- Preserva fixo brasileiro, já aceito pelos clientes/contrato. Sem prova de titularidade.
  if not privado.telefone_brasileiro_valido(criar_conta.telefone) then
    perform public.erro(422, 'campo_invalido', 'telefone');
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;
  if v_email is null then
    perform public.erro(401, 'nao_autenticado', 'sem_email_confirmado');
  end if;

  begin
    insert into public.usuario (id, perfil, nome, telefone, email, nascimento,
                                termos_versao, termos_aceite_em,
                                sinal_idade, idade_aferida_por, idade_aferida_em)
    values (v_uid, criar_conta.perfil, btrim(criar_conta.nome), criar_conta.telefone,
            v_email, criar_conta.nascimento,
            btrim(criar_conta.termos_versao), privado.agora(),
            criar_conta.sinal_idade, v_aferida_por, v_aferida_em)
    returning * into v_linha;
  exception
    when unique_violation then
      perform public.erro(409, 'conta_existente', 'email_em_uso');
  end;

  return public.conta_em_json(v_linha);
end $$;

comment on function public.criar_conta(public.perfil_conta, text, text, date, text, text) is
  'Cria a conta do produto depois que o código do e-mail foi confirmado. Perfil fixo (RN25), maioridade verificada em horário de Brasília (RN20), aceite registrado, o nome passa pelo filtro da diretriz 1.2 e, se o app enviar sinal_idade (dezoito_ou_mais, recusou, indisponivel), grava a faixa, o método e o instante da aferição (ECA Digital, cartão LQlwDaYZ) — nada disso volta na resposta.';

revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text)
  from public, anon;
grant  execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text)
  to authenticated;
