# Herkomst

De MCP-server zelf is `ssh-mcp` van Tufan Tunç en wordt ongewijzigd via npm geïnstalleerd:

- Broncode: https://github.com/tufantunc/ssh-mcp
- Licentie: MIT, zie `UPSTREAM-LICENSE`
- Geïnstalleerde versie door `install.sh`: 2.35.0

Deze repository bevat de Raspberry Pi-installer, een admin-/schrijfconfiguratie met root als standaard SSH-doel, verificatiescripts en tests. Upstream raadt root af; deze bewuste keuze is gedocumenteerd in `README.md`. `ask-all`, quota en de ingebouwde weigeringsregels blijven behouden.

Er zijn geen privéconfiguraties, bearer tokens, SSH-sleutels, interne hostnamen of familieroutes opgenomen.
