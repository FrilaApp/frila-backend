-- Contrato 0.2.123 (issue #396): cadastro sem telefone.
--
-- Decisão do Cauê de 04/12/2026: o cadastro para de pedir o telefone. Desde a 0.2.122 nenhuma resposta traz
-- o contato da outra parte, e o dado deixou de ter uso (LGPD, art. 6º, III).
--
--   telefone_ate_anonimizar   sai: conta ativa pode ter telefone nulo
--   criar_conta               o parâmetro `telefone` fica, com `default null`, e é ignorado (não confere,
--                             não grava, não recusa): o app já instalado segue mandando os 5 campos
--   conta_em_json             `telefone` sai sempre como '' em criar_conta e minha_conta: nunca o número
--                             gravado, nem null. A chave fica porque os apps já instalados leem o campo
--                             como texto obrigatório (iOS e Android): sem ela, o login quebraria
--
-- **Nada é apagado nem alterado.** A coluna `public.usuario.telefone`, os valores já gravados e a restrição
-- `telefone_e164` (que aprova nulo) ficam. `privado.meus_dados` não muda (o titular recebe o próprio dado) e
-- `privado.excluir_conta` continua anulando o telefone na anonimização.

alter table public.usuario drop constraint telefone_ate_anonimizar;

-- ── criar_conta ───────────────────────────────────────────────────────────────
--
-- Mesmos tipos e mesma ordem, então `create or replace` basta, sem segunda função. `nascimento` e
-- `termos_versao` ganham `default null` só porque o Postgres exige default em todo parâmetro depois do
-- primeiro que tem um; os dois continuam obrigatórios pelas conferências do corpo.

create or replace function public.criar_conta(
  perfil        public.perfil_conta,
  nome          text,
  telefone      text default null,
  nascimento    date default null,
  termos_versao text default null,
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

  -- 0.2.123: `telefone` é aceito e ignorado (o app já instalado ainda o manda). O `perform` só o referencia, para
  -- o lint do plpgsql não acusar parâmetro sem uso.
  perform criar_conta.telefone;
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
  if criar_conta.nascimento > (v_hoje_sp - interval '18 years') then
    perform public.erro(422, 'menor_de_idade');
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;
  if v_email is null then
    perform public.erro(401, 'nao_autenticado', 'sem_email_confirmado');
  end if;

  begin
    insert into public.usuario (id, perfil, nome, email, nascimento,
                                termos_versao, termos_aceite_em,
                                sinal_idade, idade_aferida_por, idade_aferida_em)
    values (v_uid, criar_conta.perfil, btrim(criar_conta.nome),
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
  'Cria a conta do produto depois que o código do e-mail foi confirmado. Perfil fixo (RN25), maioridade verificada em horário de Brasília (RN20), aceite registrado, o nome passa pelo filtro da diretriz 1.2 e, se o app enviar sinal_idade (dezoito_ou_mais, recusou, indisponivel), grava a faixa, o método e o instante da aferição (ECA Digital, cartão LQlwDaYZ) — nada disso volta na resposta. O telefone não é pedido desde a 0.2.123: o parâmetro continua na assinatura por causa do app já instalado e é ignorado, sem conferir nem gravar.';

revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text)
  from public, anon;
grant  execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text)
  to authenticated;

-- ── conta_em_json ─────────────────────────────────────────────────────────────
--
-- Valor constante, que não lê a coluna: continua '' com a conta que tem número guardado e depois de uma futura
-- anulação dos números gravados (coluna nula). A chave só sai numa versão que exija um app novo.

create or replace function public.conta_em_json(u public.usuario)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id',            u.id,
    'perfil',        u.perfil,
    'nome',          u.nome,
    'telefone',      '',
    'email',         u.email,
    'nascimento',    u.nascimento,
    'estado',        u.estado,
    'termos_versao', u.termos_versao)
$$;
revoke execute on function public.conta_em_json(public.usuario) from public, anon, authenticated;

comment on function public.conta_em_json(public.usuario) is
  'A conta no formato Usuario do contrato (criar_conta e minha_conta). Desde a 0.2.123 `telefone` é sempre texto vazio, nunca o número gravado nem null: a chave fica só porque os apps já instalados a leem como texto obrigatório.';

-- ── Comentário de catálogo ────────────────────────────────────────────────────

comment on column public.usuario.telefone is
  'Dado legado: o cadastro não pede nem grava telefone desde a 0.2.123. O valor de contas anteriores fica guardado, não sai em nenhuma resposta além da exportação dos próprios dados (privado.meus_dados, LGPD art. 18) e é anulado na exclusão da conta. Em criar_conta e minha_conta a chave telefone vem sempre vazia.';
