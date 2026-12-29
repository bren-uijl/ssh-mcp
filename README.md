# SSH MCP op een Raspberry Pi

Een publieke, veilige installer voor [ssh-mcp](https://github.com/tufantunc/ssh-mcp) op Raspberry Pi OS en andere Debian-systemen. De installer zet versie **2.35.0** via npm neer en maakt een **read-only** profiel voor een aparte gebruiker zonder sudo.

Deze repository bevat geen privéconfiguratie, tokens, privé-sleutels of interne serviceroutes.

## Snel installeren

Vereisten: Raspberry Pi OS of Debian, `apt-get`, systemd, internet en een account met sudo. Node.js 20.6 of nieuwer is nodig. De installer controleert dat en stopt met een duidelijke melding als de versie te oud is.

```bash
git clone https://github.com/bren-uijl/ssh-mcp.git
cd ssh-mcp
sudo bash install.sh
python3 verify.py
```

Voer `verify.py` uit als je gewone gebruiker, dus **niet** met sudo.

## Wat de installer doet

- Installeert ontbrekende pakketten voor Node.js, npm, OpenSSH en Python.
- Installeert `ssh-mcp@2.35.0` globaal via npm.
- Maakt de systeemgebruiker `ssh-mcp` met een bash-shell, zonder wachtwoord en zonder sudo.
- Maakt een ed25519-sleutel in `~/.ssh/ssh-mcp-ed25519` van je eigen account.
- Geeft die sleutel uitsluitend toegang tot de aparte gebruiker `ssh-mcp` op `127.0.0.1`.
- Schrijft `~/.config/ssh-mcp/config.toml` met maprechten `700` en bestandsrechten `600`.
- Zet `role = "viewer"`, `readOnly = true`, `approvalPolicy = "ask-all"` en een dagquota van 200 commando's.
- Behoudt een bestaande configuratie en bestaande sleutels. De installer is idempotent.

Er wordt geen HTTP-poort opengezet en geen publieke tunnel aangemaakt.

## Wat de verificatie bewijst

`verify.py` start de echte MCP-server via stdio en controleert:

1. de MCP `initialize`-handshake;
2. `tools/list`, inclusief `read-command`;
3. een echte `read-command` met `hostname` via SSH naar het ingestelde profiel.

De unit tests gebruiken een MCP-double en controleren ook dat een toolfout niet ten onrechte als succes wordt gemeld. De GitHub Actions-workflow voert daarnaast de installer en de echte end-to-end verificatie uit op een schone Ubuntu-runner.

## Configuratie aanpassen

De configuratie staat op:

```text
~/.config/ssh-mcp/config.toml
```

Een apart voorbeeld staat in [`config.example.toml`](config.example.toml). Laat `readOnly = true` en `role = "viewer"` staan als je alleen-lezen toegang wilt. Gebruik geen root als SSH-doel en zet `approvalPolicy` niet op `auto` voor een productiesysteem.

Na een wijziging:

```bash
chmod 700 ~/.config/ssh-mcp
chmod 600 ~/.config/ssh-mcp/config.toml
python3 verify.py
```

## Vibe of een andere client op afstand

De standaard is stdio, bedoeld voor een MCP-client op dezelfde Pi. Voor een client op een ander apparaat biedt upstream een HTTP-transport. Zet dat alleen achter een geauthenticeerde TLS-verbinding of privétunnel, bijvoorbeeld via je eigen reverse proxy. Stel poort 8097 of een andere MCP-poort nooit onbeveiligd open op internet. Zie de transport- en securitydocumentatie in de [upstream repository](https://github.com/tufantunc/ssh-mcp).

## Upstream en beveiliging

De eigenlijke MCP-server is opensource van Tufan Tunç en staat onder de MIT-licentie. Deze installer wijzigt die server niet. Versie 2.35.0 is bewust gekozen omdat die release een securityfix voor [GHSA-m936-hxwh-7m93](https://github.com/tufantunc/ssh-mcp/security/advisories/GHSA-m936-hxwh-7m93) bevat.

Zie [`NOTICE.md`](NOTICE.md) voor de herkomst en [`UPSTREAM-LICENSE`](UPSTREAM-LICENSE) voor de upstream-licentie.
