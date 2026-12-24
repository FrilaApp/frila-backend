-- Repete, onde faltar, o que 20261224246000 pôs no painel da casa e na exclusão da conta, e o que 20261224247000 pôs no painel.
--
-- 20261127070000 e 20261202140000 recriam o painel inteiro, e 20261223050000 recria a exclusão da conta. No banco que recebeu
-- 20261224246000 e 20261224247000 antes delas, elas apagam aqueles trechos sem erro. Esta roda depois e os põe de volta. No banco
-- montado na ordem do nome, os trechos já estão lá e nada muda. Onde a 20261224247000 ainda não chegou, a parte dela é pulada.
--
-- Num pacote que leve aquelas duas antes da hora, esta fica de fora: ela tem de chegar junto com as três que recriam, ou depois.

select set_config('lock_timeout', '2s', true);

do $repete$
declare
  v_par text[];
  v_def text;
begin
  foreach v_par slice 1 in array array[
    ['public.painel_estabelecimento(uuid,timestamptz,timestamptz)', $a$           'estado', v.estado,
$a$, $b$           'estado', v.estado,
           -- Quantos lugares ainda estão em oferta, pela regra de Vaga.posicoes_abertas, e quando a casa parou de procurar.
           'posicoes_abertas', privado.posicoes_candidataveis(v.id, v_agora),
           'busca_encerrada_em', v.busca_encerrada_em,
$b$],
    ['public.painel_estabelecimento(uuid,timestamptz,timestamptz)', 'else o.motivo', 'else privado.motivo_sem_saude(o.motivo)'],
    ['privado.excluir_conta(uuid)', $a$         and g.estado in ('publicada', 'preenchida')
       order by g.id
         for update;$a$, $b$         and (g.estado in ('publicada', 'preenchida') or (g.estado = 'encerrada' and g.busca_encerrada_em is not null and g.inicio_em > v_agora))
       order by g.id
         for update;$b$],
    ['privado.excluir_conta(uuid)', $a$       where g.estabelecimento_id = v_estab
         and g.estado in ('publicada', 'preenchida');
$a$, $b$       where g.estabelecimento_id = v_estab
         and g.estado in ('publicada', 'preenchida');

      -- A vaga que a casa parou de procurar e ficou sem ninguém antes do início perde o texto na mesma hora.
      update public.vaga g
         set local = '[removido por exclusão de conta]', responsavel_local = '[removido por exclusão de conta]', traje = null, observacoes = null
       where g.estabelecimento_id = v_estab
         and g.estado = 'encerrada' and g.busca_encerrada_em is not null and g.inicio_em > v_agora;
$b$]
  ] loop
    v_def := pg_get_functiondef(v_par[1]::regprocedure);
    continue when position(v_par[3] in v_def) > 0
               or (v_par[3] like '%motivo_sem_saude%' and to_regprocedure('privado.motivo_sem_saude(text)') is null);
    if length(v_def) - length(replace(v_def, v_par[2], '')) <> length(v_par[2]) then
      raise exception '% mudou: confira onde entra o trecho que se repete', v_par[1];
    end if;
    execute replace(v_def, v_par[2], v_par[3]);
  end loop;
end $repete$;
