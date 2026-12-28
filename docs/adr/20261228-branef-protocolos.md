# Consulta de protocolos da BRANEF

Decisão aceita em 28/12/2026 para a implementação na branch de desenvolvimento.

## Contexto

Uma conversa pode ter vários atendimentos. A lista de protocolos cobria a conversa inteira, mas a consulta de referências do GLPI fornecia apenas a primeira página de 25 vínculos. Um registro sem número podia ter um vínculo em outra página, uma restrição de acesso ou uma gravação sem confirmação.

## Decisão

A aba Protocolos usa o último vínculo autorizado como cursor. A cada página o servidor confere a conversa, a conta, a conexão, a entidade e a autorização atual da referência. O atalho abre a rota de detalhe do Service Desk e respeita as verificações dessa área. O modo de leitura do Broker permanece inalterado.

O protocolo abre as mensagens públicas no JRC em páginas de 50. O servidor limita o intervalo pela primeira mensagem, pelo próximo protocolo e pelo encerramento registrado. Exclui notas privadas, eventos internos e mensagens excluídas. A consulta informa o desfecho registrado no JRC e a data do retorno do N3 quando disponível. A sincronização dos diálogos enviados ao GLPI continua seguindo a [decisão de 11/12](20261211-branef-transcript-stages.md).

## Consequências e evidências

Uma conversa extensa exige consultas adicionais somente ao abrir a aba. Se faltar autorização ou falhar a consulta, o número indisponível não significa que a origem deixou de registrar o chamado. A consulta não grava, reenvia ou reabre chamados. O atendimento e o ticket podem encerrar em momentos diferentes.

Os testes em `branef_resolution_integration.rb` e `HoyaInboxWorkspace.spec.js` verificam a continuação de vínculos, entidade divergente, limite do diálogo, isolamento e descarte de resposta atrasada. O aceite da imagem em produção permanece separado.
