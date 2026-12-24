-- A reputação da pessoa num turno segue quem lê o turno, e não quem está na sessão.
--
-- `privado.turno_em_json(turno, autor)` já dá o nome pelo leitor (`autor`), porque o arquivo de "Exportar meus dados" sai pelo
-- service_role, sem sessão. A conta do comparecimento (20261224160000) ainda olhava a sessão, e o arquivo podia trazer um número
-- diferente do que o app mostra. Agora os dois leem o mesmo. Nada muda no app.
--
-- Vai ao real junto com 20261224160000, ou depois dela.
-- Volta: recriar privado.reputacao_profissional com o corpo de 20261224160000, tirar o trecho 'reputacao' de privado.turno_em_json e
-- apagar privado.reputacao_profissional_para.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  c_leitor constant text := 'm.usuario_id = (select auth.uid())';
  c_nome   constant text := 'jsonb_build_object(''nome'', privado.nome_do_profissional_para(p.profissional_id, autor))';
  v_def    text;
begin
  -- 1. A mesma conta, com o leitor dito por quem chama.
  v_def := pg_get_functiondef('privado.reputacao_profissional(uuid)'::regprocedure);
  if length(v_def) - length(replace(v_def, c_leitor, '')) <> length(c_leitor)
     or position('privado.reputacao_profissional(p_profissional uuid)' in v_def) = 0 then
    raise exception 'reputacao_profissional mudou: confira onde entra o leitor';
  end if;
  execute replace(replace(v_def, 'privado.reputacao_profissional(p_profissional uuid)', 'privado.reputacao_profissional_para(p_profissional uuid, p_leitor uuid)'),
                  c_leitor, 'm.usuario_id = p_leitor');

  -- 2. O turno usa o leitor dele.
  v_def := pg_get_functiondef('privado.turno_em_json(uuid,uuid)'::regprocedure);
  if length(v_def) - length(replace(v_def, c_nome, '')) <> length(c_nome) then
    raise exception 'turno_em_json mudou: confira onde entra a reputação';
  end if;
  execute replace(v_def, c_nome, 'jsonb_build_object(''nome'', privado.nome_do_profissional_para(p.profissional_id, autor),
                                   ''reputacao'', privado.reputacao_profissional_para(p.profissional_id, autor))');
end $troca$;

create or replace function privado.reputacao_profissional(p_profissional uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select privado.reputacao_profissional_para(p_profissional, (select auth.uid()))
$$;

comment on function privado.reputacao_profissional_para(uuid, uuid) is
  'O comparecimento e as avaliações do profissional, como o leitor dado os lê (20261224160000). privado.reputacao_profissional é a mesma conta para quem está na sessão.';
revoke all on function privado.reputacao_profissional_para(uuid, uuid) from public, anon, authenticated, service_role;
