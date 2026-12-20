# OpenOL Duo no Windows

O mesmo `Jogar_OpenOL_Duo.bat` serve para os dois jogadores.

1. Tenham o Outlast e a DLC instalados na Steam, com a Steam online.
2. O anfitrião abre o BAT, escolhe `1` e aguarda o código.
3. O convidado abre o BAT, escolhe `2` e digita esse código. O BAT lembra o código nos próximos usos.
4. Os dois abrem **Multiplayer > Connect**, com `127.0.0.1:7777` e sala `PUBLIC` já preenchidos.
5. Mantenham a janela do BAT aberta. `R` reabre o jogo caso seja fechado. `Q` encerra a sessão.

O BAT verifica o cliente oficial 2.2.0, restaura arquivos modificados com uma cópia de segurança, instala o relay Duo no anfitrião e usa o Porthole Standalone para transportar a porta UDP 7777. O relay Duo 0.2.0 inclui as tentativas automáticas de ressincronização após uma reconexão. A detecção de mundos divergentes durante uma conexão silenciosa exige o cliente compilado a partir da branch `feature/automatic-resync`.

As versões do relay são publicadas nesta branch em `release.json`. O BAT consulta esse arquivo ao iniciar, baixa a versão publicada e verifica o SHA-256. As versões anteriores ficam disponíveis no histórico do Git. O cliente original da Steam e sua DLC são necessários.

Os backups dos arquivos do jogo ficam em `Outlast/OpenOL_Backups`. Os binários, o estado do relay e os logs da sessão ficam em `%LOCALAPPDATA%/OpenOL-Duo`.
