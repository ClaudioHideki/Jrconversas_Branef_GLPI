# Temporizador da URA e orientacao interna do NICO

Estado: correcao autorizada exclusivamente na Branef em 11/12/2026. Gates de CI, imagem, implantacao e aceite fisico permanecem separados.

## Falha observada

A entrada autenticada gerou atendimento e protocolo, e a saudacao e o menu foram entregues. O atendimento permaneceu em `ura_wait.state = entry`, sem prazo nem demanda de inatividade. A orientacao interna `nico_assistance` sobre a primeira entrada incrementou a revisao de controle da conversa. Essa revisao tambem protege o temporizador contra intervencao humana. A primeira regressao apenas com webhook passou (7691944, CI 48840706556); ela nao reproduziu o incidente. O evento real do listener NICO reproduziu `Expected armed, Actual entry` em 117fb08, CI 48843392182.

## Decisao

Enquanto a primeira entrada pertence ao menu autenticado, o listener do NICO adia a recomendacao interna. A verificacao ocorre sob o lock da conversa e exige o escopo selecionado, configuracao ativa, ausencia de equipe/agente e a mesma primeira mensagem. O NICO continua disponivel depois de uma escolha ou tomada humana e fora do piloto. Nao alterar triggers, contadores de controle, regras GLPI, permissoes, Broker compartilhado ou prazos para admitir intervencoes desconhecidas.

A auditoria do caminho registra somente IDs operacionais e resultados das verificacoes. Nao registrar texto da conversa, telefone, token, segredo ou fingerprint da credencial.

## Recuperacao explicitamente revisada

Uma entrada antiga afetada por essa anotacao pode ser recuperada uma vez, informando protocolo, menu e revisao conferidos. Exigir a origem autenticada ainda valida, a mesma configuracao sem categoria, a anotacao NICO correspondente a entrada, apenas saudacao com protocolo e menu entregues, dez minutos ja decorridos, nenhum novo retorno e nenhuma demanda, comando ou vinculo GLPI existente. A revisao deve explicar exatamente os dois espelhos e a anotacao. Troca humana, controle extra ou credencial alterada bloqueiam a recuperacao.

Conservar episodio e protocolo. Registrar a revisao, armar o prazo original do menu e deixar o job e o ledger idempotentes existentes criarem e solucionarem um unico chamado. Nao reenviar saudacao, forjar entrada, ajustar horarios de mensagens ou chamar GLPI dentro do lock. Essa recuperacao nao representa o aceite de um novo teste fisico de 600 segundos.

## Evidencia pendente

A regressao de recuperacao falhou por ausencia do executor em fdab99e e 117fb08. A correcao deve passar a suite completa, laboratorio GLPI 10, publicacao por SHA e gates da imagem antes do deploy apenas do JRC Branef. O aceite final exige novo oi no canal de teste, prazo real de 600 segundos e consulta que encontre exatamente um chamado Solucionado, sem categoria. Preservar a evidencia anterior de falha e os chamados humanos ja conciliados.

## Complemento: checksum configurado divergente

A tentativa protegida em producao recusou a recuperacao antes de criar demanda ou chamado. As outras verificacoes passaram, mas o checksum armazenado e configurado diferia em um caractere do menu realmente entregue. A configuracao deve usar o digest calculado do texto aprovado, sem normalizar ou aceitar menus diferentes.

A recuperacao aceita opcionalmente o checksum anterior explicitamente conferido. Exigir formato SHA-256, igualdade com o valor preservado no episodio e menu entregue exatamente igual ao checksum atual do ambiente. Registrar o checksum anterior na revisao e armar somente esse episodio com o digest atual. Sem essa revisao, a divergencia continua bloqueada. Todos os demais controles de origem, permissao, ausencia de trabalho remoto, revisao e tempo permanecem obrigatorios.

A regressao 2bafcce, CI 48861054099, passou no lint e falhou no caso positivo de revisao explicita por parametro ainda inexistente (12 testes, 73 assercoes, 1 erro). Os casos negativos cobrem checksum anterior incorreto e alteracao do menu entregue. O novo aceite depende novamente de CI, laboratorio, imagem, implantacao e teste fisico.

## Complemento: atribuicao automatica confirmada pela origem

O prazo recuperado executou e a API confirmou uma criacao unica. O executor reteve a confirmacao porque o payload pedia Novo (1) e o GLPI gravou Atribuido (2) ao incluir o grupo. A leitura de todos os campos solicitados identificou somente essa diferenca; o marcador de correlacao e o conteudo normalizado permaneceram iguais. Nao alterar as regras GLPI nem reenviar a criacao.

O readback reconhece exclusivamente a transicao 1 para 2 de uma criacao de inatividade no escopo Branef selecionado. Exigir demanda, episodio UUID, criador, configuracao, origem e credencial ainda validos, marcador da mesma gravacao e vinculo de grupo atribuido confirmado e autorizado pela API. Qualquer outra diferenca continua bloqueada. Registrar a transicao e os IDs de grupo no recibo. O comparador anterior de SLAs permanece preservado.

A recuperacao da gravacao conhecida recebe protocolo, comando e ID remoto explicitos. Sob lock da demanda, revalida a origem, concilia por GET, conserva payload e fingerprint e recoloca apenas a entrega original na fila. O ledger da criacao ja confirmada impede outro POST de Ticket. A solucao continua sendo registrada pelo executor normal, no mesmo chamado. Troca humana, destino incorreto, mudanca de origem ou dados divergentes impedem a retomada.

A regressao dcd8645, CI 48871603376, reproduziu Expected confirmed / Actual indeterminate e a ausencia da retomada: 20 testes, 108 assercoes, 3 falhas e 1 erro. Os novos gates incluem ausencia de grupo, status diferente, prioridade alterada e escopo fora do piloto. Implantacao e novo ensaio fisico continuam pendentes de CI, laboratorio e imagem aprovados.
