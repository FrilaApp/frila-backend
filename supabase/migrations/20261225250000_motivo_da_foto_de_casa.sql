-- 20261225250000_motivo_da_foto_de_casa.sql
--
-- No arquivo de "Exportar meus dados", a recusa `nao_e_pessoa_ou_servico` de foto de estabelecimento sai com a frase do
-- estabelecimento (contrato 0.2.148). A da foto de perfil e os outros motivos não mudam.
--
-- Volta: supabase/operacao/voltar-motivo-da-foto-de-casa.sql.

create or replace function privado.revisoes_de_foto_do_arquivo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'pedida_em',   (r.pedida_em at time zone 'America/Sao_Paulo')::date,
           'decidida_em', (r.decidida_em at time zone 'America/Sao_Paulo')::date,
           'origem',      case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end,
           'foto',        case when r.estabelecimento_id is null then 'perfil profissional' else 'estabelecimento' end,
           'decisao',     r.decisao,
           'motivo',      case when r.decisao = 'recusada' then case r.motivo
                                 when 'foto_inadequada' then 'foto inadequada para o perfil'
                                 when 'texto_ou_dado_pessoal' then 'texto ou dado pessoal na foto'
                                 when 'nao_e_pessoa_ou_servico' then
                                   case when r.estabelecimento_id is null then 'a foto não mostra uma pessoa nem um serviço'
                                        else 'a foto não mostra o estabelecimento, o logotipo nem o serviço dele' end end end,
           'publicada_em', case when r.decisao = 'aprovada' then (r.publicada_em at time zone 'America/Sao_Paulo')::date end
         ) order by r.decidida_em, r.id), '[]'::jsonb)
    from privado.revisao_de_foto r
   where r.usuario_id = p_usuario and r.decisao is not null and (r.decisao = 'recusada' or r.publicada_em is not null)
$$;
comment on function privado.revisoes_de_foto_do_arquivo(uuid) is
  'As revisões de foto concluídas que a pessoa pediu, para "Exportar meus dados" (contrato 0.2.148).';
