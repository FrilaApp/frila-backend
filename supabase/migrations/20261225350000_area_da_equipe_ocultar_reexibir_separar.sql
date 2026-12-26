-- Área da equipe, parte 2: ocultar, reexibir e separar (contrato 0.2.155).
--
-- Cada ação tem dois passos. `conferir` não grava nada e devolve o resumo com uma `confirmacao`; a ação leva de volta a
-- confirmação, a `versao` do caso e uma `chave`. Só quem está com o caso age. A gravação do que sai e volta ao ar é a das
-- funções de operação que já existem. Nesta migração nenhum e-mail a alguém é enviado nem fica em fila: toda resposta diz
-- `envio: a_mao`, com `emails` vazio. Separar continua avisando a equipe.
--
-- Ordem das travas (docs/OrdemCanonicaDeTravas.md): a sessão da área → a vaga → a ocorrência → o caso.
--
-- Volta: supabase/operacao/voltar-area-da-equipe-parte-2-acoes.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda a mais ─────────────────────────────────────────────────
alter table privado.equipe_acao add column if not exists resultado jsonb;
comment on column privado.equipe_acao.resultado is
  'O que a ação fez, para a chave repetida devolver o mesmo. Sem relato, frase ou nome.';

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_vagas'));

alter table privado.regra_da_decisao
  add column if not exists conduta text constraint regra_da_decisao_conduta
    check (conduta in ('termos_agressao', 'termos_exigir', 'termos_publicar', 'termos_divulgar'));
comment on column privado.regra_da_decisao.conduta is
  'Com a regra `termos`, qual das condutas da seção 8 dos Termos de Uso a equipe escolheu.';

-- ── 2. Quem está na lista da área também é a Equipe Frila nas operações ───────
-- A área tem lista própria. As funções que ela reaproveita conferiam só `conta_equipe`.
create or replace function privado.operacao_exigir_operador(operador uuid, alvo uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if operador is null then
    perform public.erro(422, 'campo_obrigatorio', 'operador_id');
  end if;
  -- Conta ativa: a ocorrência aponta para ela (`autor_id not null references usuario`).
  if not exists (select 1 from public.usuario u where u.id = operador and u.estado = 'ativa') then
    perform public.erro(422, 'campo_invalido', 'operador_id');
  end if;
  -- Quem age sobre a própria conta ou a própria vaga não é a Equipe Frila agindo.
  if operador = alvo then
    perform public.erro(422, 'campo_invalido', 'operador_id');
  end if;
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = operador) and not privado.equipe_na_area(operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

create or replace function privado.exigir_equipe_sem_relacao(p_operador uuid, p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if privado.tem_relacao_com_a_denuncia(p_ocorrencia, p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

-- ── 3. As vagas do caso ───────────────────────────────────────────────────────
-- A vaga que o caso diz: a mesma que `equipe_conteudo` mostra. Nulo quando não diz.
create function privado.equipe_vaga_do_caso(p_oc uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select coalesce(d.vaga_id, case when coalesce(c.conteudo, nullif(d.conteudo, 'nenhum')) = 'texto_vaga' then c.referencia end)
    from public.ocorrencia o
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join lateral privado.conteudo_da_denuncia(o.id) c on true
   where o.id = p_oc and o.tipo = 'denuncia'
   limit 1
$$;

-- O que a equipe tirou do ar nas vagas do caso: a que ele diz e as escolhidas por quem agiu nele.
create function privado.equipe_ocultado(p_oc uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with vagas as (
    select privado.equipe_vaga_do_caso(p_oc) as id
    union
    select (a.resultado ->> 'vaga')::uuid from privado.equipe_acao a
     where a.ocorrencia_id = p_oc and a.acao = 'ocultar' and a.recusa is null
  ), fora as (
    select v.vaga_id, 'vaga' as o_que, v.oculta_em as em from privado.vaga_ocultada v where v.vaga_id in (select id from vagas)
    union all
    select t.vaga_id, 'texto', t.oculto_em from privado.texto_da_vaga_ocultado t where t.vaga_id in (select id from vagas)
  )
  select coalesce(jsonb_agg(jsonb_build_object('vaga', f.vaga_id, 'o_que', f.o_que, 'em', f.em, 'funcao', fn.nome, 'inicio', v.inicio_em)
                            order by f.em, f.vaga_id, f.o_que), '[]'::jsonb)
    from fora f join public.vaga v on v.id = f.vaga_id join public.funcao fn on fn.id = v.funcao_id
$$;

-- O miolo do caso passa a dizer o que está oculto; a `versao` é calculada sobre ele e muda junto.
alter function privado.equipe_miolo(uuid) rename to equipe_miolo_sem_ocultado;
create function privado.equipe_miolo(p_oc uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  -- Só a denúncia tem vaga a ocultar; a contestação segue como era.
  select privado.equipe_miolo_sem_ocultado(p_oc)
         || case when o.tipo = 'denuncia' then jsonb_build_object('ocultado', privado.equipe_ocultado(p_oc)) else '{}'::jsonb end
    from public.ocorrencia o where o.id = p_oc
$$;

-- ── 4. Os passos comuns ───────────────────────────────────────────────────────
-- A recusa que uma função de operação levanta, na forma que a área devolve.
create function privado.equipe_recusa_do_erro(p_mensagem text, p_detalhe text)
returns jsonb language sql immutable set search_path to '' as $$
  select privado.equipe_recusa((p_detalhe::jsonb ->> 'status')::int, p_mensagem::jsonb ->> 'code',
                               nullif(replace(coalesce(p_mensagem::jsonb ->> 'details', ''), 'motivo', 'frase'), ''))
$$;

-- Trava na ordem (vaga, ocorrência, caso) e confere que o caso segue aberto, com a pessoa e na versão que ela viu.
-- Nulo quando pode seguir. `p_vaga` nulo: a ação não mexe em vaga.
create function privado.equipe_travar_para_agir(p_oc uuid, p_conta uuid, p_vaga uuid)
returns text language plpgsql security definer set search_path to '' as $$
begin
  if p_vaga is not null then
    perform 1 from public.vaga v where v.id = p_vaga for update;
  end if;
  perform 1 from public.ocorrencia o where o.id = p_oc for no key update;
  insert into privado.equipe_caso (ocorrencia_id) values (p_oc) on conflict (ocorrencia_id) do nothing;
  perform 1 from privado.equipe_caso c where c.ocorrencia_id = p_oc for update;
  if (select k.encerrado_em from privado.equipe_dados_do_caso(p_oc) k) is not null then return 'caso_encerrado'; end if;
  if (select d.com from privado.equipe_dono(p_oc) d) is distinct from p_conta then return 'caso_nao_esta_com_voce'; end if;
  return null;
end $$;

-- A ação feita conta como movimento no caso.
create function privado.equipe_mexeu(p_oc uuid)
returns void language sql security definer set search_path to '' as $$
  update privado.equipe_caso c set parado_desde = privado.agora(), contador = c.contador + 1 where c.ocorrencia_id = p_oc
$$;

-- A chave já usada devolve o que a primeira vez devolveu. Nulo quando a chave é nova.
create function privado.equipe_acao_repetida(p_oc uuid, p_conta uuid, p_chave uuid, p_acao text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  a privado.equipe_acao%rowtype;
begin
  select * into a from privado.equipe_acao x where x.usuario_id = p_conta and x.chave = p_chave;
  if not found then return null; end if;
  if a.ocorrencia_id <> p_oc or a.acao <> p_acao then return privado.equipe_recusa(422, 'campo_invalido', 'chave'); end if;
  -- Separado, o caso deixa a área: o resultado volta sozinho, sem o caso.
  if p_acao = 'separar' and a.recusa is null then return privado.equipe_ok(a.resultado); end if;
  if not privado.equipe_visivel(p_oc, p_conta) then return privado.equipe_recusa(404, 'nao_encontrado'); end if;
  if a.recusa is not null then return privado.equipe_recusa_com_caso(p_oc, p_conta, a.recusa); end if;
  if (select d.com from privado.equipe_dono(p_oc) d) is distinct from p_conta then
    return privado.equipe_recusa_com_caso(p_oc, p_conta, 'caso_nao_esta_com_voce');
  end if;
  return privado.equipe_ok((a.resultado - 'vaga' - 'o_que') || jsonb_build_object('caso', privado.equipe_visao(p_oc, p_conta)));
end $$;

-- ── 5. Ocultar ────────────────────────────────────────────────────────────────
-- Confere tudo o que o primeiro passo confere, sem gravar nada. Devolve `recusa` pronta, `estado` (409 sobre o caso) ou o resumo.
create function privado.equipe_previa_de_ocultar(p_oc uuid, p_vaga uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  o        public.ocorrencia%rowtype;
  v        public.vaga%rowtype;
  v_caso   uuid := privado.equipe_vaga_do_caso(p_oc);
  v_oque   text := p_corpo ->> 'o_que';
  v_regra  text := p_corpo ->> 'regra';
  v_erro   text;
  v_det    text;
  v_previa jsonb;
begin
  select * into o from public.ocorrencia x where x.id = p_oc;
  -- Vaga se oculta em denúncia sobre uma vaga ou contra um estabelecimento; foto tem outro caminho.
  if o.tipo <> 'denuncia' or o.midia_id is not null or (v_caso is null and o.estabelecimento_id is null) then
    return jsonb_build_object('estado', 'acao_nao_cabe');
  end if;
  if v_oque not in ('vaga', 'texto') then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'campo_invalido', 'o_que'));
  end if;
  -- As 7 das Regras da Comunidade e as 4 condutas da seção 8. A de criança ou adolescente tem roteiro próprio e não se escolhe.
  if v_regra not in ('ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro',
                     'termos_agressao', 'termos_exigir', 'termos_publicar', 'termos_divulgar') then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'campo_invalido', 'regra'));
  end if;
  if p_vaga is null then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'campo_obrigatorio', 'vaga'));
  end if;
  select * into v from public.vaga g where g.id = p_vaga;
  if not found or (v_caso is not null and p_vaga <> v_caso)
     or (v_caso is null and v.estabelecimento_id is distinct from o.estabelecimento_id) then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'campo_invalido', 'vaga'));
  end if;
  begin
    perform privado.conferir_motivo_da_decisao(p_corpo ->> 'frase', array[p_oc]);
  exception when sqlstate 'PGRST' then
    get stacked diagnostics v_erro = message_text, v_det = pg_exception_detail;
    return jsonb_build_object('recusa', privado.equipe_recusa_do_erro(v_erro, v_det));
  end;
  if (v_oque = 'vaga' and privado.vaga_oculta(p_vaga)) or (v_oque = 'texto' and privado.texto_da_vaga_oculto(p_vaga)) then
    return jsonb_build_object('estado', 'ja_oculto');
  end if;
  if v_oque = 'vaga' and v.estado not in ('publicada', 'preenchida') then
    return jsonb_build_object('estado', 'vaga_nao_se_oculta');
  end if;
  v_previa := jsonb_build_object(
    'o_que', v_oque,
    'vaga', jsonb_build_object(
      'id', v.id, 'funcao', (select f.nome from public.funcao f where f.id = v.funcao_id), 'inicio', v.inicio_em,
      'confirmados', (select count(*) from public.posicao p where p.vaga_id = v.id and p.estado in ('confirmada', 'cumprida')),
      'candidaturas_pendentes', (select count(*) from public.candidatura c join public.posicao p on p.id = c.posicao_id
                                  where p.vaga_id = v.id and c.estado = 'pendente')),
    'envio', 'a_mao',
    'emails', '[]'::jsonb);
  return jsonb_build_object('previa', v_previa || jsonb_build_object('confirmacao',
    md5(jsonb_build_array('ocultar', p_oc, v_previa, v_regra, p_corpo ->> 'frase')::text)));
end $$;

create function privado.equipe_ocultar_conferir(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v      jsonb;
  v_oc   uuid;
begin
  v := privado.equipe_porta_do_caso(p_conta, p_sessao, p_corpo, '{id,versao,o_que,regra,frase}', '{vaga}');
  if v is not null then return v; end if;
  if p_corpo ->> 'vaga' is not null and not privado.equipe_e_uuid(p_corpo ->> 'vaga') then
    return privado.equipe_recusa(422, 'campo_invalido', 'vaga');
  end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  if (select k.encerrado_em from privado.equipe_dados_do_caso(v_oc) k) is not null then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_encerrado');
  end if;
  if (select d.com from privado.equipe_dono(v_oc) d) is distinct from p_conta then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_nao_esta_com_voce');
  end if;
  if p_corpo ->> 'versao' is distinct from privado.equipe_versao(v_oc) then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_mudou');
  end if;
  v := privado.equipe_previa_de_ocultar(v_oc, coalesce((p_corpo ->> 'vaga')::uuid, privado.equipe_vaga_do_caso(v_oc)), p_corpo);
  if v ? 'recusa' then return v -> 'recusa'; end if;
  if v ? 'estado' then return privado.equipe_recusa_com_caso(v_oc, p_conta, v ->> 'estado'); end if;
  return privado.equipe_ok(v -> 'previa');
end $$;

create function privado.equipe_ocultar(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v          jsonb;
  v_oc       uuid;
  v_chave    uuid;
  v_vaga     uuid;
  v_estado   text;
  v_regra    text := p_corpo ->> 'regra';
  v_frase    text;
  v_retirada uuid;
  v_feito    jsonb;
begin
  v := privado.equipe_porta(p_conta, p_sessao, true, true);
  v := coalesce(v, privado.equipe_campos(p_corpo, '{id,versao,chave,confirmacao,o_que,regra,frase}', '{vaga}'));
  if v is not null then return v; end if;
  if not privado.equipe_e_uuid(p_corpo ->> 'id') then return privado.equipe_recusa(422, 'campo_invalido', 'id'); end if;
  if not privado.equipe_e_uuid(p_corpo ->> 'chave') then return privado.equipe_recusa(422, 'campo_invalido', 'chave'); end if;
  if p_corpo ->> 'vaga' is not null and not privado.equipe_e_uuid(p_corpo ->> 'vaga') then
    return privado.equipe_recusa(422, 'campo_invalido', 'vaga');
  end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  v_chave := (p_corpo ->> 'chave')::uuid;
  if not privado.equipe_visivel(v_oc, p_conta) then return privado.equipe_recusa(404, 'nao_encontrado'); end if;
  v_vaga := coalesce((p_corpo ->> 'vaga')::uuid, privado.equipe_vaga_do_caso(v_oc));
  v_estado := privado.equipe_travar_para_agir(v_oc, p_conta, v_vaga);
  v := privado.equipe_acao_repetida(v_oc, p_conta, v_chave, 'ocultar');
  if v is not null then return v; end if;
  if v_estado is null and p_corpo ->> 'versao' is distinct from privado.equipe_versao(v_oc) then v_estado := 'caso_mudou'; end if;
  if v_estado is null then
    v := privado.equipe_previa_de_ocultar(v_oc, v_vaga, p_corpo);
    if v ? 'recusa' then return v -> 'recusa'; end if;
    v_estado := v ->> 'estado';
    if v_estado is null and v #>> '{previa,confirmacao}' is distinct from p_corpo ->> 'confirmacao' then v_estado := 'previa_mudou'; end if;
  end if;
  if v_estado is not null then
    insert into privado.equipe_acao (usuario_id, chave, ocorrencia_id, acao, recusa) values (p_conta, v_chave, v_oc, 'ocultar', v_estado);
    return privado.equipe_recusa_com_caso(v_oc, p_conta, v_estado);
  end if;

  v_frase := privado.conferir_motivo_da_decisao(p_corpo ->> 'frase', array[v_oc]);
  v := case p_corpo ->> 'o_que' when 'vaga' then privado.operacao_moderar_conteudo(v_vaga, 'ocultar', v_frase, p_conta)
                                else privado.operacao_moderar_texto(v_vaga, 'ocultar', v_frase, p_conta) end;
  v_retirada := (v ->> 'ocorrencia_id')::uuid;
  -- A retirada é desta denúncia: fica ligada a ela, e a regra escolhida, gravada.
  insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada) values (v_oc, v_retirada) on conflict do nothing;
  perform privado.operacao_gravar_regra(v_retirada, case when v_regra like 'termos\_%' then 'termos' else v_regra end, p_conta);
  if v_regra like 'termos\_%' then
    update privado.regra_da_decisao r set conduta = v_regra where r.ocorrencia_id = v_retirada;
  end if;
  v_feito := jsonb_build_object('feito_em', privado.agora(), 'envio', 'a_mao', 'emails', '[]'::jsonb,
                                'vaga', v_vaga, 'o_que', p_corpo ->> 'o_que');
  insert into privado.equipe_acao (usuario_id, chave, ocorrencia_id, acao, resultado) values (p_conta, v_chave, v_oc, 'ocultar', v_feito);
  perform privado.equipe_mexeu(v_oc);
  return privado.equipe_ok((v_feito - 'vaga' - 'o_que') || jsonb_build_object('caso', privado.equipe_visao(v_oc, p_conta, null)));
end $$;

-- ── 6. Reexibir ───────────────────────────────────────────────────────────────
create function privado.equipe_previa_de_reexibir(p_oc uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v        public.vaga%rowtype;
  v_vaga   uuid := (p_corpo ->> 'vaga')::uuid;
  v_oque   text := p_corpo ->> 'o_que';
  v_previa jsonb;
begin
  if v_oque not in ('vaga', 'texto') then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'campo_invalido', 'o_que'));
  end if;
  if length(btrim(p_corpo ->> 'por_que')) < 10 then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'justificativa_insuficiente'));
  end if;
  if length(p_corpo ->> 'por_que') > 500 then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'campo_invalido', 'por_que'));
  end if;
  -- Só o que está na lista `ocultado` do caso.
  if not exists (select 1 from jsonb_array_elements(privado.equipe_ocultado(p_oc)) x
                  where (x ->> 'vaga')::uuid = v_vaga and x ->> 'o_que' = v_oque) then
    return jsonb_build_object('estado', 'nao_oculto');
  end if;
  select * into v from public.vaga g where g.id = v_vaga;
  -- O texto que uma denúncia urgente mantém escondido não volta por aqui.
  if v_oque = 'texto' and exists (select 1 from privado.conteudo_escondido e
                                   where e.conteudo = 'texto_vaga' and e.referencia = v_vaga and e.devolvido_em is null and e.original ? 'texto') then
    return jsonb_build_object('estado', 'conteudo_em_denuncia');
  end if;
  v_previa := jsonb_build_object(
    'o_que', v_oque,
    'vaga', jsonb_build_object(
      'id', v.id, 'funcao', (select f.nome from public.funcao f where f.id = v.funcao_id), 'inicio', v.inicio_em,
      'confirmados', (select count(*) from public.posicao p where p.vaga_id = v.id and p.estado in ('confirmada', 'cumprida')),
      'candidaturas_pendentes', (select count(*) from public.candidatura c join public.posicao p on p.id = c.posicao_id
                                  where p.vaga_id = v.id and c.estado = 'pendente')),
    'oferece_de_novo', v_oque = 'vaga' and v.estado = 'publicada' and v.inicio_em > privado.agora(),
    'envio', 'a_mao',
    'cancela_primeiro', false,
    'emails', '[]'::jsonb);
  return jsonb_build_object('previa', v_previa || jsonb_build_object('confirmacao',
    md5(jsonb_build_array('reexibir', p_oc, v_previa, p_corpo ->> 'por_que')::text)));
end $$;

create function privado.equipe_reexibir_conferir(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v    jsonb;
  v_oc uuid;
begin
  v := privado.equipe_porta_do_caso(p_conta, p_sessao, p_corpo, '{id,versao,vaga,o_que,por_que}');
  if v is not null then return v; end if;
  if not privado.equipe_e_uuid(p_corpo ->> 'vaga') then return privado.equipe_recusa(422, 'campo_invalido', 'vaga'); end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  if (select k.encerrado_em from privado.equipe_dados_do_caso(v_oc) k) is not null then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_encerrado');
  end if;
  if (select d.com from privado.equipe_dono(v_oc) d) is distinct from p_conta then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_nao_esta_com_voce');
  end if;
  if p_corpo ->> 'versao' is distinct from privado.equipe_versao(v_oc) then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_mudou');
  end if;
  v := privado.equipe_previa_de_reexibir(v_oc, p_corpo);
  if v ? 'recusa' then return v -> 'recusa'; end if;
  if v ? 'estado' then return privado.equipe_recusa_com_caso(v_oc, p_conta, v ->> 'estado'); end if;
  return privado.equipe_ok(v -> 'previa');
end $$;

create function privado.equipe_reexibir(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v        jsonb;
  v_oc     uuid;
  v_chave  uuid;
  v_vaga   uuid;
  v_estado text;
  v_feito  jsonb;
begin
  v := privado.equipe_porta(p_conta, p_sessao, true, true);
  v := coalesce(v, privado.equipe_campos(p_corpo, '{id,versao,chave,confirmacao,vaga,o_que,por_que}'));
  if v is not null then return v; end if;
  if not privado.equipe_e_uuid(p_corpo ->> 'id') then return privado.equipe_recusa(422, 'campo_invalido', 'id'); end if;
  if not privado.equipe_e_uuid(p_corpo ->> 'chave') then return privado.equipe_recusa(422, 'campo_invalido', 'chave'); end if;
  if not privado.equipe_e_uuid(p_corpo ->> 'vaga') then return privado.equipe_recusa(422, 'campo_invalido', 'vaga'); end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  v_chave := (p_corpo ->> 'chave')::uuid;
  v_vaga := (p_corpo ->> 'vaga')::uuid;
  if not privado.equipe_visivel(v_oc, p_conta) then return privado.equipe_recusa(404, 'nao_encontrado'); end if;
  v_estado := privado.equipe_travar_para_agir(v_oc, p_conta, v_vaga);
  v := privado.equipe_acao_repetida(v_oc, p_conta, v_chave, 'reexibir');
  if v is not null then return v; end if;
  if v_estado is null and p_corpo ->> 'versao' is distinct from privado.equipe_versao(v_oc) then v_estado := 'caso_mudou'; end if;
  if v_estado is null then
    v := privado.equipe_previa_de_reexibir(v_oc, p_corpo);
    if v ? 'recusa' then return v -> 'recusa'; end if;
    v_estado := v ->> 'estado';
    if v_estado is null and v #>> '{previa,confirmacao}' is distinct from p_corpo ->> 'confirmacao' then v_estado := 'previa_mudou'; end if;
  end if;
  if v_estado is not null then
    insert into privado.equipe_acao (usuario_id, chave, ocorrencia_id, acao, recusa) values (p_conta, v_chave, v_oc, 'reexibir', v_estado);
    return privado.equipe_recusa_com_caso(v_oc, p_conta, v_estado);
  end if;

  if p_corpo ->> 'o_que' = 'vaga' then
    perform privado.operacao_moderar_conteudo(v_vaga, 'reexibir', btrim(p_corpo ->> 'por_que'), p_conta);
  else
    perform privado.operacao_moderar_texto(v_vaga, 'reexibir', btrim(p_corpo ->> 'por_que'), p_conta);
  end if;
  v_feito := jsonb_build_object('feito_em', privado.agora(), 'envio', 'a_mao', 'emails', '[]'::jsonb,
                                'vaga', v_vaga, 'o_que', p_corpo ->> 'o_que');
  insert into privado.equipe_acao (usuario_id, chave, ocorrencia_id, acao, resultado) values (p_conta, v_chave, v_oc, 'reexibir', v_feito);
  perform privado.equipe_mexeu(v_oc);
  return privado.equipe_ok((v_feito - 'vaga' - 'o_que') || jsonb_build_object('caso', privado.equipe_visao(v_oc, p_conta, null)));
end $$;

-- ── 7. Separar ────────────────────────────────────────────────────────────────
-- O conteúdo que a separação tira do ar; nulo quando a denúncia não diz qual é.
create function privado.equipe_previa_de_separar(p_oc uuid, p_conta uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  o        public.ocorrencia%rowtype;
  v_tipo   text;
  v_ref    uuid;
  v_previa jsonb;
begin
  select * into o from public.ocorrencia x where x.id = p_oc;
  if o.tipo <> 'denuncia' then return jsonb_build_object('estado', 'acao_nao_cabe'); end if;
  if length(btrim(p_corpo ->> 'o_que_viu')) < 10 then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'justificativa_insuficiente'));
  end if;
  if length(p_corpo ->> 'o_que_viu') > 500 then
    return jsonb_build_object('recusa', privado.equipe_recusa(422, 'campo_invalido', 'o_que_viu'));
  end if;
  select c.conteudo, c.referencia into v_tipo, v_ref from privado.conteudo_da_denuncia(p_oc) c;
  v_tipo := coalesce(v_tipo, (select nullif(d.conteudo, 'nenhum') from privado.denuncia_detalhe d where d.ocorrencia_id = p_oc),
                     case when o.midia_id is not null then 'foto_perfil' end);
  -- Separar leva todos os casos do mesmo conteúdo: quem é parte de qualquer um deles não faz. A recusa não diz por quê.
  if v_ref is not null and exists (
       select 1 from public.ocorrencia x cross join lateral privado.conteudo_da_denuncia(x.id) c
        where x.tipo = 'denuncia' and c.conteudo = v_tipo and c.referencia = v_ref and x.id <> p_oc
          and privado.equipe_e_parte(x.id, p_conta)) then
    return jsonb_build_object('estado', 'acao_nao_cabe');
  end if;
  v_previa := jsonb_build_object('sai_do_ar', v_tipo, 'envio', 'a_mao', 'emails', '[]'::jsonb);
  return jsonb_build_object('previa', v_previa || jsonb_build_object('confirmacao',
    md5(jsonb_build_array('separar', p_oc, v_previa, p_corpo ->> 'o_que_viu')::text)), 'conteudo', v_tipo, 'referencia', v_ref);
end $$;

create function privado.equipe_separar_conferir(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v    jsonb;
  v_oc uuid;
begin
  v := privado.equipe_porta_do_caso(p_conta, p_sessao, p_corpo, '{id,versao,o_que_viu}');
  if v is not null then return v; end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  if (select k.encerrado_em from privado.equipe_dados_do_caso(v_oc) k) is not null then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_encerrado');
  end if;
  if (select d.com from privado.equipe_dono(v_oc) d) is distinct from p_conta then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_nao_esta_com_voce');
  end if;
  if p_corpo ->> 'versao' is distinct from privado.equipe_versao(v_oc) then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_mudou');
  end if;
  v := privado.equipe_previa_de_separar(v_oc, p_conta, p_corpo);
  if v ? 'recusa' then return v -> 'recusa'; end if;
  if v ? 'estado' then return privado.equipe_recusa_com_caso(v_oc, p_conta, v ->> 'estado'); end if;
  return privado.equipe_ok(v -> 'previa');
end $$;

create function privado.equipe_separar(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v        jsonb;
  v_oc     uuid;
  v_chave  uuid;
  v_estado text;
  v_previa jsonb;
  v_feito  jsonb;
begin
  v := privado.equipe_porta(p_conta, p_sessao, true, true);
  v := coalesce(v, privado.equipe_campos(p_corpo, '{id,versao,chave,confirmacao,o_que_viu}'));
  if v is not null then return v; end if;
  if not privado.equipe_e_uuid(p_corpo ->> 'id') then return privado.equipe_recusa(422, 'campo_invalido', 'id'); end if;
  if not privado.equipe_e_uuid(p_corpo ->> 'chave') then return privado.equipe_recusa(422, 'campo_invalido', 'chave'); end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  v_chave := (p_corpo ->> 'chave')::uuid;
  -- A repetição do mesmo envio é reconhecida antes: o caso separado não existe mais para ninguém na área.
  if exists (select 1 from privado.equipe_acao a where a.usuario_id = p_conta and a.chave = v_chave) then
    return privado.equipe_acao_repetida(v_oc, p_conta, v_chave, 'separar');
  end if;
  if not privado.equipe_visivel(v_oc, p_conta) then return privado.equipe_recusa(404, 'nao_encontrado'); end if;
  -- A trava do conteúdo vem antes da ocorrência, como em quem decide.
  v_previa := privado.equipe_previa_de_separar(v_oc, p_conta, p_corpo);
  if v_previa ->> 'referencia' is not null then
    perform privado.travar_conteudo(v_previa ->> 'conteudo', (v_previa ->> 'referencia')::uuid);
  end if;
  v_estado := privado.equipe_travar_para_agir(v_oc, p_conta, null);
  v := privado.equipe_acao_repetida(v_oc, p_conta, v_chave, 'separar');
  if v is not null then return v; end if;
  if v_estado is null and p_corpo ->> 'versao' is distinct from privado.equipe_versao(v_oc) then v_estado := 'caso_mudou'; end if;
  if v_estado is null then
    v := privado.equipe_previa_de_separar(v_oc, p_conta, p_corpo);
    if v ? 'recusa' then return v -> 'recusa'; end if;
    v_estado := v ->> 'estado';
    if v_estado is null and v #>> '{previa,confirmacao}' is distinct from p_corpo ->> 'confirmacao' then v_estado := 'previa_mudou'; end if;
  end if;
  if v_estado is not null then
    insert into privado.equipe_acao (usuario_id, chave, ocorrencia_id, acao, recusa) values (p_conta, v_chave, v_oc, 'separar', v_estado);
    return privado.equipe_recusa_com_caso(v_oc, p_conta, v_estado);
  end if;

  perform privado.operacao_separar_denuncia(v_oc, btrim(p_corpo ->> 'o_que_viu'), p_conta, true);
  -- Caso de criança ou adolescente: a quem publicou nada fica nem esperando na fila, nem o que já estava lá. O envio também
  -- recusa o que é de caso separado, mas a segurança não depende dele. O alerta à equipe é de outro tipo e fica.
  perform pgmq.delete('email', q.msg_id)
     from privado.denuncia_detalhe d join pgmq.q_email q on q.message ->> 'escondido_id' = d.escondido_id::text
    where d.ocorrencia_id = v_oc and q.message ->> 'tipo' in ('conteudo_escondido', 'decisao_conteudo');
  v_feito := jsonb_build_object('separado_em', privado.agora(), 'conteudo_oculto', privado.denuncia_esconde(v_oc));
  insert into privado.equipe_acao (usuario_id, chave, ocorrencia_id, acao, resultado) values (p_conta, v_chave, v_oc, 'separar', v_feito);
  perform privado.equipe_mexeu(v_oc);
  return privado.equipe_ok(v_feito);
end $$;

-- ── 8. As vagas do estabelecimento, quando o caso não diz qual ────────────────
create function privado.equipe_vagas(p_conta uuid, p_sessao uuid, p_corpo jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v    jsonb;
  v_oc uuid;
  o    public.ocorrencia%rowtype;
begin
  v := privado.equipe_porta_do_caso(p_conta, p_sessao, p_corpo, '{id}');
  if v is not null then return v; end if;
  v_oc := (p_corpo ->> 'id')::uuid;
  select * into o from public.ocorrencia x where x.id = v_oc;
  if o.resolvido_em is not null then return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_encerrado'); end if;
  if (select d.com from privado.equipe_dono(v_oc) d) is distinct from p_conta then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'caso_nao_esta_com_voce');
  end if;
  if o.tipo <> 'denuncia' or o.estabelecimento_id is null or privado.equipe_vaga_do_caso(v_oc) is not null then
    return privado.equipe_recusa_com_caso(v_oc, p_conta, 'acao_nao_cabe');
  end if;
  perform privado.equipe_registrar(v_oc, p_conta, 'ver_vagas');
  return privado.equipe_ok(jsonb_build_object('vagas', coalesce((
    select jsonb_agg(jsonb_build_object('id', g.id, 'funcao', f.nome, 'inicio', g.inicio_em, 'observacoes', g.observacoes)
                     order by g.inicio_em, g.id)
      from public.vaga g join public.funcao f on f.id = g.funcao_id
     where g.estabelecimento_id = o.estabelecimento_id
       -- Ainda há o que tirar do ar: a vaga inteira ou só o texto.
       and ((g.estado in ('publicada', 'preenchida') and not privado.vaga_oculta(g.id)) or not privado.texto_da_vaga_oculto(g.id))),
    '[]'::jsonb)));
end $$;

-- ── 9. Permissões ─────────────────────────────────────────────────────────────
do $permissoes$
declare
  f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname like 'equipe\_%' loop
    execute format('revoke execute on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $permissoes$;
