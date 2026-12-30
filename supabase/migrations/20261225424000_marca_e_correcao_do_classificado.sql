-- Marca e correção do conteúdo classificado (20261225424000). A regra está no roteiro interno da equipe.
-- Vem depois de 20261225417000 e de 20261225422000.

-- ── 1. A proposta que espera outra pessoa ────────────────────────────────────
create table privado.proposta_de_correcao (
  alvo         uuid        primary key,
  para         text        not null,
  motivo       text        not null,
  proposto_por uuid        not null references public.usuario (id),
  proposto_em  timestamptz not null
);
comment on table privado.proposta_de_correcao is 'Correção de classificação ou de marca à espera de outra pessoa. A regra está no roteiro interno.';
alter table privado.proposta_de_correcao enable row level security;
revoke all on privado.proposta_de_correcao from public, anon, authenticated, service_role;

create function privado.marca_da_proposta(p_proposta privado.proposta_de_correcao)
returns text language sql immutable set search_path to '' as $$
  select md5(concat_ws('|', (p_proposta).alvo, (p_proposta).para, (p_proposta).motivo, (p_proposta).proposto_por,
                       extract(epoch from (p_proposta).proposto_em)))
$$;

-- Verdadeiro quando outra pessoa propôs a mesma coisa nos últimos 7 dias. Quem propõe e quem confirma não têm relação com
-- nenhum dos casos.
create function privado.confirmar_por_outra_pessoa(p_alvo uuid, p_para text, p_motivo text, p_operador uuid, p_casos uuid[])
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_p        privado.proposta_de_correcao%rowtype;
  v_sem      integer;
  v_quando   text;
  v_pendente boolean;
  v_vista    text := coalesce(current_setting('frila.proposta_vista', true), '');
begin
  perform privado.exigir_equipe_sem_relacao(p_operador, x.id) from unnest(p_casos) x (id);
  select count(*) into v_sem from unnest(p_casos) x (id)
   where not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = x.id);
  select * into v_p from privado.proposta_de_correcao p where p.alvo = p_alvo for update;
  v_pendente := found and v_p.proposto_por <> p_operador and v_p.proposto_em >= privado.agora() - interval '7 days';
  -- Quem usa o terminal diz qual proposta leu: se ela mudou enquanto esperava, nada vale.
  if v_vista <> '' and v_vista <> (case when v_pendente then privado.marca_da_proposta(v_p) else 'nenhuma' end) then
    perform public.erro(409, 'proposta_mudou');
  end if;
  if not v_pendente or v_p.para <> p_para then
    insert into privado.proposta_de_correcao as p (alvo, para, motivo, proposto_por, proposto_em)
    values (p_alvo, p_para, p_motivo, p_operador, privado.agora())
    on conflict (alvo) do update
      set para = excluded.para, motivo = excluded.motivo, proposto_por = excluded.proposto_por, proposto_em = excluded.proposto_em;
    insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
    values ('suporte', p_operador, 'Correção proposta para ' || p_para || ', item ' || p_alvo || ': ' || p_motivo,
            privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
    raise notice 'Proposta registrada, vale 7 dias. Nada muda até outra pessoa, sem relação com o caso, rodar o mesmo comando com o motivo dela. Denúncias deste conteúdo sem marca: %.', v_sem;
    return false;
  end if;
  perform privado.exigir_equipe_sem_relacao(v_p.proposto_por, x.id) from unnest(p_casos) x (id);
  delete from privado.proposta_de_correcao p where p.alvo = p_alvo;
  v_quando := to_char(v_p.proposto_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI');
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', p_operador, 'Correção confirmada para ' || p_para || ', item ' || p_alvo || '. Proposta por ' || v_p.proposto_por
            || ' em ' || v_quando || ': ' || v_p.motivo || '. Denúncias do conteúdo sem marca: ' || v_sem || '.',
          privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
  raise notice 'Confirmada a proposta de %, de %: %. Denúncias deste conteúdo sem marca: %.', v_p.proposto_por, v_quando, v_p.motivo, v_sem;
  return true;
end $$;

-- ── 2. Os casos de um conteúdo ───────────────────────────────────────────────
create function privado.casos_da_retirada(p_retirada uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select d.ocorrencia_id from privado.denuncia_detalhe d where d.escondido_id = p_retirada
  union
  select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = p_retirada
  union
  select c.ocorrencia_id from privado.retiradas() x
    cross join lateral privado.casos_do_classificado(x.conteudo, privado.alvo_da_guarda(x.conteudo, x.retirada, x.referencia)) c
   where x.retirada = p_retirada
$$;

create function privado.retiradas_por_tras_do_caso(p_ocorrencia uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select d.escondido_id from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id and e.decisao = 'retirar'
   where d.ocorrencia_id = p_ocorrencia
  union
  select x.id from privado.retiradas_ligadas(p_ocorrencia) x (id)
  union
  select f.retirada_id from public.ocorrencia o join privado.decisao_da_foto f on f.midia_id = o.midia_id
   where o.id = p_ocorrencia and f.situacao = 'retirado' and f.escondido_id is null
$$;

-- Todos os casos de qualquer conteúdo ligado a este: é sobre eles que se confere a relação de quem age.
create function privado.casos_ligados(p_ocorrencia uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select c.id from privado.casos_do_conteudo(p_ocorrencia) c (id)
  union
  select c.id from privado.retiradas_por_tras_do_caso(p_ocorrencia) r (retirada) cross join lateral privado.casos_da_retirada(r.retirada) c (id)
  union
  select irmao.id from public.ocorrencia o join public.ocorrencia irmao on irmao.midia_id = o.midia_id and irmao.tipo = 'denuncia'
   where o.id = p_ocorrencia
$$;

-- Os casos cujo aviso é solto de uma vez.
create function privado.casos_que_soltam_juntos(p_ocorrencia uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select c.id from privado.casos_do_conteudo(p_ocorrencia) c (id)
  union
  select o.id from privado.denuncia_detalhe meu
    join public.ocorrencia m on m.id = meu.ocorrencia_id
    join public.ocorrencia o on o.tipo = 'denuncia' and o.id <> m.id
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where meu.ocorrencia_id = p_ocorrencia and meu.escondido_id is null and d.escondido_id is null and d.separada_em is not null
     and (o.midia_id = m.midia_id
          or exists (select 1 from privado.retirada_ligada_a_denuncia a
                       join privado.retirada_ligada_a_denuncia b on b.retirada = a.retirada
                      where a.ocorrencia_id = m.id and b.ocorrencia_id = o.id))
$$;

-- ── 3. A marca em conteúdo que já saiu ───────────────────────────────────────
create function privado.conteudo_ja_fora(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                  where d.ocorrencia_id = p_ocorrencia and e.decisao = 'retirar' and e.devolvido_em is null)
      or exists (select 1 from public.ocorrencia o join privado.decisao_da_foto f on f.midia_id = o.midia_id
                  where o.id = p_ocorrencia and f.situacao = 'retirado')
      or exists (select 1 from privado.retirada_ligada_a_denuncia l join privado.regra_da_decisao r on r.ocorrencia_id = l.retirada
                  join public.ocorrencia o on o.id = r.ocorrencia_id and o.tipo = 'suporte'
                  where l.ocorrencia_id = p_ocorrencia
                    and not exists (select 1 from privado.devolucao_da_retirada v where v.retirada_id = l.retirada))
$$;

-- Só a classificação: a decisão, a data e os e-mails dela ficam como estão.
create function privado.classificar_sem_refazer(p_ocorrencia uuid, p_operador uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  r   uuid;
  v_n integer := 0;
begin
  perform privado.ligar_denuncia(p_ocorrencia);
  perform set_config('frila.troca_de_classificacao', 'correcao', true);
  for r in
    select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia and d.escondido_id is not null
    union
    select x.retirada from privado.retiradas_ligadas(p_ocorrencia) x (retirada)
  loop
    perform privado.gravar_classificacao(r, 'crianca', p_operador);
    v_n := v_n + 1;
  end loop;
  perform set_config('frila.troca_de_classificacao', '', true);
  if v_n = 0 then
    perform public.erro(409, 'sem_texto_aprovado');
  end if;
end $$;

create function privado.caso_de_crianca_ja_decidido(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                  where d.ocorrencia_id = p_ocorrencia and e.decisao is not null
                    and (e.classificacao = 'crianca'
                         or e.classificacao is null and e.decisao = 'retirar' and e.regra_aplicada = 'crianca'))
      or privado.conteudo_ja_fora(p_ocorrencia)
         and exists (select 1 from privado.retiradas() t
                      where t.retirada in (select privado.retiradas_por_tras_do_caso(p_ocorrencia)) and t.classificacao = 'crianca')
$$;

create function privado.sem_regra_violada(p_retirada uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.retiradas() t where t.retirada = p_retirada and t.classificacao = 'pendente')
     and exists (select 1 from public.ocorrencia o
                  where o.tipo = 'suporte' and o.resultado = 'Registro interno da Equipe Frila.'
                    and o.motivo like 'Classificação corrigida de crianca para nenhuma, retirada ' || p_retirada || ':%')
$$;

-- Sair de "crianca" pede duas pessoas, e não se faz com indício em nenhum caso do conteúdo.
create function privado.confirmar_a_correcao(p_retirada uuid, p_regra text, p_motivo text, p_operador uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_casos uuid[];
begin
  v_casos := array(select privado.casos_da_retirada(p_retirada));
  -- O conteúdo já está travado; depois as denúncias e as marcas, na ordem de todos.
  perform 1 from public.ocorrencia o where o.id = any (v_casos) order by o.id for no key update;
  perform 1 from privado.guarda_menor g where g.ocorrencia_id = any (v_casos) order by g.ocorrencia_id for no key update;
  if exists (select 1 from privado.guarda_menor g
              where g.ocorrencia_id = any (v_casos) and (g.marca = 'indicio' or g.comunicado_em is not null)) then
    perform public.erro(409, 'caso_com_indicio', 'retirada');
  end if;
  if not privado.confirmar_por_outra_pessoa(p_retirada, p_regra, p_motivo, p_operador, v_casos) then
    return false;
  end if;
  -- A marca que a correção desfaz passa a "não é menor", com o histórico.
  update privado.guarda_menor g
     set marca = 'nao_menor', historico = g.historico || (to_jsonb(g) - 'historico' - 'ocorrencia_id'),
         marcado_por = p_operador, marcado_em = privado.agora(), motivo = p_motivo, aviso_decisao = null,
         aviso_decidido_em = null, aviso_decidido_por = null
   where g.ocorrencia_id = any (v_casos) and g.marca = 'sem_indicio';
  return true;
end $$;

-- ── As travas ────────────────────────────────────────────────────────────────
-- Quem grava a marca ou a proposta trava sempre nesta ordem, e relê depois de travar: conteúdo, denúncia, marca, proposta.
create function privado.travar_as_marcas(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform 1 from privado.guarda_menor g where g.ocorrencia_id in (select privado.casos_ligados(p_ocorrencia))
   order by g.ocorrencia_id for no key update;
end $$;

-- O conteúdo do caso. O nome é da conta ou da casa: a trava é a da linha dela, como em quem troca o nome.
create function privado.travar_o_conteudo_do_caso(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_nome   uuid;
  v_e_nome boolean := exists (select 1 from privado.conteudo_da_denuncia(p_ocorrencia) c where c.conteudo = 'nome');
begin
  select coalesce((select c.referencia from privado.conteudo_da_denuncia(p_ocorrencia) c where c.conteudo = 'nome'),
                  (select e.referencia from privado.conteudo_escondido e
                    where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = p_ocorrencia::text
                    order by e.escondido_em desc limit 1)) into v_nome;
  if v_nome is not null then
    perform 1 from public.usuario u where u.id = v_nome for no key update;
    perform 1 from public.estabelecimento c where c.id = v_nome for no key update;
  end if;
  if not v_e_nome then
    perform privado.travar_vagas_da_denuncia(p_ocorrencia);
    perform privado.travar_conteudo_de(p_ocorrencia);
  end if;
end $$;

create function privado.travar_o_caso(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.travar_o_conteudo_do_caso(p_ocorrencia);
  perform 1 from public.ocorrencia o where o.id = p_ocorrencia for no key update;
  perform privado.travar_as_marcas(p_ocorrencia);
end $$;

-- A comunicação já feita não se perde: se a marca de indício foi baixada antes de o registro chegar, ela volta, e o caso
-- volta a ficar separado.
create function privado.refazer_o_indicio(p_ocorrencia uuid, p_operador uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  update privado.guarda_menor g
     set marca = 'indicio', historico = g.historico || (to_jsonb(g) - 'historico' - 'ocorrencia_id'),
         marcado_por = p_operador, marcado_em = privado.agora(), motivo = 'Marca refeita pelo registro da comunicação.',
         aviso_decisao = null, aviso_decidido_em = null, aviso_decidido_por = null
   where g.ocorrencia_id = p_ocorrencia and g.marca <> 'indicio' and g.historico @> '[{"marca": "indicio"}]'::jsonb;
  if found and not privado.denuncia_separada(p_ocorrencia) then
    perform privado.operacao_separar_denuncia(p_ocorrencia, 'Separado de novo pelo registro da comunicação.', p_operador, true);
  end if;
end $$;

-- A proposta à espera, para quem vai confirmar ler antes. Quem pede é conferido como o comando confere, e só então há texto:
-- a recusa é a mesma haja proposta ou não.
create function privado.ver_proposta_de_correcao(p_item uuid, p_operador uuid)
returns table (vista text, texto text) language plpgsql security definer set search_path to '' as $$
declare
  v_casos uuid[];
begin
  if exists (select 1 from public.ocorrencia o where o.id = p_item and o.tipo = 'denuncia') then
    v_casos := array(select privado.casos_ligados(p_item));
  else
    v_casos := array(select privado.casos_da_retirada(p_item));
  end if;
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(p_operador, x.id) from unnest(v_casos) x (id);
  -- Nem quem publicou.
  perform privado.operacao_exigir_operador(p_operador,
      case t.tipo when 'equipe' then (select o.usuario_id from public.ocorrencia o where o.id = t.retirada)
                  when 'foto' then (select m.dono_usuario_id from privado.midia m where m.id = t.referencia)
                  else privado.quem_publicou(t.conteudo, t.referencia) end)
     from privado.retiradas() t
    where t.retirada = p_item
       or t.retirada in (select r.id from unnest(v_casos) x (id) cross join lateral privado.retiradas_por_tras_do_caso(x.id) r (id));
  return query
    select privado.marca_da_proposta(p),
           'Há uma proposta de ' || u.nome || ' (' || u.id || '), de '
             || to_char(p.proposto_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') || ', para ' || p.para || ': ' || p.motivo
      from privado.proposta_de_correcao p join public.usuario u on u.id = p.proposto_por
     where p.alvo = p_item and p.proposto_por <> p_operador and p.proposto_em >= privado.agora() - interval '7 days';
end $$;

-- Uma marca "há indício", venha de onde vier, desfaz o que estava proposto sobre o mesmo conteúdo.
create function privado.derrubar_propostas_do_conteudo()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_casos     uuid[];
  v_retiradas uuid[];
  v_midias    uuid[];
begin
  v_casos := array(select privado.casos_ligados(new.ocorrencia_id));
  v_retiradas := array(select r.id from unnest(v_casos) x (id) cross join lateral privado.retiradas_por_tras_do_caso(x.id) r (id));
  v_midias := array(select o.midia_id from public.ocorrencia o where o.id = any (v_casos) and o.midia_id is not null);
  delete from privado.proposta_de_correcao p
   where p.alvo = any (v_casos) or p.alvo = any (v_retiradas)
      or exists (select 1 from privado.casos_da_retirada(p.alvo) c (id) where c.id = any (v_casos))
      or exists (select 1 from privado.retiradas() t
                  where t.retirada = p.alvo and t.conteudo = 'foto_perfil' and t.referencia = any (v_midias));
  return null;
end $$;
create trigger marca_desfaz_proposta after insert or update of marca, comunicado_em on privado.guarda_menor
  for each row when (new.marca = 'indicio') execute function privado.derrubar_propostas_do_conteudo();

-- ── 4. Os comandos ───────────────────────────────────────────────────────────
do $marca$
declare
  r        record;
  v_funcao text;
  v_def    text;
begin
  for r in select * from (values
    ('privado.travar_retirada(uuid,uuid)',
     $a$if privado.retirada_separada(p_retirada) then$a$,
     $b$if privado.retirada_separada(p_retirada)
     and not (v.classificacao = 'crianca' and coalesce(current_setting('frila.corrigindo', true), '') = p_retirada::text) then$b$),
    ('privado.operacao_liberar_com_regra(uuid,text,uuid,text)',
     'perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);',
     E'perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);\n'
     || E'  if v_regra = ''crianca'' and exists (select 1 from privado.casos_do_conteudo(v_id) c (id)\n'
     || E'                                       join privado.guarda_menor g on g.ocorrencia_id = c.id where g.marca = ''nao_menor'') then\n'
     || E'    perform public.erro(409, ''marca_nao_menor'', ''regra'');\n  end if;'),
    ('privado.operacao_liberar_com_regra(uuid,text,uuid,text)',
     E'if cardinality(v_alvos) > 0 then\n      perform public.erro(409, ''ha_retirada'', ''regra'');',
     E'if exists (select 1 from unnest(v_alvos) a (id) where not privado.sem_regra_violada(a.id)) then\n      perform public.erro(409, ''ha_retirada'', ''regra'');'),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $a$v_antes := privado.travar_retirada(v_id, operacao_corrigir_classificacao.operador_id);$a$,
     $b$perform set_config('frila.corrigindo', v_id::text, true);
  v_antes := privado.travar_retirada(v_id, operacao_corrigir_classificacao.operador_id);
  perform set_config('frila.corrigindo', '', true);$b$),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $a$operacao_corrigir_classificacao.regra <> 'termos'$a$,
     $b$operacao_corrigir_classificacao.regra not in ('termos', 'nenhuma')$b$),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $a$perform set_config('frila.troca_de_classificacao', 'correcao', true);$a$,
     $b$if operacao_corrigir_classificacao.regra = 'nenhuma' and v_antes is distinct from 'crianca' then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if v_antes = 'crianca' and not privado.confirmar_a_correcao(v_id, operacao_corrigir_classificacao.regra, v_motivo,
                                                              operacao_corrigir_classificacao.operador_id) then
    return false;
  end if;
  if operacao_corrigir_classificacao.regra = 'nenhuma' then
    raise notice 'Sem regra violada: a volta ao ar é pelo devolver.';
  end if;
  perform set_config('frila.troca_de_classificacao', 'correcao', true);$b$),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     'privado.gravar_classificacao(v_id, operacao_corrigir_classificacao.regra,',
     'privado.gravar_classificacao(v_id, case when operacao_corrigir_classificacao.regra = ''nenhuma'' then ''pendente'' else operacao_corrigir_classificacao.regra end,')
  ,
    ('privado.operacao_registrar_comunicacao(uuid,date,text,uuid)',
     $a$  -- Uma vez. Data errada$a$,
     $b$  perform privado.travar_o_caso(v_id);
  perform privado.refazer_o_indicio(v_id, v_op);
  -- Uma vez. Data errada$b$),
    ('privado.operacao_corrigir_comunicacao(uuid,date,text,text,uuid)',
     $a$  select g.comunicado_em into v_antes from$a$,
     $b$  perform privado.travar_o_caso(v_id);
  select g.comunicado_em into v_antes from$b$),
    ('privado.operacao_registrar_validacao(uuid,date,uuid)',
     $a$  update privado.guarda_menor g
     set validado_em = v_em,$a$,
     $b$  perform privado.travar_o_caso(v_id);
  update privado.guarda_menor g
     set validado_em = v_em,$b$),
    ('privado.operacao_encerrar_repetido(uuid,uuid,text,uuid)',
     $a$  perform 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;$a$,
     $b$  perform privado.travar_o_caso(v_caso);
  perform privado.travar_o_caso(v_id);
  perform 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;$b$),
    ('privado.conferir_original_apagado()',
     $a$and privado.conteudo_validado(d.escondido_id) loop$a$,
     $b$and privado.conteudo_validado(d.escondido_id) order by g.ocorrencia_id loop$b$),
    -- Os dois que gravam a retirada ou a classificação a partir do registro: o conteúdo antes dele.
    ('privado.aceitar_contestacao(uuid,text,text,uuid)',
     $a$  select e.* into v_e from privado.denuncia_detalhe d join$a$,
     $b$  perform privado.travar_o_conteudo_do_caso(p_ocorrencia);
  select e.* into v_e from privado.denuncia_detalhe d join$b$),
    ('privado.desfazer_reanalise(uuid,text,uuid,text)',
     $a$  -- A linha fica presa:$a$,
     $b$  perform privado.travar_o_conteudo_do_caso(p_ocorrencia);
  -- A linha fica presa:$b$)
  ) x (funcao, antes, depois) loop
    -- Os trechos de uma função vêm juntos, e ela é recriada uma vez, já inteira.
    if r.funcao is distinct from v_funcao then
      if v_funcao is not null then
        execute v_def;
      end if;
      v_funcao := r.funcao;
      v_def := pg_get_functiondef(r.funcao::regprocedure);
    end if;
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'marca_e_correcao: o trecho esperado não está uma vez só em %', r.funcao;
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;
end $marca$;

-- Reescritas por inteiro: a marca e a decisão do aviso.
CREATE OR REPLACE FUNCTION privado.operacao_marcar_menor(ocorrencia_id uuid, marca text, motivo text, operador_id uuid, aviso text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id     uuid := ocorrencia_id;
  v_marca  text := marca;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_aviso  text := aviso;
  v_e      privado.conteudo_escondido%rowtype;
  v_antes  privado.guarda_menor%rowtype;
  v_texto  text;
  v_fora   boolean;
  v_nada   boolean := false;
  v_outro  boolean;
  v_grupo  uuid[];
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_marca is null or v_marca not in ('nao_menor', 'sem_indicio', 'indicio') then
    perform public.erro(422, 'campo_invalido', 'marca');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if (v_marca = 'sem_indicio') <> (v_aviso is not null) or v_aviso not in ('foto', 'dados', 'trabalho') then
    perform public.erro(422, 'campo_invalido', 'aviso');
  end if;
  -- O conteúdo antes da denúncia, na ordem de quem separa e decide.
  perform privado.travar_o_conteudo_do_caso(v_id);
  perform 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  if not privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_nao_separado');
  end if;
  perform privado.ligar_denuncia(v_id);
  perform privado.travar_as_marcas(v_id);
  select * into v_antes from privado.guarda_menor g where g.ocorrencia_id = v_id;
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id;
  -- Comunicado: daí só se sobe para "há indício". Já decidido ou fora como de criança ou adolescente: "não é menor" não vale.
  if v_marca <> 'indicio' and (v_antes.comunicado_em is not null
       or v_marca = 'nao_menor' and privado.caso_de_crianca_ja_decidido(v_id)) then
    perform public.erro(409, 'conteudo_ja_decidido');
  end if;
  -- Há indício em outro caso do mesmo conteúdo: o conteúdo é de indício. Só a marca que já é "há indício" se baixa, e não
  -- depois de outro caso do conteúdo ter sido comunicado.
  v_grupo := array(select privado.casos_que_soltam_juntos(v_id));
  v_outro := exists (select 1 from privado.guarda_menor g
                      where g.marca = 'indicio' and g.ocorrencia_id <> v_id and g.ocorrencia_id = any (v_grupo));
  if v_marca <> 'indicio' and v_outro
     and (v_antes.marca is distinct from 'indicio'
          or exists (select 1 from privado.guarda_menor g
                      where g.ocorrencia_id <> v_id and g.ocorrencia_id = any (v_grupo) and g.comunicado_em is not null)) then
    perform public.erro(409, 'use_indicio');
  end if;
  v_fora := privado.conteudo_ja_fora(v_id);
  if v_marca = 'sem_indicio' then
    if exists (select 1 from privado.casos_do_conteudo(v_id) c (id) where privado.motivo_do_caso(c.id) = 'conteudo_intimo') then
      perform public.erro(409, 'use_indicio');
    end if;
    if not v_fora and v_e.id is not null
       and (v_e.devolvido_em is not null or v_e.conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada')) then
      perform public.erro(409, 'sem_texto_aprovado');
    end if;
    if (v_aviso = 'foto') <> (coalesce(v_e.conteudo, (select 'foto_perfil' from public.ocorrencia o
                                                       where o.id = v_id and o.midia_id is not null), 'texto') = 'foto_perfil') then
      perform public.erro(422, 'campo_invalido', 'aviso');
    end if;
  end if;
  -- Baixar "há indício" do que já foi decidido, já saiu do ar ou tem outro indício nunca é ato de uma pessoa só.
  if v_antes.marca = 'indicio' and v_marca <> 'indicio' and (v_e.decisao is not null or v_fora or v_outro) then
    if not privado.confirmar_por_outra_pessoa(v_id, concat_ws(' ', v_marca, v_aviso), v_motivo, v_op,
                                              array(select privado.casos_ligados(v_id))) then
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'indicio', 'falta_outra_pessoa', true);
    end if;
  end if;
  if v_marca = 'sem_indicio' then
    -- Os três textos aprovados. Não repetem nome nem escola.
    v_texto := case v_aviso when 'foto' then 'aparece na foto uma criança ou um adolescente'
                            when 'dados' then 'o texto traz dados de uma criança ou de um adolescente'
                            else 'o texto fala de uma pessoa com menos de 18 anos trabalhando' end;
    if v_fora or v_e.id is null then
      if v_fora then
        perform privado.classificar_sem_refazer(v_id, v_op);
      else
        v_nada := true;
      end if;
      -- O aviso novo sobre o que já tem decisão se encerra com ela, sem refazê-la.
      if v_e.decisao = 'retirar' and v_e.devolvido_em is null
         and exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null) then
        perform set_config('privado.guarda_menor', 'on', true);
        perform privado.aplicar_decisao(v_id, 'retirar', v_texto, v_op,
          array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
        perform set_config('privado.guarda_menor', '', true);
      end if;
    else
      perform set_config('privado.guarda_menor', 'on', true);
      perform privado.aplicar_decisao(v_id, 'retirar', v_texto, v_op,
        array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
               where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
      perform set_config('privado.guarda_menor', '', true);
    end if;
  end if;
  insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  values (v_id, v_marca, v_op, privado.agora(), v_motivo)
  on conflict on constraint guarda_menor_pkey do update
    set marca = excluded.marca, marcado_por = excluded.marcado_por, marcado_em = excluded.marcado_em, motivo = excluded.motivo,
        aviso_decisao = null, aviso_decidido_em = null, aviso_decidido_por = null,
        historico = g.historico || (to_jsonb(v_antes) - 'historico' - 'ocorrencia_id');
  if v_antes.marca = 'indicio' and v_marca <> 'indicio' then
    perform privado.emitir_alerta('caso_separado_baixado_' || left(replace(v_id::text, '-', ''), 8), 1);
  end if;
  if v_marca = 'nao_menor' then
    -- O conteúdo só é solto quando todos os casos separados dele foram olhados.
    if exists (select 1 from privado.casos_do_conteudo(v_id) c (id)
                 join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
                 left join privado.guarda_menor g on g.ocorrencia_id = c.id
                where d.separada_em is not null and (g.marca is distinct from 'nao_menor' or not privado.caso_olhado(c.id))) then
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca, 'esperando_outro_caso', true);
    end if;
    -- Com retirada ligada a este caso, quem libera precisa dizer a regra: a marca fica, e falta o "liberar".
    if v_e.decisao is not null and not exists (select 1 from privado.retiradas_ligadas(v_id) r (id) where r.id is distinct from v_e.id) then
      perform set_config('frila.regra_na_liberacao', v_id::text, true);
      perform privado.operacao_separar_denuncia(v_id, v_motivo, v_op, false);
      perform set_config('frila.regra_na_liberacao', '', true);
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca, 'decisao_anterior', v_e.decisao) || privado.aviso_do_original(v_id);
    end if;
    if exists (select 1 from privado.retiradas_ligadas(v_id)) then
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca, 'falta_liberar_com_regra', true);
    end if;
    perform privado.operacao_liberar_com_regra(v_id, v_motivo, v_op, 'sem-retirada');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca)
      || case when v_nada then jsonb_build_object('nada_foi_retirado', true) else '{}'::jsonb end;
end $function$;

CREATE OR REPLACE FUNCTION privado.operacao_decidir_aviso_menor(ocorrencia_id uuid, decisao text, motivo text, operador_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id     uuid := ocorrencia_id;
  v_dec    text := decisao;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_e      uuid;
  v_grupo  uuid[];
  v_outras uuid[];
  v_espera boolean := false;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_dec is null or v_dec not in ('nao_comunicar', 'comunicar') then
    perform public.erro(422, 'campo_invalido', 'decisao');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  -- Cada aviso se decide sozinho, sob a trava do conteúdo: o conjunto só é solto na última decisão.
  perform privado.travar_o_caso(v_id);
  v_grupo := array(select privado.casos_que_soltam_juntos(v_id));
  if v_dec = 'nao_comunicar' then
    if exists (select 1 from privado.guarda_menor g
                where g.ocorrencia_id <> v_id and g.ocorrencia_id = any (v_grupo) and g.marca = 'indicio') then
      perform public.erro(409, 'outro_caso_no_conteudo');
    end if;
    v_espera := exists (select 1 from privado.guarda_menor g
                         where g.ocorrencia_id <> v_id and g.ocorrencia_id = any (v_grupo)
                           and g.marca = 'sem_indicio' and g.aviso_decisao is null);
    -- Para soltar, cada caso separado do conteúdo precisa ter sido olhado.
    if not v_espera and exists (
         select 1 from unnest(v_grupo) c (id) join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
          where d.separada_em is not null and not privado.caso_olhado(c.id)) then
      perform public.erro(409, 'outro_caso_no_conteudo');
    end if;
  end if;
  update privado.guarda_menor g set aviso_decisao = v_dec, aviso_decidido_em = privado.agora(), aviso_decidido_por = v_op
   where g.ocorrencia_id = v_id and g.marca = 'sem_indicio' and g.aviso_decisao is null;
  if not found then
    perform public.erro(409, 'sem_aviso_esperando');
  end if;
  if v_dec = 'comunicar' then
    update privado.guarda_menor g set marca = 'indicio', historico = g.historico || jsonb_build_object('marca', 'sem_indicio', 'marcado_por', g.marcado_por,
             'marcado_em', g.marcado_em, 'motivo', g.motivo), marcado_por = v_op, marcado_em = privado.agora(), motivo = v_motivo
     where g.ocorrencia_id = v_id;
    return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'indicio');
  end if;
  if v_espera then
    return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'sem_indicio', 'aviso', 'decidido', 'esperando_outro_caso', true);
  end if;
  select d.escondido_id into v_e from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  v_outras := v_grupo;
  -- Solta só o aviso da retirada. O "liberar" comum mandaria também o de "escondemos".
  update privado.denuncia_detalhe d set separada_em = null where d.ocorrencia_id = any (v_outras);
  update privado.conteudo_escondido e set aviso_liberado_em = coalesce(e.aviso_liberado_em, privado.agora()) where e.id = v_e;
  -- Um envio só para os dois lados: quem publicou e cada um que avisou.
  perform pgmq.send('email', m.corpo)
     from (select jsonb_build_object('tipo', 'decisao_conteudo', 'escondido_id', v_e) as corpo where v_e is not null
           union all
           select jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', x) from unnest(v_outras) x) m;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'sem_indicio', 'aviso', 'solto') || privado.aviso_do_original(v_id);
end $function$;

-- ── 5. O aviso depois da guarda, sem confirmação (20261225417000) ────────────
create function privado.guardar_pedido_da_guarda()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.aviso_pedido (pendencia, desde) values ('guarda:' || right(new.codigo, 32)::uuid, new.ultimo_em)
  on conflict (pendencia) do nothing;
  return null;
end $$;
create trigger alerta_pedido_da_guarda after insert or update of ultimo_em on privado.alerta_emitido
  for each row when (new.codigo ~ '^apagamento_em_7_dias_guarda_[0-9a-f]{32}$')
  execute function privado.guardar_pedido_da_guarda();

-- Quem confirma não pode ter relação com nenhum caso nem ser quem publicou.
create function privado.exigir_sem_relacao_com_a_guarda(p_operador uuid, p_soltura uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  g privado.guarda_do_classificado%rowtype;
begin
  select * into g from privado.guarda_do_classificado x where x.soltura = p_soltura;
  if not found then
    return;
  end if;
  perform privado.exigir_equipe_sem_relacao(p_operador, c.ocorrencia_id)
     from privado.casos_do_classificado(g.conteudo, g.alvo) c;
  perform privado.operacao_exigir_operador(p_operador, coalesce(
    (select m.dono_usuario_id from privado.midia m where g.conteudo = 'foto_perfil' and m.id = g.alvo),
    (select privado.quem_publicou(e.conteudo, e.referencia) from privado.conteudo_escondido e
      where e.id = g.alvo and g.conteudo <> 'foto_perfil'),
    (select o.usuario_id from public.ocorrencia o where o.id = g.alvo and o.tipo = 'suporte')));
end $$;

do $aviso$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.pendencia_de_aviso(text,uuid,boolean)',
     $a$  select i.chave, i.vence_em from item i where$a$,
     $b$  , guarda as (
    select 'guarda:' || g.soltura as chave, g.solta_em + interval '8 days' as vence_em
      from privado.guarda_do_classificado g
     where p_tipo = 'guarda' and g.soltura = p_alvo and g.aviso_confirmado_em is null and g.aviso_emitido_em is not null
       and privado.guarda_do_registro_vale(g.conteudo, g.alvo))
  select i.chave, i.vence_em from (select * from item union all select * from guarda) i where$b$),
    ('privado.pendencias_do_protocolo(uuid)',
     $a$           where privado.protocolo_da_retirada(c.id) = p_protocolo) x$a$,
     $b$           where privado.protocolo_da_retirada(c.id) = p_protocolo
          union all
          select 'guarda', g.soltura from privado.guarda_do_classificado g
           where g.soltura is not null and privado.protocolo_do_classificado(g.conteudo, g.alvo) = p_protocolo) x$b$),
    ('privado.pendencias_de_aviso()',
     $a$from privado.conteudo_escondido e where e.decisao = 'retirar' and e.aviso_de_apagamento_em is null) x$a$,
     $b$from privado.conteudo_escondido e where e.decisao = 'retirar' and e.aviso_de_apagamento_em is null
          union all
          select privado.protocolo_do_classificado(g.conteudo, g.alvo), 'guarda', g.soltura
            from privado.guarda_do_classificado g where g.soltura is not null and g.aviso_confirmado_em is null) x$b$),
    ('privado.o_que_segura_o_aviso(uuid)',
     $a$    if r.tipo = 'retirada' then$a$,
     $b$    if r.tipo = 'guarda' then
      select exists (select 1 from privado.conteudo_escondido e where e.id = g.alvo and privado.ordem_sobre_o_registro(e.id))
             or g.conteudo = 'foto_perfil' and cardinality(privado.ordens_que_prendem('foto', g.alvo)) > 0,
             privado.contestacao_pendente(g.alvo),
             g.conteudo = 'foto_perfil' and privado.foto_presa_a_denuncia(g.alvo)
        into v_o, v_c, v_presa
        from privado.guarda_do_classificado g where g.soltura = r.alvo;
    elsif r.tipo = 'retirada' then$b$),
    ('privado.exigir_sem_relacao_com_o_aviso(uuid,uuid)',
     $a$    if r.tipo = 'retirada' then$a$,
     $b$    if r.tipo = 'guarda' then
      perform privado.exigir_sem_relacao_com_a_guarda(p_operador, r.alvo);
    elsif r.tipo = 'retirada' then$b$),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     $a$  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, v_oc);$a$,
     $b$  perform 1 from privado.guarda_do_classificado g
   where g.soltura is not null and privado.protocolo_do_classificado(g.conteudo, g.alvo) = v_oc
   order by g.conteudo, g.alvo for no key update;

  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, v_oc);$b$),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     $a$                     and privado.protocolo_da_retirada(e.id) = v_oc) then$a$,
     $b$                     and privado.protocolo_da_retirada(e.id) = v_oc)
       or exists (select 1 from privado.guarda_do_classificado g
                   where g.aviso_confirmado_em is not null and privado.protocolo_do_classificado(g.conteudo, g.alvo) = v_oc) then$b$),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     $a$  perform privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(v_oc::text, '-', ''));$a$,
     $b$  perform privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_guarda_' || replace(x.alvo::text, '-', ''))
     from unnest(v_tipos, v_alvos) x (tipo, alvo) where x.tipo = 'guarda';
  perform privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(v_oc::text, '-', ''));$b$),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     $a$                          when 'texto' then privado.texto_avisado_em(x.alvo) is not null$a$,
     $b$                          when 'texto' then privado.texto_avisado_em(x.alvo) is not null
                          when 'guarda' then exists (select 1 from privado.guarda_do_classificado g
                                                      where g.soltura = x.alvo and g.aviso_confirmado_em is not null)$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'marca_e_correcao: o trecho esperado não está uma vez só em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $aviso$;

revoke all on function privado.guardar_pedido_da_guarda(), privado.exigir_sem_relacao_com_a_guarda(uuid, uuid)
  from public, anon, authenticated;
revoke all on function privado.confirmar_por_outra_pessoa(uuid, text, text, uuid, uuid[]), privado.casos_da_retirada(uuid),
  privado.retiradas_por_tras_do_caso(uuid), privado.casos_ligados(uuid), privado.casos_que_soltam_juntos(uuid),
  privado.caso_de_crianca_ja_decidido(uuid), privado.sem_regra_violada(uuid), privado.confirmar_a_correcao(uuid, text, text, uuid),
  privado.conteudo_ja_fora(uuid), privado.classificar_sem_refazer(uuid, uuid), privado.derrubar_propostas_do_conteudo(),
  privado.marca_da_proposta(privado.proposta_de_correcao), privado.travar_as_marcas(uuid), privado.travar_o_caso(uuid),
  privado.travar_o_conteudo_do_caso(uuid),
  privado.refazer_o_indicio(uuid, uuid), privado.ver_proposta_de_correcao(uuid, uuid)
  from public, anon, authenticated;
