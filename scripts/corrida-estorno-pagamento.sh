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
funcoes = dados[:dados.index('insert into public.usuario')]
dados = dados[dados.index('insert into public.usuario'):dados.index('create function pg_temp.cotar')]

def exigir(condicao, contexto):
    if not condicao:
        raise RuntimeError(contexto)

def bloqueada(quem, por):
    prazo = time.monotonic()+4
    while obs.sql(f'''select exists(select from pg_locks where pid={quem.pid} and not granted)
                      and {por.pid}=any(pg_blocking_pids({quem.pid}));''') != 't':
        exigir(time.monotonic()<prazo, 'sem disputa observável')
        time.sleep(.01)

def conta(prefixo):
    return f'emissora_{prefixo}'

def preparar(prefixo):
    for s in (a,b,obs):
        s.sql(funcoes.replace('944',prefixo).replace('create function','create or replace function'))
    obs.sql('begin;\n' + dados.replace('944',prefixo).replace('@example.test',prefixo+'@example.test') + '''
      -- Posição 23 no mesmo horário da 21: prova a agenda do profissional.
      insert into public.vaga(id,estabelecimento_id,funcao_id,inicio_em,fim_em,local,ponto,
        valor_centavos,posicoes,inclui_refeicao,inclui_transporte,exige_material_proprio,
        responsavel_local,modo,chave_cliente,publicado_por)
        select pg_temp.chave(13),estabelecimento_id,funcao_id,inicio_em,fim_em,local,ponto,
          valor_centavos,1,false,false,false,'Casa','urgencia',pg_temp.chave(13),publicado_por
          from public.vaga where id=pg_temp.chave(11);
      insert into public.posicao(id,vaga_id,inicio_em,fim_em)
        select pg_temp.chave(23),id,inicio_em,fim_em from public.vaga where id=pg_temp.chave(13);
      insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
        values(pg_temp.chave(31),pg_temp.chave(21),pg_temp.chave(1),pg_temp.chave(3));
      insert into privado.pagamento_cobranca(id,cotacao_id,provedor,conta_recebedora_id,pix_expira_em)
        values(pg_temp.chave(41),pg_temp.chave(31),'teste','recebedora',privado.agora()+interval '10 minutes');
      insert into public.turno(id,posicao_id,valor_acordado_centavos)
        values(pg_temp.chave(81),pg_temp.chave(21),13000);
      update privado.pagamento_cobranca set cobranca_estado='recebida',turno_id=pg_temp.chave(81),
        recebimento_gravado=true,recebimento_provedor_precisao='ausente',recebimento_conhecido_em=privado.agora(),
        recebimento_valor_centavos=(select valor_total_centavos from privado.pagamento_cotacao where id=pg_temp.chave(31)),
        conta_emissora_id=\'''' + conta(prefixo) + '''',
        provedor_cobranca_id='pay_''' + prefixo + '''' where id=pg_temp.chave(41);
      -- Devolução total: cancelado por pessoa antes do início.
      update public.posicao set estado='cancelada' where id=pg_temp.chave(21);
      insert into public.ocorrencia(tipo,posicao_id,autor_id,motivo,criada_em)
        select 'cancelamento',id,pg_temp.chave(1),'vaga_cancelada',inicio_em-interval '1 hour'
          from public.posicao where id=pg_temp.chave(21);
      select privado.registrar_pedido_estorno(pg_temp.chave(41),q.valor_total_centavos,q.repasse_centavos,pg_temp.chave(51))
        from privado.pagamento_cotacao q where q.id=pg_temp.chave(31);
      commit;''')

def enviar(prefixo, saldo=1000000):
    return f"select count(*) from privado.reivindicar_envio_estorno('{conta(prefixo)}',{saldo});"

# Segunda cobrança da mesma emissora, de outro profissional, com o seu pedido.
def segundo_pedido(prefixo):
    obs.sql('''begin;
      insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
        values(pg_temp.chave(32),pg_temp.chave(22),pg_temp.chave(1),pg_temp.chave(6));
      insert into privado.pagamento_cobranca(id,cotacao_id,provedor,conta_recebedora_id,pix_expira_em)
        values(pg_temp.chave(42),pg_temp.chave(32),'teste','recebedora',privado.agora()+interval '10 minutes');
      insert into public.turno(id,posicao_id,valor_acordado_centavos)
        values(pg_temp.chave(82),pg_temp.chave(22),13000);
      update privado.pagamento_cobranca set cobranca_estado='recebida',turno_id=pg_temp.chave(82),
        recebimento_gravado=true,recebimento_provedor_precisao='ausente',recebimento_conhecido_em=privado.agora(),
        recebimento_valor_centavos=(select valor_total_centavos from privado.pagamento_cotacao where id=pg_temp.chave(32)),
        conta_emissora_id=\'''' + conta(prefixo) + '''',
        provedor_cobranca_id='pay2_''' + prefixo + '''' where id=pg_temp.chave(42);
      -- Devolução total: cancelado por pessoa antes do início.
      update public.posicao set estado='cancelada' where id=pg_temp.chave(22);
      insert into public.ocorrencia(tipo,posicao_id,autor_id,motivo,criada_em)
        select 'cancelamento',id,pg_temp.chave(1),'vaga_cancelada',inicio_em-interval '1 hour'
          from public.posicao where id=pg_temp.chave(22);
      select privado.registrar_pedido_estorno(pg_temp.chave(42),q.valor_total_centavos,q.repasse_centavos,pg_temp.chave(52))
        from privado.pagamento_cotacao q where q.id=pg_temp.chave(32);
      commit;''')
concluir = '''select (privado.concluir_pedido_estorno(id,'concluido')).estado
  from privado.pagamento_pedido_estorno where chave=pg_temp.chave(51);'''
confirmar = '''update public.posicao set estado='confirmada',profissional_id=pg_temp.chave(3),
  confirmado_em=privado.agora() where id=pg_temp.chave(23);'''
reconciliar = '''select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(41), p_status_provedor => 'ESTORNO_OU_DISPUTA');'''

def devolvida():
    exigir(obs.sql('''select cobranca_estado='recebida' and devolvida_em is not null
      from privado.pagamento_cobranca where id=pg_temp.chave(41);''')=='t', 'devolução não marcada')
    exigir(obs.sql('''select count(*) from privado.pagamento_evento
      where cobranca_id=pg_temp.chave(41) and estado_novo='concluida';''')=='1', 'concluiu mais de uma vez')

try:
    exigir(obs.sql('select count(*) from privado.pagamento_cobranca;')=='0','exige banco novo')
    obs.sql('''begin;
      insert into privado.ambiente(id,eh_teste) values(true,true) on conflict do nothing;
      insert into privado.pagamento_configuracao(ativo,processamento_ativo,estorno_ativo,taxa_bps,pagador_taxa,
        estorno_margem_centavos,estorno_reserva_minima_centavos) values(true,true,true,375,'casa',0,0);
      commit;''')
    # Banco descartável: simula o check-in gravado junto do cancelamento, que o gatilho recusa depois do fato.
    obs.sql('alter table public.turno disable trigger turno_checkin_nunca_em_posicao_cancelada;')
    for rodada in range(10):
        # 1. Dois envios ao mesmo tempo, da mesma intenção e de duas, com saldo para um só.
        for dois in (False, True):
            prefixo = f'6{int(dois)}{rodada}'
            preparar(prefixo)
            if dois:
                segundo_pedido(prefixo)
            total = int(obs.sql('select valor_centavos from privado.pagamento_pedido_estorno where chave=pg_temp.chave(51);'))
            a.sql('begin;'); b.sql('begin;')
            primeiro, segundo = (b,a) if rodada%2 else (a,b)
            exigir(primeiro.sql(enviar(prefixo,total))=='1','primeiro não reivindicou')
            exigir(segundo.sql(enviar(prefixo,total))=='0','envio em dobro')
            primeiro.sql('commit;'); segundo.sql('commit;')
            exigir(obs.sql(enviar(prefixo))=='0','o lugar da emissora não segurou depois do commit')

        # 2. Conclusão contra candidatura nova no mesmo horário.
        preparar(f'63{rodada}')
        obs.sql(enviar(f'63{rodada}'))
        a.sql('begin;'); b.sql('begin;')
        if rodada%2:
            b.enviar(confirmar); b.ler(('23P01',)); b.sql('rollback;')
            a.sql(concluir); a.sql('commit;')
            obs.sql(confirmar)
        else:
            a.sql(concluir)
            b.enviar(confirmar); bloqueada(b,a)
            a.sql('commit;'); b.ler(); b.sql('commit;')
        devolvida()

        # 3. Estorno contra reconciliação, nas duas ordens.
        preparar(f'62{rodada}')
        obs.sql(enviar(f'62{rodada}'))
        x, y = (reconciliar, concluir) if rodada%2 else (concluir, reconciliar)
        a.sql('begin;'); b.sql('begin;')
        a.sql(x); b.enviar(y); bloqueada(b,a)
        a.sql('commit;'); b.ler(); b.sql('commit;')
        devolvida()
    # 4. Pedido de devolução total enquanto o turno é confirmado: espera a cobrança e é recusado.
    for rodada in range(10):
        prefixo = f'64{rodada}'
        preparar(prefixo)
        # Terceira cobrança, ainda antes da confirmação; o profissional dela está com a agenda livre.
        obs.sql('''insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
          values(pg_temp.chave(33),pg_temp.chave(23),pg_temp.chave(1),pg_temp.chave(6));
          insert into privado.pagamento_cobranca(id,cotacao_id,provedor,conta_recebedora_id,pix_expira_em)
          values(pg_temp.chave(43),pg_temp.chave(33),'teste','recebedora',privado.agora()+interval '10 minutes');''')
        a.sql('begin;'); b.sql('begin;')
        a.sql('''insert into public.turno(id,posicao_id,valor_acordado_centavos)
            values(pg_temp.chave(83),pg_temp.chave(23),13000);
          update privado.pagamento_cobranca set cobranca_estado='recebida',turno_id=pg_temp.chave(83),
            conta_emissora_id=\'''' + conta(prefixo) + '''',provedor_cobranca_id='pay3_''' + prefixo + '''',
            recebimento_gravado=true,recebimento_provedor_precisao='ausente',recebimento_conhecido_em=privado.agora(),
            recebimento_valor_centavos=(select valor_total_centavos from privado.pagamento_cotacao where id=pg_temp.chave(33))
           where id=pg_temp.chave(43);''')
        b.enviar('''select (privado.registrar_pedido_estorno(pg_temp.chave(43),q.valor_total_centavos,q.repasse_centavos,
            pg_temp.chave(53))).ultimo_motivo from privado.pagamento_cotacao q where q.id=pg_temp.chave(33);''')
        bloqueada(b,a)
        a.sql('commit;')
        exigir(b.ler()[0].strip()=='turno_de_pe', 'devolveu tudo com o turno de pé')
        b.sql('commit;')
    # 5. Check-in em andamento segura o turno: o envio pula sem esperar e recusa na rodada seguinte.
    estado = 'select estado from privado.pagamento_pedido_estorno where chave=pg_temp.chave(51);'
    motivo = 'select ultimo_motivo from privado.pagamento_pedido_estorno where chave=pg_temp.chave(51);'
    for rodada in range(10):
        prefixo = f'65{rodada}'
        preparar(prefixo)
        a.sql('begin;'); b.sql('begin;')
        a.sql('''select id from public.turno where id=pg_temp.chave(81) for update;
          update public.turno set checkin_em=privado.agora(),checkin_tipo='manual' where id=pg_temp.chave(81);''')
        exigir(b.sql(enviar(prefixo))=='0', 'enviou com o turno ocupado')
        b.sql('commit;')
        exigir(obs.sql(estado)=='pendente', 'pulou mudando o pedido')
        a.sql('commit;')
        exigir(obs.sql(enviar(prefixo))=='0', 'enviou depois do check-in')
        exigir(obs.sql(motivo)=='com_checkin', 'não recusou por check-in')

    # 6. Envio junto com o fechamento real dos turnos passados: sem espera e sem travamento.
    for rodada in range(10):
        prefixo = f'66{rodada}'
        preparar(prefixo)
        obs.sql('''update public.turno set checkin_em=privado.agora(),checkin_tipo='manual'
          where id=pg_temp.chave(81);''')
        a.sql('begin;'); b.sql('begin;')
        a.sql('''select set_config('frila.agora',(p.fim_em+interval '48 hours')::text,true)
            from public.posicao p where p.id=pg_temp.chave(21);
          select privado.fechar_turnos_passados();''')
        exigir(b.sql(enviar(prefixo))=='0', 'enviou durante o fechamento')
        b.sql('commit;'); a.sql('commit;')
        exigir(obs.sql('select verificacao from public.turno where id=pg_temp.chave(81);')=='nao_verificado',
            'o fechamento não tocou o turno')
        exigir(obs.sql(enviar(prefixo))=='0', 'enviou depois do fechamento')
        exigir(obs.sql(motivo)=='com_checkin', 'não recusou por check-in')
    # 7. A rotina segurando um turno pago de uma vaga enquanto outro é cancelado: sem travamento.
    for rodada in range(10):
        prefixo = f'67{rodada}'
        preparar(prefixo)
        segundo_pedido(prefixo)
        # Libera a primeira cobrança: assim a rotina registra de fato e segura as travas.
        obs.sql(enviar(prefixo))
        obs.sql(concluir.replace("'concluido'", "'recusado'"))
        obs.sql('''delete from privado.pagamento_devolucao_pendente where cobranca_id in (pg_temp.chave(41),pg_temp.chave(42));
          insert into privado.pagamento_devolucao_pendente(cobranca_id,posicao_id,ocorrencia_id,origem,situacao,proxima_em)
            select c.id,c.posicao_id,o.id,'cancelamento','a_processar',privado.agora()
              from privado.pagamento_cobranca c join public.ocorrencia o on o.posicao_id=c.posicao_id
             where c.id=pg_temp.chave(41);''')
        a.sql('begin;'); b.sql('begin;')
        a.sql('select privado.processar_devolucao_pendente();')
        b.enviar('''select id from public.posicao where id=pg_temp.chave(22) for update;
          insert into public.ocorrencia(tipo,posicao_id,autor_id,motivo)
            values('cancelamento',pg_temp.chave(22),pg_temp.chave(1),'vaga_cancelada');''')
        b.ler()
        b.sql('commit;'); a.sql('commit;')
        exigir(obs.sql('select count(*) from privado.pagamento_devolucao_pendente where cobranca_id=pg_temp.chave(42);')=='1',
            'cancelamento não registrou')
    # 8. Duas rotinas disputando o último espaço do teto: só uma registra.
    for rodada in range(10):
        prefixo = f'68{rodada}'
        preparar(prefixo)
        segundo_pedido(prefixo)
        # Duas cobranças pagas sem turno, sem estorno anterior, e espaço para uma só.
        obs.sql('''update privado.pagamento_devolucao_pendente set motivo='fora_da_prova' where motivo is null;''')
        for n, pos, prof in ((4, 24, 3), (5, 25, 6)):
            obs.sql(f'''insert into public.posicao(id,vaga_id,inicio_em,fim_em)
                  select pg_temp.chave({pos}),vaga_id,inicio_em+interval '{n} days',fim_em+interval '{n} days' from public.posicao where id=pg_temp.chave(2{n - 3});
              insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
                values(pg_temp.chave(3{n}),pg_temp.chave({pos}),pg_temp.chave(1),pg_temp.chave({prof}));
              insert into privado.pagamento_cobranca(id,cotacao_id,provedor,conta_recebedora_id,pix_expira_em)
                values(pg_temp.chave(4{n}),pg_temp.chave(3{n}),'teste','recebedora',privado.agora()+interval '10 minutes');''')
        obs.sql('''update privado.pagamento_configuracao set devolucao_automatica_teto_centavos=
            (select valor_total_centavos from privado.pagamento_cotacao where id=pg_temp.chave(34));''')
        for n in (4, 5):
            obs.sql(f'''update privado.pagamento_cobranca set cobranca_estado='revisao_manual',
                conta_emissora_id=\'''' + conta(prefixo) + f'''',provedor_cobranca_id='pay{n}_{prefixo}',
                recebimento_gravado=true,recebimento_provedor_precisao='ausente',recebimento_conhecido_em=privado.agora(),
                recebimento_valor_centavos=(select valor_total_centavos from privado.pagamento_cotacao where id=pg_temp.chave(3{n}))
              where id=pg_temp.chave(4{n});''')
        a.sql('begin;'); b.sql('begin;')
        a.sql('select privado.processar_devolucao_sem_turno();')
        b.enviar('select privado.processar_devolucao_sem_turno();')
        bloqueada(b,a)
        a.sql('commit;'); b.ler(); b.sql('commit;')
        exigir(obs.sql(f'''select count(*) from privado.pagamento_pedido_estorno
            where automatico and conta_emissora_id=\'''' + conta(prefixo) + '''';''')=='1', 'passaram juntas pelo teto')
    print('estorno: envio em dobro e um por emissora, candidatura nova, reconciliação, confirmação do turno, check-in, fechamento dos turnos, rotina de devolução e teto diário, 10 rodadas cada, 0 deadlocks', flush=True)
    obs.sql('delete from privado.pagamento_configuracao;')
finally:
    for sessao in (a,b,obs):
        sessao.fechar()
PY
