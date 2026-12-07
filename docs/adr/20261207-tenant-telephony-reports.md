# Relatórios gerenciais de telefonia por conta

## Decisão

Estender a integração HoduPBX existente com habilitação gerencial independente do histórico individual, formato de data e fuso configuráveis. Ramais exclusivamente gerenciais não exigem cadastro ou senha SIP. Não alterar cadastros SIP nem habilitar histórico individual implicitamente.

Relatórios são snapshots temporários, gerados em job, restritos a administradores da própria conta. Consultas, resultados e downloads exigem habilitação, configuração e vínculos ainda vigentes. Alteração da configuração invalida snapshots anteriores. O contrato do provedor não comprova unicidade entre ramais; exibir registros por ramal e total único indisponível.

## Base e aceite

Base Branef 0b836ac4083de9671ac273a9770c9bfe3c574ffc, confirmada em Rails e nos digests de Rails/Sidekiq em 07/12/2026. Especificação fornecida no pacote de telefonia de 07/12. Contrato documentado: POST callLog v1.4/TENANT com datas ISO; preservar formato legado como padrão dos registros existentes.

Publicação, implantação, configuração protegida do token e homologação real são etapas separadas. Nenhum dado de referência é fallback de produção. Não usar gravações, tarifas ou eventos de fila sem contrato e autorização próprios.
