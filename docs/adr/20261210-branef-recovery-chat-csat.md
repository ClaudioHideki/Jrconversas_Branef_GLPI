# Branef: recuperacao nao enviada e CSAT no chat

Pedido autorizado em 10/12/2026 apos falha fisica `forbidden` anterior ao primeiro comando GLPI. Preservar Abrir chamado = Planejado e Resolver = Solucionado no mesmo ID.

## Identidade

Administrar a instalacao nao concede execucao operacional. Validar capacidades e participacao operacional na unidade antes de alterar a conversa. O tecnico usa seu mapeamento GLPI para atribuicao; a credencial tecnica e seus direitos sao independentes. Nao criar um tecnico ficticio para o administrador de manutencao nem trocar identidade por console para contornar autorizacao.

## Recuperacao

Uma abertura `plan` em `needs_attention/forbidden`, aberta e sem ID remoto, pode ser retomada pelo operador autenticado autorizado. Exigir ausencia de comando do protocolo, demanda e vinculo do episodio, e consulta GLPI READALL em ativos e excluidos. Reutilizar atendimento, protocolo e chaves; registrar operador anterior, operador atual e comprovacao. Qualquer tentativa anterior conserva a conciliacao, sem novo POST cego.

## CSAT

Ativacao por `BRANEF_CSAT_CHAT_SCOPE=conta/caixa[/contato]`, desativada por padrao. A mensagem nativa `input_csat` conserva protocolo e atendimento e apresenta 1 Pessimo, 2 Ruim, 3 Regular, 4 Bom, 5 Excelente, sem link neste modo. Demais caixas conservam o modo anterior.

Aceitar uma nota publica de 1 a 5 para o ultimo atendimento encerrado, sem outro atendimento aberto e com convite de ate 24 horas. Historico e observacoes externas nao sao respostas. A nota nao abre protocolo ou URA. Gravar `CsatSurveyResponse` pelo construtor nativo, atribuindo o operador do encerramento, e manter os relatorios nativos. Acrescentar a nota por acompanhamento idempotente no chamado GLPI confirmado. O job de pesquisa nunca cria chamado.

O Broker consome a nota antes de criar outro ciclo fisico, exigindo integracao selecionada, callback autenticado, convite fisicamente enviado, mesmo contato/canal/vinculo e prova de encerramento. A Meta direta captura a resposta antes do protocolo. Nao cortar o GreenChat nem ativar outras caixas. Fora da janela de envio, preservar as regras do canal.

## Temporizador e aceite

O menu novo exige atualizar o digest e selecionar nova revisao imutavel da rota com `allow_uncategorized=true`, somente no piloto. Preservar o snapshot antigo. O relogio comeca no espelho autenticado do menu; resposta ou intervencao humana cancela a admissao.

Separar teste de falha, CI, laboratorio, imagem, implantacao e aceite fisico. Aceite: um protocolo e um GLPI em 3 e depois 5, categoria e historico conferidos, nota no WhatsApp e CSAT, seguida de outra entrada com 600 segundos reais sem resposta e um unico GLPI Solucionado sem categoria.

## Correcao da consulta de categorias em 10/12/2026

O ensaio autenticado confirmou timeout HTTP de 15 segundos na consulta de categorias. A verificacao operacional repetia o calculo completo de mapeamentos e supervisao para cada rota. A consulta direta reproduziu centenas de leituras e milhares de acessos ao cache; o request HTTP terminou antes de abrir o formulario.

Calcular o conjunto autorizado uma vez por entidade durante cada preview, mantendo filtros por sistema, categoria e entidade do chamado vinculado. A submissao continua revalidando a rota selecionada depois de obter o lock da conversa; uma revogacao posterior ao preview deve impedir a abertura. Nao aumentar o timeout nem guardar autorizacao entre requisicoes.

Acrescentar regressao com 555 rotas e limite de trabalho proporcional as entidades, mantendo rotas fora do escopo excluidas, alem do teste de revogacao entre preview e submissao. Fonte, CI, nova imagem e reteste fisico permanecem evidencias distintas.
