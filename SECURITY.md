# Sicherheit

Codex On Call ist für ein vertrauenswürdiges lokales WLAN gedacht. Der
Mac-Helfer bindet sich an das LAN. Der Aktions-Endpunkt erlaubt ausschliesslich
`wake`, `codex`, `claude` und `all`.

- Der sechsstellige Pairing-Code läuft nach zehn Minuten ab und ist einmalig.
- Der langfristige Geräteschlüssel wird mit einem flüchtigen X25519-Schlüssel
  ausgehandelt und per AES-256-GCM an das Handy übertragen.
- Jede Aktion ist per HMAC-SHA256 signiert, maximal 90 Sekunden gültig und
  durch eine Nonce gegen Replay geschützt.
- Der Schlüssel liegt auf iOS/Android im sicheren Systemspeicher und auf macOS
  in einer Datei mit Modus `0600`.
- Aktionen sind auf 30 Anfragen pro Minute begrenzt.
- Für die Claude-Nutzungsanzeige werden nur lokale Prozent- und
  Reset-Messdateien gelesen. Organisationskennungen werden ignoriert;
  Schlüsselbund, Claude-Cookies und Anmeldetokens werden nicht gelesen.

Die lokale Verbindung verwendet bewusst HTTP, weil mobile Betriebssysteme ein
selbst signiertes Zertifikat nicht ohne zusätzliche Vertrauensinstallation
akzeptieren. Der Geräteschlüssel wird nach dem Pairing nie übertragen; dennoch
sollte die App nicht in öffentlichen oder fremden WLANs benutzt werden.

## Chat

Gekoppelte Geräte können signierte Nachrichten an `POST /v1/chat/claude` und
`POST /v1/chat/codex` senden. Für beide Endpunkte zusammen gilt ein Limit von
sechs Anfragen pro Minute. Der Helfer übergibt den Nachrichtentext über die
Standardeingabe an die CLI. Claude erhält `--tools ""`. Neue Codex-Sitzungen
starten mit `--sandbox read-only`.

## Fernzugriff

Der optionale Fernzugriff nutzt Tailscale Serve mit einer gültigen
`https://…ts.net`-Adresse. Serve bleibt auf das private Tailnet beschränkt und
unterliegt dessen Zugriffsregeln. Die App akzeptiert für den Fernzugriff nur
HTTPS-Adressen; die vorhandene HMAC-Signatur, Nonce-Prüfung, Zeitgrenze,
Aktions-Allowlist und Rate-Limitierung gelten unverändert.

Das Setup verwendet ausdrücklich **Tailscale Serve**, nicht den öffentlichen
Tailscale Funnel und keine Router-Portfreigabe. Die Bereitschaft auf dem Mac
verhindert Systemschlaf nur bei Netzbetrieb und verhindert nicht, dass das
Display schläft.
