-- O contrato diz que `pausado_ate: null` tira a pausa e que o campo omitido a mantém. A função não separava os dois: `null`
-- mantinha a data. Agora o padrão do parâmetro marca o campo omitido, e o `null` mandado tira a pausa. `remover_pausa` segue
-- valendo. Uma pausa já vencida vale como sem pausa na hora de gravar. A assinatura, o retorno e as recusas não mudam.
--
-- Sai também a trava da tabela que comparava a data com o dia em que se lê (`pausado_ate >= current_date`, em UTC): recusava
-- pausar "até hoje" à noite em Brasília, e uma linha com pausa vencida não passava nela ao ser gravada de novo, nem ao ser
-- recarregada de uma cópia. Quem recusa data no passado é a função, pelo dia de Brasília, e ela é o caminho de escrita.
--
-- Volta: supabase/operacao/voltar-pausa-das-chamadas-sai.sql

-- contrato: corpo-sem-mudanca-de-superficie public.definir_preferencia_chamadas 0.2.151
select set_config('lock_timeout', '2s', true);

alter table public.profissional_preferencia_chamada drop constraint if exists profissional_preferencia_chamada_pausado_ate_check;

create or replace function public.definir_preferencia_chamadas(
  aceita_de_quem_ja_trabalhou boolean default null,
  pausado_ate date default '-infinity',
  antecedencia_minima_h int default null,
  aceita_de text default null,
  remover_pausa boolean default false,
  aceita_chamadas boolean default null,
  versao_texto_busca text default null
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_uid       uuid := (select auth.uid());
  v_prof_id   uuid;
  v_agora     timestamptz := privado.agora();
  v_agora_sp  date := (v_agora at time zone 'America/Sao_Paulo')::date;
  v_versao    text := nullif(btrim(definir_preferencia_chamadas.versao_texto_busca), '');
  v_pref      public.profissional_preferencia_chamada%rowtype;
  v_res       jsonb;
  -- Chave ausente no corpo cai no valor padrão; `null` mandado chega como nulo, e tira a pausa.
  v_omitida   boolean := coalesce(definir_preferencia_chamadas.pausado_ate = '-infinity'::date, false);
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  if not coalesce((select rec.ligado from privado.recurso rec where rec.chave = 'chamada_direta'), false) then
    perform public.erro(403, 'sem_permissao', 'recurso_desligado');
  end if;

  perform privado.exigir_perfil('profissional');

  if exists (select 1 from public.usuario u where u.id = v_uid and u.estado = 'suspensa') then
    perform public.erro(403, 'sem_permissao', 'conta_suspensa');
  end if;

  select id into v_prof_id from public.profissional where usuario_id = v_uid;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if definir_preferencia_chamadas.aceita_de_quem_ja_trabalhou is null
     and v_omitida
     and definir_preferencia_chamadas.antecedencia_minima_h is null
     and definir_preferencia_chamadas.aceita_de is null
     and definir_preferencia_chamadas.aceita_chamadas is null
     and not definir_preferencia_chamadas.remover_pausa then
    perform public.erro(422, 'campo_obrigatorio', 'nenhum_campo');
  end if;

  -- 0.2.88: com a busca desligada, mandar aceita_chamadas (ligar ou desligar) é recusado.
  if definir_preferencia_chamadas.aceita_chamadas is not null
     and not privado.recurso_ligado('busca_profissionais') then
    perform public.erro(403, 'sem_permissao', 'recurso_desligado');
  end if;

  if not v_omitida and definir_preferencia_chamadas.pausado_ate < v_agora_sp then
    perform public.erro(422, 'campo_invalido', 'pausado_ate');
  end if;

  if definir_preferencia_chamadas.antecedencia_minima_h is not null
     and definir_preferencia_chamadas.antecedencia_minima_h not in (2, 6, 24, 48) then
    perform public.erro(422, 'campo_invalido', 'antecedencia_minima_h');
  end if;

  if definir_preferencia_chamadas.aceita_de is not null and definir_preferencia_chamadas.aceita_de not in ('todos', 'so_cnpj') then
    perform public.erro(422, 'campo_invalido', 'aceita_de');
  end if;

  -- Ligar exige a versão do texto da tela (CD-P11); nos outros casos ela é ignorada.
  if definir_preferencia_chamadas.aceita_chamadas then
    if v_versao is null then
      perform public.erro(422, 'campo_obrigatorio', 'versao_texto_busca');
    end if;
    if length(v_versao) > 20 then
      perform public.erro(422, 'campo_invalido', 'versao_texto_busca');
    end if;
  else
    v_versao := null;
  end if;

  insert into public.profissional_preferencia_chamada (
    profissional_id, aceita_de_quem_ja_trabalhou, pausado_ate, antecedencia_minima_h, aceita_de, atualizado_em,
    aceita_chamadas, aceita_chamadas_em, versao_texto_busca
  )
  values (
    v_prof_id,
    coalesce(definir_preferencia_chamadas.aceita_de_quem_ja_trabalhou, true),
    case when definir_preferencia_chamadas.remover_pausa or v_omitida then null else definir_preferencia_chamadas.pausado_ate end,
    coalesce(definir_preferencia_chamadas.antecedencia_minima_h, 6),
    coalesce(definir_preferencia_chamadas.aceita_de, 'todos'),
    v_agora,
    coalesce(definir_preferencia_chamadas.aceita_chamadas, false),
    case when definir_preferencia_chamadas.aceita_chamadas then v_agora end,
    v_versao
  )
  on conflict (profissional_id) do update
    set aceita_de_quem_ja_trabalhou = coalesce(definir_preferencia_chamadas.aceita_de_quem_ja_trabalhou, public.profissional_preferencia_chamada.aceita_de_quem_ja_trabalhou),
        pausado_ate                 = case when definir_preferencia_chamadas.remover_pausa then null
                                           when not v_omitida then definir_preferencia_chamadas.pausado_ate
                                           -- Pausa vencida vale como sem pausa: a tabela recusa guardá-la de volta.
                                           when public.profissional_preferencia_chamada.pausado_ate < v_agora_sp then null
                                           else public.profissional_preferencia_chamada.pausado_ate end,
        antecedencia_minima_h       = coalesce(definir_preferencia_chamadas.antecedencia_minima_h, public.profissional_preferencia_chamada.antecedencia_minima_h),
        aceita_de                   = coalesce(definir_preferencia_chamadas.aceita_de, public.profissional_preferencia_chamada.aceita_de),
        aceita_chamadas             = coalesce(definir_preferencia_chamadas.aceita_chamadas, public.profissional_preferencia_chamada.aceita_chamadas),
        -- Cada vez que liga, guarda o instante e a versão do texto; desligar não apaga o registro.
        aceita_chamadas_em          = case when definir_preferencia_chamadas.aceita_chamadas then v_agora
                                           else public.profissional_preferencia_chamada.aceita_chamadas_em end,
        versao_texto_busca          = case when definir_preferencia_chamadas.aceita_chamadas then v_versao
                                           else public.profissional_preferencia_chamada.versao_texto_busca end,
        atualizado_em               = v_agora
  returning * into v_pref;

  -- Cada vez que liga, uma linha no histórico (o registro do pedido do titular).
  if definir_preferencia_chamadas.aceita_chamadas then
    insert into privado.registro_aceita_chamadas (profissional_id, versao_texto_busca, em)
    values (v_prof_id, v_versao, v_agora);
  end if;

  v_res := jsonb_build_object(
    'aceita_de_quem_ja_trabalhou', v_pref.aceita_de_quem_ja_trabalhou,
    'pausado_ate',                 v_pref.pausado_ate,
    'antecedencia_minima_h',       v_pref.antecedencia_minima_h,
    'aceita_de',                   v_pref.aceita_de,
    'aceita_chamadas',             v_pref.aceita_chamadas
  );
  -- pendencias_para_busca só vem com aceita_chamadas true (0.2.88).
  if v_pref.aceita_chamadas then
    v_res := v_res || jsonb_build_object('pendencias_para_busca', privado.pendencias_para_busca(v_prof_id));
  end if;
  return v_res;
end $$;
