-- Caso separado: os registros de acesso da conta de quem publicou ficam guardados (Lei 15.211/2025, art. 27, § 2º).
--   * Usa privado.registro_acesso_guarda, que já existe e exige data final: a rotina renova enquanto não houver validação e
--     encerra quando o caso é liberado. Validado, a guarda vai até o fim da guarda do caso.
--   * A referência é o protocolo, sem dizer o motivo. Esta guarda não segura sessões nem a trilha delas.
--   * Ninguém lê registro nenhum: a função só escreve a guarda.

alter table privado.registro_acesso_guarda add column so_registros boolean not null default false;
comment on column privado.registro_acesso_guarda.so_registros is
  'Segura só os registros de acesso. As sessões e a trilha delas seguem o prazo comum (só uma autoridade as segura).';

create function privado.cuidar_guarda_dos_registros()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_c     record;
  v_ate   timestamptz;
  v_total integer := 0;
begin
  for v_c in select o.id, coalesce(privado.quem_publicou(e.conteudo, e.referencia), o.usuario_id) as conta, privado.fim_da_guarda_menor(o.id) as fim
               from public.ocorrencia o
               join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
               left join privado.conteudo_escondido e on e.id = d.escondido_id
              where o.tipo = 'denuncia' and d.separada_em is not null loop
    continue when v_c.conta is null;
    -- Sem validação não há data certa: um ano adiante, renovado quando faltam seis meses.
    v_ate := coalesce((v_c.fim + 1)::timestamp at time zone 'America/Sao_Paulo', v_agora + interval '12 months');
    if not exists (select 1 from privado.registro_acesso_guarda g
                    where g.so_registros and g.referencia = v_c.id::text and g.usuario_id = v_c.conta) then
      continue when v_ate <= v_agora;
      insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia, so_registros)
      values (v_c.conta, v_agora, v_ate, v_c.id::text, true);
    else
      update privado.registro_acesso_guarda g set ate = greatest(v_ate, g.desde + interval '1 second')
       where g.so_registros and g.referencia = v_c.id::text and g.usuario_id = v_c.conta
         and case when v_c.fim is null then g.ate < v_agora + interval '6 months' else g.ate <> greatest(v_ate, g.desde + interval '1 second') end;
      continue when not found;
    end if;
    v_total := v_total + 1;
  end loop;

  -- O caso liberado (não é menor, ou sem indício e sem comunicação): a guarda acaba e vale o prazo comum.
  update privado.registro_acesso_guarda g set ate = greatest(v_agora, g.desde + interval '1 second')
   where g.so_registros and g.ate > v_agora
     and not exists (select 1 from privado.denuncia_detalhe d
                      where d.ocorrencia_id::text = g.referencia and d.separada_em is not null);
  return v_total;
end $$;
revoke execute on function privado.cuidar_guarda_dos_registros() from public, anon, authenticated;

-- Roda junto da vigilância do caso. As duas rotinas de sessão passam a ignorar esta guarda.
do $troca$
declare
  c_vez constant text := 'select count(*) into v_sem';
  c_de  constant text := 'from privado.registro_acesso_guarda g';
  t     text;
  v_def text;
begin
  v_def := pg_get_functiondef('privado.vigiar_guarda_menor()'::regprocedure);
  if length(v_def) - length(replace(v_def, c_vez, '')) <> length(c_vez) then
    raise exception 'vigiar_guarda_menor não está como se esperava';
  end if;
  execute replace(v_def, c_vez, E'perform privado.cuidar_guarda_dos_registros();\n  ' || c_vez);

  foreach t in array array['privado.limpar_trilha_e_sessoes_auth(integer,integer)', 'privado.apagar_marcas_de_sessao_encerrada(integer)'] loop
    v_def := pg_get_functiondef(t::regprocedure);
    if strpos(v_def, c_de) = 0 then
      raise exception '% não está como se esperava', t;
    end if;
    execute replace(v_def, c_de, 'from (select * from privado.registro_acesso_guarda where not so_registros) g');
  end loop;
end $troca$;
