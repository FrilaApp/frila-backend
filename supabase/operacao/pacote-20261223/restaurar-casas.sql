-- RESTAURA as casas da cópia: tira a marca de "sem ninguém" e, se já foram anonimizadas, devolve nome, documento,
-- endereço e ponto, os convites e o estado da foto/logo. NÃO devolve o arquivo da foto no Storage (o expurgo o apaga).
-- Vagas, posições e turnos não são alterados pelo pacote nem pela anonimização: a cópia deles é só registro.
-- Se o CPF já tiver sido usado num cadastro novo, o UNIQUE recusa e nada é gravado.
begin;
set local lock_timeout = '2s';
update public.estabelecimento e
   set nome = c.nome, documento = c.documento, endereco = c.endereco, ponto = c.ponto,
       sem_membros_em = null, anonimizado_em = null
  from copia_pacote_20261223.estabelecimento c
 where e.id = c.id;
insert into privado.convite_membro
  select c.* from copia_pacote_20261223.convite_membro c
   where not exists (select 1 from privado.convite_membro x where x.id = c.id);
update privado.convite_membro x set expira_em = c.expira_em
  from copia_pacote_20261223.convite_membro c where x.id = c.id;
update privado.midia m set estado = c.estado, motivo_recusa = c.motivo_recusa
  from copia_pacote_20261223.midia c where m.id = c.id;
commit;
