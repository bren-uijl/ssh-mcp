# SSH MCP op een Raspberry Pi

Een publieke installer voor [ssh-mcp](https://github.com/tufantunc/ssh-mcp) op Raspberry Pi OS en andere Debian-systemen. De installer zet versie **2.35.0** via npm neer en maakt een **admin-/schrijfprofiel** dat via SSH als **root** verbindt met `127.0.0.1`.

> **Waarschuwing:** root en schrijftoegang zijn zeer krachtig. Upstream raadt een root-account juist af. Deze repository doet het bewust op verzoek van de repository-eigenaar. Daarom blijven `approvalPolicy = "ask-all"`, een dagquota van 200 commando's en de ingebouwde weigeringsregels van upstream behouden. Gebruik dit alleen op een Pi waarvan jij de beheerder bent.

Deze repository bevat geen privéconfiguratie, tokens, privé-sleutels of interne serviceroutes.

## Snel installeren

Vereisten: Raspberry Pi OS of Debian, `apt-get`, systemd, internet en een account met sudo. Node.js 20.6 of nieuwer is nodig. De installer controleert dat en stopt met een duidelijke melding als de versie te oud is.

```bash
git clone https://github.com/bren-uijl/ssh-mcp.git
cd ssh-mcp
sudo bash install.sh
python3 verify.py
```

Voer `verify.py` uit als je gewone gebruiker, dus **niet** met sudo. De MCP-client moet MCP-elicitation ondersteunen, want `ask-all` vraagt goedkeuring voor commando's.

## Wat de installer doet

- Installeert ontbrekende pakketten voor Node.js, npm, OpenSSH en Python.
- Installeert `ssh-mcp@2.35.0` globaal via npm.
- Gebruikt standaard **root** als SSH-doel op `127.0.0.1`.
- Maakt een ed25519-sleutel in `~/.ssh/ssh-mcp-ed25519` van je gewone account. De privé-sleutel blijft daar met rechten `600`.
- Voegt alleen de publieke sleutel toe aan `~root/.ssh/authorized_keys`, met maprechten `700` en bestandsrechten `600`. Bestaande sleutels blijven behouden.
- Controleert de effectieve SSH-policy voor `root@127.0.0.1`. Als root-login volledig is uitgeschakeld, zet de installer `/etc/ssh/sshd_config.d/ssh-mcp-root.conf` met `PermitRootLogin prohibit-password`, valideert de configuratie met `sshd -t`, herlaadt SSH en controleert het resultaat opnieuw.
- Zet **geen** root-wachtwoordlogin aan. Een reeds bestaande ruimere root-policy wordt niet stilzwijgend versmald; een afwijkend bestaand dropinbestand wordt niet overschreven.
- Schrijft `~/.config/ssh-mcp/config.toml` met maprechten `700` en bestandsrechten `600`.
- Zet `role = "admin"`, `readOnly = false`, `approvalPolicy = "ask-all"` en een dagquota van 200 commando's. Een expliciete `prod`-rolebinding staat ook `privileged` toe.
- Behoudt bestaande sleutels en een configuratie met de markering `# ssh-mcp-installer: admin-write-v2`. Opnieuw installeren is idempotent.

Er wordt geen HTTP-poort opengezet en geen publieke tunnel aangemaakt. Het MCP-proces draait als je gewone gebruiker; alleen de SSH-sessie naar de eigen Pi gebruikt root.

## Bestaande read-only installatie migreren

Een oudere configuratie zonder de markering `# ssh-mcp-installer: admin-write-v2` wordt niet stilzwijgend overschreven. Een gewone herinstallatie stopt daarom voordat er iets wordt gewijzigd, met een uitleg. Migreer bewust met:

```bash
sudo env SSH_MCP_MIGRATE_TO_ADMIN=1 bash install.sh
python3 verify.py
```

De installer maakt eerst een back-up met rechten `600` in `~/.config/ssh-mcp/`, met de naam `config.toml.pre-admin-<datum>-<proces>.bak`, en schrijft daarna de admin-/schrijfconfiguratie. Een eventuele oude aparte gebruiker `ssh-mcp` wordt **niet** automatisch verwijderd.

## Wat de verificatie bewijst

`verify.py` start de echte MCP-server via stdio en controleert:

1. de MCP `initialize`-handshake met elicitation;
2. `tools/list`, inclusief `read-command` en `run-command`;
3. een echte `read-command` met `id -u` via SSH, waarbij de output exact `0` moet zijn;
4. een echte `run-command` die een uniek tijdelijk bestand in `/tmp` schrijft, terugleest en opruimt, met afzonderlijke succesmarkeringen voor schrijven en opruimen.

De verifier keurt uitsluitend de exact vastgelegde testcommando's goed. Een onverwachte of uitgebreide goedkeuringsvraag wordt geweigerd. De unittests gebruiken een MCP-double en testen ook niet-root output, toolfouten, een kwaadaardig uitgebreide goedkeuring en een ontbrekende opruimbevestiging.

Voer alle lokale controles uit met:

```bash
sudo bash test/run.sh
```

Zonder root slaat de runner alleen de gemockte installertests over. De installertests gebruiken mocks voor systeemcommando's en bewijzen dus geen werking op een schone fysieke Pi.

## Configuratie aanpassen

De configuratie staat op:

```text
~/.config/ssh-mcp/config.toml
```

Een apart voorbeeld staat in [`config.example.toml`](config.example.toml). `SSH_MCP_TARGET_USER` kan een ander SSH-doel kiezen, maar de installer geeft die gebruiker geen extra sudo-rechten. Root is de standaard voor deze bewust administratieve installatie.

Zet `approvalPolicy` niet op `auto` en open geen onbeveiligde MCP-poort. Na een wijziging:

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
