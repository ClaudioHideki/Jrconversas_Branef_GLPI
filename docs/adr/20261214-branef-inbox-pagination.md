# Paginação do Atendimento da Branef

Com o histórico selecionado, a consulta administrativa da caixa retornava 25 conversas na primeira página e uma na segunda. A interface mostrava só o total carregado. Ao selecionar Bot, ela também substituía o responsável e a situação pelos filtros gerais. Para o agente consultado, as duas conversas resolvidas coincidiam com o escopo de atribuição e compartilhamento disponível.

A lista do Atendimento usa um recorte de servidor habilitado exclusivamente na conta Branef configurada. A consulta aplica as caixas, o estado, o tipo e a atribuição antes do limite da página. O agente usa sua atribuição ou o compartilhamento autorizado, e a supervisão existente fica restrita às caixas delegadas. A metadata devolve o total do recorte e indica a existência de próxima página. A troca de tipo preserva os demais filtros.

Os testes reproduzem a troca incorreta dos filtros e cobrem a segunda página e o contador para administrador e agente. CI Rails, imagem e homologação em produção são evidências independentes.
