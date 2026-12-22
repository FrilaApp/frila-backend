#!/usr/bin/env bash
# Prova de duas sessões do PR-10: a conclusão atrasada nunca grava o código de quem pagou ou foi solto.
# Uso exclusivo em banco descartável: depois, supabase stop --no-backup.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${1:-} == --descartavel && ${DOCKER_HOST:-} == unix://*/.colima/frila-benchmark/docker.sock && -z ${DOCKER_CONTEXT:-} ]] ||
  { echo 'Exige --descartavel e DOCKER_HOST do perfil frila-benchmark.' >&2; exit 2; }

python3 - <<'PY'
from pathlib import Path
import subprocess
import time

# A classe das sessões e o cenário vêm das provas que já existem.
fonte = Path('scripts/corrida-agenda-pre-pix.sh').read_text()
exec(fonte[fonte.index('class Sessao:'):fonte.index('a,b,obs = Sessao()')])

a, b, obs = Sessao(), Sessao(), Sessao()
base = Path('supabase/tests/944_pagamento_reserva_agenda.sql').read_text()
dados = base.split('-- Dados sintéticos')[1].split('\n', 1)[1].split('-- Fim dos dados')[0]
funcoes = dados[:dados.index('insert into public.usuario')] + dados[dados.index('create function pg_temp.cotar'):]
dados = dados[dados.index('insert into public.usuario'):dados.index('create function pg_temp.cotar')]

def exigir(condicao, contexto):
    if not condicao:
        raise RuntimeError(contexto)

def esperar_bloqueio():
    prazo = time.monotonic() + 4
    while obs.sql(f"""select exists(select from pg_locks where pid={b.pid} and not granted)
                       and {a.pid}=any(pg_blocking_pids({b.pid}));""") != 't':
        exigir(time.monotonic() < prazo, 'sem disputa observável')
        time.sleep(.01)

obs.sql('begin;' + funcoes + dados + """
insert into privado.pagamento_configuracao (id, ativo, processamento_ativo, taxa_bps, pagador_taxa)
values (true, true, true, 375, 'casa') on conflict (id) do update set ativo = true, processamento_ativo = true;
commit;""")
a.sql(funcoes); b.sql(funcoes)
guardados = lambda: obs.sql('select count(*) from privado.pagamento_pix where copia_e_cola is not null;').strip()

def nova_cobranca(cotar, chave):
    a.sql(f'select {cotar};')
    cobranca = a.sql(f"""insert into privado.pagamento_cobranca
      (cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
      values (pg_temp.chave({chave}), 'asaas', 'wal_emissora', 'wal_prof', 'pay_corrida_{chave}',
              privado.agora() + interval '10 minutes') returning id;""").strip()
    marca = a.sql("select marca from privado.reivindicar_busca_pix('wal_emissora');").strip()
    exigir(marca, 'nada reivindicado')
    return (cobranca, f"select privado.concluir_busca_pix('{cobranca}','{marca}','codigo-da-corrida');",
            lambda estado: pagar(f"id='{cobranca}'") if estado == 'recebida' else
                f"update privado.pagamento_cobranca set cobranca_estado='{estado}' where id='{cobranca}';")

def estado_de(cobranca):
    return obs.sql(f"select cobranca_estado from privado.pagamento_cobranca where id='{cobranca}';").strip()

# 1 e 2. A cobrança é solta, ou paga, primeiro: a conclusão atrasada espera e descarta.
for estado, cotar, chave in (('expirada', 'pg_temp.cotar(1)', 31), ('recebida', 'pg_temp.cotar_b(1)', 41)):
    cobranca, concluir, mudar = nova_cobranca(cotar, chave)
    a.sql('begin;'); b.sql('begin;')
    a.sql(mudar(estado))
    b.enviar(concluir)
    esperar_bloqueio()
    a.sql('commit;')
    exigir(b.ler()[0].strip() == 'descartado', f'resposta atrasada não foi descartada ({estado})')
    b.sql('commit;')
    exigir(guardados() == '0', f'código gravado depois de {estado}')
    exigir(estado_de(cobranca) == estado, f'cobrança não ficou {estado}')

# 3. A conclusão chega primeiro: o pagamento espera e o gatilho apaga.
cobranca, concluir, mudar = nova_cobranca('pg_temp.cotar(2)', 32)
a.sql('begin;'); b.sql('begin;')
exigir(a.sql(concluir).strip() == 'guardado', 'não guardou')
b.enviar(mudar('recebida'))
esperar_bloqueio()
a.sql('commit;')
b.ler()
b.sql('commit;')
exigir(guardados() == '0', 'código sobrou depois de pago')
exigir(estado_de(cobranca) == 'recebida', 'pagamento não foi gravado')

for s in (a, b, obs):
    s.fechar()
print('OK: resposta atrasada depois de solto e de pago é descartada; pagamento depois da conclusão apaga.')
PY
