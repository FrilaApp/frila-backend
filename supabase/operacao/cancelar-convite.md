# Ligar e desligar a lista de convites nos apps

`recursos.cancelar_convite` diz aos apps se mostram os convites pendentes da casa e o cancelar. Nasce desligada: o campo não
vem na configuração. Ligada, os apps passam a ver na próxima leitura, sem versão nova. A web tem chave própria.

```sql
select privado.mudar_cancelar_convite(true, '<motivo, de 5 a 200 letras, sem dado pessoal>');   -- liga
select privado.mudar_cancelar_convite(false, '<motivo>');                                       -- desliga (aceita null)
select ligado, motivo, mudada_em from privado.cancelar_convite_registro order by ordem;          -- registro
```

Desligar esconde a tela nos apps, mas não fecha as funções no servidor: quem administra a casa continua podendo chamá-las.
