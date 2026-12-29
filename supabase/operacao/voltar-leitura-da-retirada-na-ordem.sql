-- Volta de 20261225421000_leitura_da_retirada_na_ordem_sobre_a_conta.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Roda antes de voltar-texto-escondido-por-outra-denuncia.sql. As anotações de leitura ficam. Depois, apague a linha da migração
-- em supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

-- A restrição das peças continua aceitando perfil: há ordens com ela.
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     $a$'nome', 'email', 'foto', 'perfil']$a$,
     $b$'nome', 'email', 'foto']$b$),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     $a$(p_alvo <> 'conta' and p_pecas && array['nome', 'email', 'perfil'])$a$,
     $b$(p_alvo <> 'conta' and p_pecas && array['nome', 'email'])$b$),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     $a$if p_pecas is null and p_alvo <> 'conta' then
    p_pecas := array['vaga', 'chamada', 'ocorrencia', 'estabelecimento'];
  end if;
  $a$, ''),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     $a$DEFAULT NULL::text[]$a$,
     $b$DEFAULT ARRAY['vaga'::text, 'chamada'::text, 'ocorrencia'::text, 'estabelecimento'::text]$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

drop function privado.operacao_ler_retiradas_da_ordem(uuid, text, uuid), privado.retirada_guarda_outro_dado(uuid, uuid, uuid),
  privado.linhas_da_retirada(uuid, uuid, uuid), privado.vagas_pedidas(uuid, uuid, uuid), privado.ordem_pede_a_retirada(uuid, uuid);
comment on table privado.leitura_do_escondido is
  'Quem da Equipe Frila leu o texto escondido por outra denúncia para uma ordem, quando e por quê. Sem o conteúdo.';
