# Inatividade da URA sem categoria na Branef

Estado: aceita conforme autorizacao direta de 09/12/2026. Implementacao nao equivale a implantacao nem a aceite fisico.

## Decisao

O atendimento do robo que aguarda a primeira escolha por dez minutos pode gerar uma unica Requisicao no GLPI sem categoria, marcada como Solucionada. O titulo conserva o protocolo do JRC e a descricao identifica o atendimento do robo e a inatividade. A rota humana do Resolver continua exigindo categoria e status Planejado.

A permissao depende de `allow_uncategorized: true` booleano em snapshot imutavel da rota `ura_inactivity_test`. Ausencia da permissao preserva o bloqueio anterior. Categoria obrigatoria no modelo do GLPI continua sendo bloqueio real; nao ignorar modelo ou inventar categoria.

`BRANEF_URA_INACTIVITY_TEST_SCOPE` seleciona conta/caixa/configuracao/contato para aceite inicial. Depois do aceite, `BRANEF_URA_INACTIVITY_SCOPE` seleciona conta/caixa/configuracao, sem abranger outras contas ou caixas. A variavel produtiva presente mas invalida nega a operacao, sem cair no escopo de teste. Conservar o digest do menu, origem autenticada, revisao de controle e snapshot da configuracao.

## Evidencia e limites

TDD: 10d1f35 reproduziu seis erros de configuracao no CI 48300181928. df38425 passou os casos sem categoria e reproduziu quatro falhas e um erro nos novos casos de escopo produtivo, CI 48301501997. 2c4c0fe passou o CI 48303054721, incluindo ambos os temporizadores, rejeicao do modelo com categoria obrigatoria, reexecucao sem duplicar, escopo divergente e configuracao produtiva malformada.

O prazo nativo comeca depois da confirmacao de entrega do menu; o caminho Broker identifica o primeiro menu autenticado. Resposta ou tomada humana cancela a inatividade. Esta entrega cobre a primeira escolha, nao promete prazo renovado em todos os menus intermediarios. Historico completo do Resolver humano permanece preservado; o chamado automatico de inatividade nesta revisao registra protocolo e motivo do robo, sem copiar toda a transcricao.

Laboratorio GLPI 10, build, publicacao, deploy exclusivo Branef e teste fisico de 600 segundos sao gates posteriores. Nao atualizar o Broker compartilhado nem conectar a Meta/GreenChat como parte deste incremento.
