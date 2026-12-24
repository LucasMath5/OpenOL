# OpenOL Duo no Windows

O mesmo `Jogar_OpenOL_Duo.bat` serve para os dois jogadores.

1. Tenham o Outlast e a DLC instalados na Steam, com a Steam online.
2. O anfitrião abre o BAT, escolhe `1` e aguarda o código.
3. O convidado abre o BAT, escolhe `2` e digita esse código. O BAT lembra o código nos próximos usos.
4. Os dois abrem **Multiplayer > Connect**, com `127.0.0.1:7777` e sala `PUBLIC` já preenchidos. Cada jogador precisa de um nome próprio. O BAT reaproveita o nome do perfil de voz, do jogo ou da Steam. Se a janela de voz solicitar o nome, confirme o sugerido com Enter. Ele precisa coincidir com o campo **Username** no jogo.
5. Mantenham a janela do BAT aberta. `R` reabre o jogo caso seja fechado. `Q` encerra a sessão.

O BAT verifica o cliente oficial 2.2.0, restaura arquivos modificados com uma cópia de segurança, instala o relay Duo no anfitrião e usa o Porthole Standalone para transportar a porta UDP 7777.

## Versões do relay

| Versão | Melhoria |
|---|---|
| 0.4.1-preview | Voz automática por sensibilidade, calibração em duas etapas e limiar manual. |
| 0.4.0-preview | Voz por proximidade, áudio direcional, microfone calibrado e eventos de ruído para a IA. |
| 0.3.0-preview | Checkpoint compartilhado. Quem morrer ou reconectar retorna ao último checkpoint válido da dupla. O jogador que continua vivo permanece na partida. |
| 0.2.0-preview | Tentativas automáticas de ressincronização após uma reconexão. |

O checkpoint compartilhado fica na memória do relay enquanto a sala está ativa. Um jogador que ainda está alcançando o checkpoint atual não pode fazer o progresso da dupla voltar a um ponto anterior. A detecção de mundos divergentes durante uma conexão silenciosa exige o cliente compilado a partir da branch `feature/automatic-resync`.

O BAT consulta `release.json` ao iniciar, baixa a versão mais recente e verifica o SHA-256. Se uma atualização apresentar problemas, o anfitrião pode escolher a opção `4`, selecionar a versão anterior e então usar `1` para criar a partida. O cliente original da Steam e sua DLC são necessários.

## Voz por proximidade

Na versão 0.4.1-preview, os dois jogadores podem pressionar Enter no BAT para usar a voz automática ou escolher `N` para jogar sem voz. Na primeira execução, confirmem o nome exibido no OpenOL e façam a calibração em duas etapas. Fiquem em silêncio por 5 segundos e falem normalmente por 4 segundos. A versão anterior já registrou essas duas medidas e elas são reaproveitadas no mesmo microfone. O áudio da calibração fica apenas na memória local.

| Controles | Ação |
|---|---|
| F8 | Alternar entre voz automática e mudo. Inicia em modo automático. |
| T, na janela de voz | Digitar um limiar de -90 a -1 dBFS ou `A` para voltar ao automático. |
| C, na janela de voz | Recalibrar o microfone. |
| N, na janela de voz | Corrigir o nome do jogador. |
| V, na janela do BAT | Reabrir a voz se ela tiver sido fechada. |

O limiar é salvo no perfil local. Se o microfone captar demais o ambiente, subam o limiar de -40 para -35 dBFS. Para captar uma voz mais baixa, reduzam para -45 dBFS. A intensidade é estimada em relação à voz normal. Os alcances iniciais são 2 m (sussurro), 8 m (conversa), 15 m (voz alta) e 25 m (grito). O volume diminui com a distância e o áudio muda de lado de acordo com a posição do parceiro. Usem fones para evitar retorno de áudio pelo microfone.

## Audição dos inimigos

O cliente oficial OpenOL 2.2.0 permite conversar por proximidade. Para os inimigos ouvirem a dupla, é preciso compilar o cliente da branch `feature/enemy-hearing` com o código-fonte completo do Outlast, conforme o [guia de compilação](../docs/BUILD.md). O BAT atual restaura o cliente oficial. Faça o teste em uma instalação separada com o relay Duo 0.4.1-preview.

O relay envia a intensidade e a posição de quem falou ao cliente que controla a IA. Esse papel pode passar de um jogador para o outro. Para testar a troca, usem o cliente compilado nos dois PCs e mantenham a sincronização de inimigos ativa.

O inimigo pode investigar o local de onde veio a voz. Os limites iniciais de distância são os mesmos do chat. A audição e o estado de alerta de cada inimigo influenciam a distância efetiva. Uma parede no trajeto reduz o alcance calculado pela IA em 65%. Esse valor é experimental.

Para comparar as reações, fiquem fora do campo de visão de um inimigo em patrulha e permaneçam parados. Primeiro usem F8 para silenciar os dois microfones. Depois ativem um de cada vez e falem perto do mesmo inimigo. Repitam com uma parede entre vocês e o inimigo, e após uma reconexão. A reação esperada é uma investigação da posição de quem falou.

Para ajustar a sensibilidade de uma classe, use a seção `[OLGame.OLVoiceHearing]` do arquivo `OLMultiplayer.ini` no cliente que controla a IA. O nome da classe é a chave. O padrão é `1.0`, `0.0` desativa a audição da voz e `2.0` dobra o alcance inicial.

Os backups dos arquivos do jogo ficam em `Outlast/OpenOL_Backups`. Os binários, o estado do relay e os logs da sessão ficam em `%LOCALAPPDATA%/OpenOL-Duo`.
