-- Volta de 20261225404000 (desfazer a decisão da reanálise).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-reanalise-desfeita.sql
--
-- Tira o comando e o pedido de e-mail dele. Nada do que foi desfeito muda: a decisão continua "manter", e o registro do que valia antes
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

drop function privado.operacao_desfazer_reanalise(uuid, text, uuid, text, text);
drop function privado.desfazer_reanalise(uuid, text, uuid, text);
drop function privado.avisar_reanalise_desfeita(uuid, boolean, timestamptz);
drop function privado.reservar_aviso_desfeito(uuid);
drop function privado.dados_do_aviso_desfeito(uuid);
drop function privado.original_apos_desfazer(uuid);
drop function privado.exigir_quem_julga_a_reanalise(uuid, uuid, uuid);
drop function privado.ja_decidiu_no_caso(uuid, uuid);
drop table privado.aviso_da_reanalise_desfeita;

-- A lista de antes volta a valer para o que for gravado; as linhas já gravadas ficam.
alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida', 'ver_original', 'contestacao_aceita'))
  not valid;
