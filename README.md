# Codex On Call

Eine kleine Flutter-App, die dieses MacBook im lokalen WLAN weckt und Codex
sowie Claude öffnet.

## Was enthalten ist

- `mobile/`: Flutter-App für iOS und Android
- `mac_agent/`: lokaler, abgesicherter macOS-Helfer
- `packages/codex_on_call_protocol/`: gemeinsame Pairing- und Signaturlogik
- `scripts/install-macos-agent.sh`: installiert den Helfer als LaunchAgent
- `scripts/install-claude-usage-statusline.sh`: macht das Claude-Kontingent
  messbar (siehe unten)

Die Startseite hat einen grossen Button **Alles starten** sowie einzelne
Buttons für **Mac wecken**, **Codex** und **Claude**. Über **Codex-Chat** und
**Claude-Chat** lässt sich zusätzlich direkt aus der App heraus mit den
beiden CLIs auf dem Mac schreiben, ohne Terminal (siehe unten).

Zusätzlich zeigt die App die echte, lokal gelesene Codex- und Claude-Nutzung
mit Reset-Countdown. Sie prüft auf Android alle 15 Minuten im Hintergrund und
benachrichtigt bei aufgebrauchtem sowie zurückgesetztem Kontingent. Ist die
Claude-Messung (siehe unten) nicht eingerichtet, kann in der App stattdessen
bei einem gemeldeten Claude-Limit ein ehrlicher 5-Stunden-Timer gestartet
werden, statt einen Verbrauchswert zu schätzen.

## Direkt mit Claude und Codex chatten

Die Buttons **Codex-Chat** und **Claude-Chat** öffnen in der App einen
Chatverlauf, der Nachrichten signiert an den Mac-Helfer schickt. Dieser ruft
dort `claude -p`/`codex exec` nicht-interaktiv auf, wartet auf die Antwort und
schickt nur den Text zurück ans Handy. Der Helfer merkt sich pro Werkzeug die
zuletzt genutzte Sitzungs-ID, sodass ein Gespräch über mehrere Nachrichten
hinweg zusammenhängt; das Aktualisieren-Symbol oben rechts startet ein neues
Gespräch. Anfragen für dasselbe Werkzeug laufen nacheinander ab, damit keine
zwei Prozesse dieselbe Sitzung gleichzeitig fortsetzen.

Aus Sicherheitsgründen läuft der Chat mit eingeschränkten Rechten: Claude
bekommt `--tools ""` (keine Werkzeuge, reines Gespräch) und Codex startet neue
Sitzungen mit `--sandbox read-only` (keine Dateiänderungen). Wer vom Handy aus
auch Dateien bearbeiten lassen möchte, kann die Flags in
`mac_agent/lib/src/chat.dart` anpassen — das ist dann bewusst weniger
abgesichert, weil Codex/Claude ohne Rückfrage auf dem Mac agieren.

## Claude-Kontingent messbar machen

Der Mac-Helfer liest automatisch den von Claude Desktop gepflegten lokalen
Nutzungsverlauf. Dadurch erscheinen die aktuellen Prozentwerte des
5-Stunden- und 7-Tage-Fensters in der App, ohne Claude-Cookies oder
Anmeldedaten auszulesen. Eine Messung wird nach 20 Minuten ohne neues
Desktop-Sample bewusst als veraltet markiert.

Für genaue Reset-Zeitpunkte und als Rückfall kann zusätzlich das dokumentierte
`rate_limits`-Feld von Claude Code verwendet werden. Es enthält
`used_percentage` und `resets_at` für beide Fenster (siehe
[Claude-Code-Doku](https://code.claude.com/docs/en/statusline)). Einmalig
einrichten:

```bash
./scripts/install-claude-usage-statusline.sh
```

Das Skript installiert `scripts/claude-usage-statusline.sh` als
`statusLine`-Befehl in `~/.claude/settings.json` (mit `refreshInterval: 60`) und
schreibt bei jedem Aufruf die aktuellen Rate-Limits nach
`~/Library/Application Support/CodexOnCall/claude-usage.json`. Der `mac_agent`
kombiniert gültige Reset-Zeitpunkte daraus mit den frischeren Prozentwerten von
Claude Desktop. Ein abgelaufener Reset-Zeitpunkt wird ignoriert; für das
5-Stunden-Fenster kann der Helfer den nächsten Reset aus dem lokalen Verlauf
ableiten. Ist bereits eine eigene `statusLine` konfiguriert, bricht das Skript
ab und zeigt an, was ergänzt werden muss.

## Auf diesem Mac installieren

```bash
chmod +x scripts/*.sh
./scripts/install-macos-agent.sh
```

Beim ersten Start zeigt das Skript die lokale IP-Adresse und einen
sechsstelligen Code. In der Handy-App werden genau diese beiden Werte
eingetragen. Mac und Handy müssen im selben WLAN sein.

Falls der Code abgelaufen ist:

```bash
./scripts/new-pairing-code.sh
```

## Aus einem anderen WLAN starten

Nach dem lokalen Pairing kann die App den Mac auch über verschiedene WLANs
erreichen. Dafür wird [Tailscale](https://tailscale.com/download) als privates
Gerätenetz verwendet; es wird kein Port öffentlich ins Internet geöffnet.

1. Tailscale auf Mac und Handy installieren und beide mit demselben Konto
   verbinden.
2. Den Mac-Helfer wie oben installieren.
3. Auf dem Mac ausführen:

   ```bash
   chmod +x scripts/setup-remote-access.sh
   ./scripts/setup-remote-access.sh
   ```

4. Die ausgegebene `https://…ts.net`-Adresse in der Handy-App über das
   Weltkugel-Symbol beim Mac eintragen.

Unter **Verbindungsweg** kann danach zwischen **Auto**, **Tailscale** und
**Lokal** gewählt werden. Auto probiert zuerst den privaten HTTPS-Weg und fällt
auf die lokale Adresse zurück. Tailscale und Lokal verwenden strikt nur den
jeweils ausgewählten Weg. Für den Fernzugriff muss Tailscale auf dem Handy aktiv
sein. Das Skript hält den aufgeklappten Mac am Netzteil netzwerkbereit, während
das Display weiterhin schlafen darf; auf Akku wird der Ruhezustand nicht
verhindert.

## Handy-App starten

Android-Handy per USB anschliessen, USB-Debugging bestätigen und dann:

```bash
cd mobile
flutter devices
flutter run -d <DEVICE_ID>
```

Für ein iPhone: Gerät entsperren, diesem Mac vertrauen, Developer Mode
aktivieren und denselben `flutter run`-Befehl verwenden. Das Projekt nutzt die
lokale iOS-Netzwerkfreigabe und Android-Internetfreigabe bereits.

## Entwicklungsmodus

Falls der installierte Helfer nicht läuft, kann ein neues Pairing-Fenster direkt
im Terminal gestartet werden:

```bash
./scripts/dev-pair.sh
```

## Tests

```bash
(cd packages/codex_on_call_protocol && dart test)
(cd mac_agent && dart test)
(cd mobile && flutter test)
```

## Wichtige Grenze beim Aufwecken

Der HTTP-Aufweckbefehl funktioniert, solange der Mac im WLAN erreichbar ist.
Zusätzlich sendet die App ein Wake-on-LAN-Magic-Packet. Auf einem MacBook klappt
das aus dem Ruhezustand am zuverlässigsten mit aufgeklapptem Display,
aktiviertem **Bei Netzwerkzugriff aufwachen** und angeschlossenem Netzteil.
Ein ausgeschalteter Mac kann damit nicht gestartet werden.

Wake-on-LAN kann nicht über beliebige WLAN-Grenzen übertragen werden. Der
Fernzugriffsmodus löst das, indem der aufgeklappte Mac am Netzteil erreichbar
bleibt und die signierte Aktion über Tailscale HTTPS erhält. Ein bereits
vollständig schlafender oder ausgeschalteter Mac kann aus einem anderen WLAN
ohne zusätzliches, ständig eingeschaltetes Gerät im Zielnetz nicht geweckt
werden.

Weitere Details stehen in [SECURITY.md](SECURITY.md).
