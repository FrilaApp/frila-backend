#!/usr/bin/env bash
# Uso exclusivo em banco descartável. Gera histórico imutável sintético.
# Após a bateria descarte o banco inteiro com supabase stop --no-backup.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${1:-} == --descartavel && ${DOCKER_HOST:-} == unix://*/.colima/frila-benchmark/docker.sock && -z ${DOCKER_CONTEXT:-} ]] ||
  { echo 'Exige --descartavel e DOCKER_HOST do perfil frila-benchmark.' >&2; exit 2; }

python3 - <<'PY'
from pathlib import Path
import subprocess
import time

# Duas conexões mantidas abertas e uma terceira observando a espera real.
class Sessao:
    def __init__(self):
        self.p = subprocess.Popen(
            ['docker', 'exec', '-i', 'supabase_db_frila-backend', 'sh', '-c',
             'exec psql -XqAt -U postgres -d postgres -v VERBOSITY=terse 2>&1'],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.pid = int(self.sql("set statement_timeout='8s'; select pg_backend_pid();"))

    def enviar(self, comando):
        self.p.stdin.write(comando + "\n\\echo fim :SQLSTATE\n")
        self.p.stdin.flush()

    def ler(self, aceitos=('00000',)):
        linhas = []
        for linha in self.p.stdout:
            if linha.startswith('fim '):
                codigo = linha.split()[1]
                if codigo not in aceitos or (codigo=='00000' and any('ERROR:' in l for l in linhas)):
                    raise RuntimeError((codigo, linhas[:5]))
                return '\n'.join(linhas), codigo
            linhas.append(linha.strip())
        raise RuntimeError('conexão encerrada')

    def sql(self, comando):
        self.enviar(comando)
        return self.ler()[0]

    def fechar(self):
        self.p.stdin.close()
        self.p.wait(timeout=10)

a,b,obs = Sessao(),Sessao(),Sessao()
base = Path('supabase/tests/944_pagamento_reserva_agenda.sql').read_text()
dados = base.split('-- Dados sintéticos')[1].split('\n',1)[1].split('-- Fim dos dados')[0]
# Os auxiliares existem apenas nas sessões da prova.
funcoes = dados[:dados.index('insert into public.usuario')] + dados[dados.index('create function pg_temp.cotar'):]
dados = dados[dados.index('insert into public.usuario'):dados.index('create function pg_temp.cotar')]
cobrar = "select pg_temp.cobrar(1);"
cancelar = """select set_config('request.jwt.claims',json_build_object('sub',pg_temp.chave(1),'role','authenticated')::text,true);
select public.cancelar_vaga(pg_temp.chave(11),'Cancelamento de teste');"""
# Sem webhook. Só a persistência de um recebimento sob a ordem do futuro consumidor.
receber = """select id from public.vaga where id=pg_temp.chave(11) for update;
select id from public.posicao where id=pg_temp.chave(21) for update;
select id from public.turno where posicao_id=pg_temp.chave(21) for update;
select privado.travar_agenda_pagamento(pg_temp.chave(3));
update privado.pagamento_cobranca set cobranca_estado='recebida'
 where posicao_id=pg_temp.chave(21) and cobranca_estado='aguardando_pix';"""
excluir = "select privado.excluir_conta(pg_temp.chave(2));"
bateria = [
    (cobrar, 'select pg_temp.cobrar(2);', ('23P01',)),
    (cobrar, cancelar, ('00000', 'PGRST')),
    (receber, cancelar, ('00000',)),
    (cobrar, excluir, ('00000', 'PGRST')),
    ('select pg_temp.cobrar(2);', 'select privado.travar_agenda_pagamento(pg_temp.chave(3));', ('00000',)),
    (cobrar, cobrar, ('23505','23P01')),
    # Após vencerem A em X e B em Y, disputar B em X e A em Y nas duas ordens.
    ('select pg_temp.cobrar(1,null,true);', 'select pg_temp.cobrar(2);', ('00000',)),
]

def exigir(condicao, contexto):
    if not condicao:
        raise RuntimeError(contexto)

def disputar(primeiro, segundo, aceitos):
    a.sql('begin;')
    b.sql('begin;')
    a.sql(primeiro)
    b.enviar(segundo)
    prazo = time.monotonic()+4
    while obs.sql(f"""select exists(select from pg_locks where pid={b.pid} and not granted)
                       and {a.pid}=any(pg_blocking_pids({b.pid}));""") != 't':
        exigir(time.monotonic()<prazo, 'sem disputa observável')
        time.sleep(.01)
    a.sql('commit;')
    _, codigo = b.ler(aceitos)
    b.sql('commit;' if codigo=='00000' else 'rollback;')
    return codigo

try:
    exigir(obs.sql("select count(*) from privado.pagamento_configuracao;")=='0','configuração preexistente')
    exigir(obs.sql("select count(*) from privado.pagamento_cobranca;")=='0','exige banco novo')
    obs.sql("""begin;
      insert into privado.ambiente(id,eh_teste) values(true,true) on conflict do nothing;
      insert into privado.pagamento_configuracao(ativo,taxa_bps,pagador_taxa) values(true,375,'casa');
      commit;""")
    for n,(esq,dir,aceitos) in enumerate(bateria,1):
        for rodada in range(10):
            prefixo = f'7{n}{rodada}'
            for sessao in (a,b,obs):
                sessao.sql(funcoes.replace('944',prefixo).replace('create function','create or replace function'))
                sessao.sql('reset frila.agora;')
            obs.sql('begin;\n'+dados.replace('944',prefixo).replace('@example.test',prefixo+'@example.test')+'\nselect pg_temp.cotar(1); select pg_temp.cotar(2); commit;')
            if n in (3,5):
                obs.sql(cobrar)
            if n==7:
                obs.sql("select pg_temp.cotar_b(1); select pg_temp.cotar_b(2);")
                obs.sql("select pg_temp.cobrar(1); select pg_temp.cobrar(2,null,true);")
            if n in (5,7):
                for sessao in (a,b):
                    sessao.sql("select set_config('frila.agora',(now()+interval '11 minutes')::text,false);")
            invertida = rodada%2
            codigo = disputar(dir if invertida else esq, esq if invertida else dir, aceitos)
            estado = obs.sql("""select coalesce(string_agg(cobranca_estado,',' order by posicao_id),'vazio')
              from privado.pagamento_cobranca where posicao_id in (pg_temp.chave(21),pg_temp.chave(22));""")
            if n in (1,6):
                exigir(estado=='aguardando_pix', (n,estado))
            if n in (2,4):
                exigir((codigo,estado)==(('PGRST','vazio') if invertida else ('00000','revisao_manual')), (n,codigo,estado))
            if n in (2,3):
                exigir(obs.sql("select estado from public.posicao where id=pg_temp.chave(21);")=='cancelada','posição não cancelada')
            if n==3:
                exigir(estado==('revisao_manual' if invertida else 'recebida'), estado)
            if n==4:
                exigir(obs.sql("select estado from public.usuario where id=pg_temp.chave(2);")=='anonimizada','conta não excluída')
            if n==5:
                exigir(estado=='expirada,aguardando_pix',estado)
            if n==7:
                troca = obs.sql("""select count(*) filter (where cobranca_estado='expirada') = 2
                  and count(*) filter (where cobranca_estado='aguardando_pix' and
                    (posicao_id,favorecido_profissional_id) in
                    ((pg_temp.chave(21),pg_temp.chave(6)),(pg_temp.chave(22),pg_temp.chave(3)))) = 2
                  from privado.pagamento_cobranca where posicao_id in (pg_temp.chave(21),pg_temp.chave(22));""")
                exigir(troca=='t',estado)
        caso = 'troca A/B' if n==7 else f'L-{n}'
        print(f'{caso}: 10 disputas observadas, 0 deadlocks',flush=True)
    obs.sql('delete from privado.pagamento_configuracao;')
finally:
    for sessao in (a,b,obs):
        sessao.fechar()
PY
