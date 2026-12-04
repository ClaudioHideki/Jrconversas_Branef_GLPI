# Classificação da URA na transferência humana da Branef

Na revisão `da2c148`, a URA já conhecia o assunto ao oferecer CPF ou CNPJ. Escolher o atendente nesse menu seguia pelos nós `collect_team1`, `collect_team2` ou `collect_team4`, que transmitiam somente o destino da transferência. O Resolver consultava a demanda integral e começava com categoria e assunto vazios quando a coleta havia sido interrompida. A interface também encerrava automaticamente quando encontrava uma demanda vinculada.

A candidata de grafo da Branef transmite os códigos de sistema, perfil e localização ao seguir diretamente para a equipe. Quando a escolha está completa, também transmite motivo, assunto e dados de classificação. Uma saída anterior à escolha limpa os valores que poderiam ter sobrado de uma navegação anterior. A triagem por esgotamento de tentativas continua sem essa classificação. Os campos pessoais seguem vazios em toda transferência parcial, inclusive após a tela de revisão.

O Conversas confere a configuração corrente, sua revisão e a caixa da conta habilitada. No atendimento em aberto, guarda a seleção validada pelo catálogo. A coleta parcial transfere a conversa sem gerar uma demanda de envio ao GLPI. No Resolver, uma única rota autorizada pode aparecer pré-selecionada. O atendente pode editar o assunto. Quando a URA já criou uma demanda, o Resolver mantém a categoria vinculada e permite revisar o assunto antes de confirmar. Uma conversa antiga cujo grafo transmitiu somente a fila requer escolha manual.

## Etiquetas

O encaminhamento procura a etiqueta na própria conta pelo título nativo e pela cor. Acrescenta a etiqueta correspondente às demais da conversa. A ausência da definição ou uma cor divergente preserva a transferência humana e exige conferência do catálogo de etiquetas.

| Definição aprovada | Título nativo | Cor |
| --- | --- | --- |
| Admin SISVISA | `admin-sisvisa` | `#EB144C` |
| Admin SIVISA+ | `admin-sivisa-plus` | `#FCB900` |
| Regulado Maringá | `regulado-maringa` | `#FCB900` |
| Regulado SISVISA | `regulado-sisvisa` | `#F78DA7` |
| Regulado SISVISA+ Itabuna | `regulado-sisvisa-plus-itabuna` | `#FFFF00` |
| Regulado SIVISA+ Alagoinhas | `regulado-sivisa-plus-alagoinhas` | `#FFF000` |
| PGCP | `pgcp` | `#0693E3` |

## Regressão

Os testes Rails usam PostgreSQL, Redis e uma fonte GLPI simulada. O caso SISVISA, Bahia, regulado, Dúvida, Acesso e Cadastro verifica o encaminhamento sem CPF, a etiqueta junto a uma etiqueta anterior, a ausência de nova demanda e o preenchimento da categoria 58. Após a confirmação do atendente, o caso verifica o assunto editado e um chamado em Planejado, inclusive após repetir o job. Os testes também cobrem conflito de cor, revisão obsoleta, outro atendimento do mesmo contato, caixa fora do escopo e rotas duplicadas.

```sh
bundle exec ruby test/jrc_service_desk/intake_branef_route_handoff_integration.rb
bundle exec ruby test/jrc_service_desk/intake_selection_without_identifier_test.rb
pnpm vitest run app/javascript/dashboard/components/buttons/ResolveAction.spec.js
```

O aceite operacional exige observar uma nova transferência em uma caixa Branef com o grafo e a aplicação correspondentes.
