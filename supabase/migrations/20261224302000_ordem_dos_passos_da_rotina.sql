-- A rotina diária com os passos na mesma ordem em todos os bancos.
--
-- 20261224292000 põe o passo das marcas de sessão antes de um passo que 20261224291000 troca de nome e cerca de outros. No banco que
-- recebeu a 292000 antes da 291000, ele ficou antes de `suporte_de_conta_excluida`; nos outros, depois. Os passos são os mesmos, e um não
-- depende do outro. Aqui ele vai para o lugar que tem no banco montado do zero: logo antes de `ocorrencias_vencidas`.
--
-- Move só a linha dele no texto que está no banco, sem regravar a função: os passos de outras migrações ficam. Onde a ordem já é essa, não
-- muda nada.
-- Volta: não há o que desfazer.

select set_config('lock_timeout', '2s', true);

do $ordem$
declare
  c_passo constant text := 'marcas_de_sessao_encerrada';
  c_antes constant text := 'ocorrencias_vencidas';
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
  v_nome  text;
  v_linha text;
  v_nova  text;
begin
  foreach v_nome in array array[c_passo, c_antes] loop
    if regexp_count(v_def, '\n    \[''' || v_nome || ''',') <> 1 then
      raise exception 'executar_retencao_diaria: esperava o passo % uma vez, e achei %', v_nome, regexp_count(v_def, '\n    \[''' || v_nome || ''',');
    end if;
  end loop;
  -- A linha inteira do passo, com a vírgula do fim.
  v_linha := substring(v_def from '\n    \[''' || c_passo || ''', *''[^'']*''\],');
  if v_linha is null then
    raise exception 'executar_retencao_diaria: a linha do passo % não está como esperado', c_passo;
  end if;
  v_nova := replace(v_def, v_linha, '');
  v_nova := replace(v_nova, E'\n    [''' || c_antes || ''',', v_linha || E'\n    [''' || c_antes || ''',');
  if v_nova <> v_def then
    execute v_nova;
  end if;
end $ordem$;
