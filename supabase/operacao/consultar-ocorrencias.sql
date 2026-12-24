-- supabase/operacao/consultar-ocorrencias.sql
--
-- Consulta a fila de ocorrências da Equipe Frila ordenadas por prioridade:
-- denúncias (24 h da Diretriz 1.2 para foto e motivo grave; 5 dias úteis só para motivo `outro` sem foto,
-- pela mesma regra do alerta moderacao_vencida: privado.denuncia_decidir_ate), suporte por e-mail (RF23/UC14)
-- e chamados pelo prazo legal (5 dias úteis).
--
-- Exibe protocolo curto (8 hexadecimais), origem ('app'/'operacao'), turno_id,
-- chamada_id (denúncia feita na chamada direta, CD-S13), categoria/motivo e prazo regulamentar calculado (SU-RF06, P6).
--
-- Uso no psql:
--   psql -f supabase/operacao/consultar-ocorrencias.sql
--
-- Filtrar chamado por protocolo curto (8 hexadecimais do assunto do e-mail):
--   psql -c "select * from (...) where protocolo_curto = 'A1B2C3D4'"
--
-- Filtrar apenas fila de suporte aberta pelo app:
--   psql -c "select * from (...) where tipo = 'suporte' and origem = 'app'"
--
-- Ou no Supabase Studio SQL Editor (com perfil service_role).

select o.id as ocorrencia_id,
       upper(substring(replace(o.id::text, '-', '') from 1 for 8)) as protocolo_curto,
       o.tipo,
       o.origem,
       o.motivo,
       o.turno_id,
       o.chamada_id,
       o.criada_em,
       privado.prazo_de_resposta(o.criada_em) as prazo_limite,
       case
         when o.tipo = 'denuncia' and privado.agora() > privado.denuncia_decidir_ate(o.id)
           then 'URGENTE: prazo da denúncia vencido'
         when o.tipo = 'denuncia'
           and privado.denuncia_decidir_ate(o.id) - o.criada_em <= interval '24 hours'
           then 'Moderação 24h (Diretriz 1.2)'
         when o.tipo = 'denuncia' then 'Denúncia até 5 dias úteis (RN13)'
         when o.tipo = 'suporte' and o.origem = 'app' and u_autor.estado = 'anonimizada' and o.motivo <> '[removido por exclusão de conta]'
           then 'Conta excluída: leia antes de ' || to_char((u_autor.anonimizado_em + interval '15 days') at time zone 'America/Sao_Paulo', 'DD/MM')
         when o.tipo = 'suporte' then 'Suporte até 5 dias úteis (RF23/UC14)'
         else 'Atendimento 5 dias úteis (RF27/LGPD)'
       end as prioridade_sla,
       u_autor.nome as autor_nome,
       u_autor.perfil as autor_perfil,
       u_alvo.nome as alvo_nome,
       u_alvo.id as alvo_usuario_id,
       e.nome as estabelecimento_alvo,
       o.relato,
       privado.denuncia_separada(o.id) as separada
  from public.ocorrencia o
  join public.usuario u_autor on u_autor.id = o.autor_id
  left join public.usuario u_alvo on u_alvo.id = o.usuario_id
  left join public.estabelecimento e on e.id = o.estabelecimento_id
 where o.resolvido_em is null
    or privado.denuncia_separada(o.id) -- separada depois de encerrada: continua à vista até alguém liberar
 order by
   case when o.tipo = 'denuncia' then 0 else 1 end,
   o.criada_em asc;
