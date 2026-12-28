-- Volta de 20261225407000 (desfazer a decisão da reanálise).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-reanalise-desfeita.sql
--
-- Tira o comando e o pedido de e-mail dele, e a contestação aceita volta às conferências de 20261225401000. Roda antes de
-- voltar-contestacao-aceita.sql. Nada do que foi desfeito muda: a decisão continua "manter", e o registro do que valia antes
-- continua guardado, na coluna e no registro da equipe. Recusa com e-mail dela na fila. Sem BEGIN nem COMMIT aqui: quem roda abre a
-- transação (-1).

set local lock_timeout = '2s';

lock table privado.conteudo_escondido in share mode;

do $volta$
declare
  r     record;
  v_def text;
begin
  if exists (select 1 from pgmq.q_email q where q.message ->> 'tipo' = 'decisao_desfeita') then
    raise exception 'há e-mail da decisão desfeita na fila: espere sair';
  end if;
  -- Os mesmos trechos da migração, ao contrário.
  for r in select * from (values
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$if p_tipo = 'decisao_desfeita' then
    return privado.reservar_aviso_desfeito(p_id);
  end if;
  if p_tipo = 'ma_fe' then$a$,
     $b$if p_tipo = 'ma_fe' then$b$),
    ('privado.registrar_email_da_decisao(text,uuid)',
     $a$when 'pedido_de_dado' then null;
    when 'decisao_desfeita' then update privado.aviso_da_reanalise_desfeita a set enviado_em = coalesce(a.enviado_em, privado.agora()) where a.id = p_id;$a$,
     $b$when 'pedido_de_dado' then null;$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception '% não está como se esperava', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $volta$;

-- O texto de 20261225401000.
create or replace function privado.aceitar_contestacao(p_ocorrencia uuid, p_regra text, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_regra  text := btrim(p_regra);
  v_motivo text;
  v_e      privado.conteudo_escondido%rowtype;
begin
  perform privado.exigir_equipe_sem_relacao(p_operador, p_ocorrencia);
  if v_regra is null or v_regra not in ('ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro') then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  v_motivo := privado.conferir_motivo_da_decisao(p_motivo, array[p_ocorrencia]);
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = p_ocorrencia for no key update of e;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = p_ocorrencia::text
     order by e.escondido_em desc limit 1 for no key update;
  end if;
  if v_e.id is null or v_e.decisao is distinct from 'manter'
     or v_e.nao_voltou is null and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then
    perform public.erro(409, 'sem_retirada_para_contestar');
  end if;
  if privado.conteudo_separado(v_e.id)
     or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio')) then
    perform public.erro(409, 'caso_separado');
  end if;
  if not privado.contestacao_pendente(v_e.id) then
    perform public.erro(409, 'sem_contestacao_aberta');
  end if;
  -- A decisão anterior não tem mais o que mandar: um pedido dela ainda na fila se arquiva.
  update privado.conteudo_escondido c
     set decisao = 'retirar', regra_aplicada = v_regra, decisao_motivo = v_motivo, decidido_em = privado.agora(), decidido_por = p_operador,
         motivo_publico = false, email_decisao_em = coalesce(c.email_decisao_em, privado.agora()), aviso_de_apagamento_em = null,
         reanalise_em = privado.agora(), email_reanalise_em = null, email_reanalise_reservado_ate = null,
         nao_voltou = c.nao_voltou - 'passou_em', original = c.original - 'passou_em'
   where c.id = v_e.id;
  update privado.contestacao_da_retirada c set respondida_em = privado.agora(), respondida_por = p_operador
   where c.escondido_id = v_e.id and c.respondida_em is null;
  if v_e.conteudo <> 'nome' then
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_reanalise', 'escondido_id', v_e.id));
  end if;
  perform privado.equipe_registrar(p_ocorrencia, p_operador, 'contestacao_aceita', v_motivo);
  return jsonb_build_object('ocorrencia_id', p_ocorrencia, 'escondido_id', v_e.id, 'decisao', 'retirar', 'regra', v_regra,
           'guardado_ate_pelo_menos', privado.agora() + interval '6 months', 'email_a_mao', v_e.conteudo = 'nome');
end $$;

-- Sem o código da prévia, faz, mostra o que sairia e desfaz.
create or replace function privado.operacao_aceitar_contestacao(ocorrencia_id uuid, regra text, motivo text, operador_id uuid, confirmacao text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r      jsonb;
  v_codigo text;
begin
  begin
    v_r := privado.aceitar_contestacao(operacao_aceitar_contestacao.ocorrencia_id, operacao_aceitar_contestacao.regra,
                                       operacao_aceitar_contestacao.motivo, operacao_aceitar_contestacao.operador_id);
    v_r := v_r || jsonb_build_object('emails', coalesce(
      (select jsonb_build_array(d.dados || jsonb_build_object('lado', 'quem_publicou'))
         from (select privado.dados_do_email_da_reanalise((v_r ->> 'escondido_id')::uuid) as dados) d where d.dados is not null), '[]'));
    v_codigo := left(md5((v_r - 'guardado_ate_pelo_menos')::text), 8);
    if operacao_aceitar_contestacao.confirmacao is distinct from v_codigo then
      raise exception 'falta_confirmar' using errcode = 'FR002';
    end if;
  exception when sqlstate 'FR002' then
    return v_r || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end;
  return (v_r - 'emails') || jsonb_build_object('confirmada', true);
end $$;

drop function privado.operacao_desfazer_reanalise(uuid, text, uuid, text, text);
drop function privado.desfazer_reanalise(uuid, text, uuid, text);
drop function privado.avisar_reanalise_desfeita(uuid, boolean, timestamptz);
drop function privado.reservar_aviso_desfeito(uuid);
drop function privado.dados_do_aviso_desfeito(uuid);
drop function privado.original_apos_desfazer(uuid);
drop function privado.exigir_quem_julga_a_reanalise(uuid, uuid, uuid);
drop function privado.ja_decidiu_no_caso(uuid, uuid);
drop function privado.recusar_pelo_mesmo_conteudo(uuid);
drop function privado.exigir_sem_relacao_com_o_conteudo(uuid, uuid, uuid);
drop function privado.ordem_sobre_o_registro(uuid);
drop function privado.e_de_quem_publicou(uuid, uuid);
drop function privado.denuncias_abertas_do_conteudo(uuid);
drop function privado.denuncias_do_mesmo_conteudo(uuid);
drop table privado.aviso_da_reanalise_desfeita;

-- A lista de antes volta a valer para o que for gravado; as linhas já gravadas ficam.
alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida', 'ver_original', 'contestacao_aceita'))
  not valid;
