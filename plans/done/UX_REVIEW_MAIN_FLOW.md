# UX Review: Haupt-Flow (Start → erste Messung) — 2026-12-10

## Status

Done 2026-12-10, commit `c063533`: all 15 findings implemented; outcome per finding in §"Umsetzung". Not verified on hardware: the edge trigger. This report is written in German, deviating from the English documentation rule (`AGENTS.md` §"Documentation structure"); it is a finished one-off analysis kept as rationale for the UX decisions and is not edited further.


Geprüft wurde der Stand im Arbeitsverzeichnis (inklusive der nicht committeten Änderungen an `AppModel`, `WaveformSurface` und Helper). Die App lief als Schema „LogicFlow Demo“ (DemoDebug) auf macOS. Screenshots liegen in [`ux-review-2026-12-10/`](ux-review-2026-12-10/).

## Annahmen

- **Nutzer:** Ein Embedded-/Hardware-Entwickler oder Maker mit einem günstigen FX2-Analyzer (WeAct Logic Analyzer V1) am Mac. Er debuggt I²C-, SPI- oder UART-Verbindungen zu einem Mikrocontroller und hat PulseView schon einmal benutzt und gehasst. Quelle: `blueprint.md` §1–2.
- **Job:** Herausfinden, *was auf der Leitung wirklich passiert*: ob ein Signal toggelt, mit welcher Frequenz und welchem Timing, welche Bytes über den Bus gehen. Ohne die App nimmt er PulseView, sigrok-cli oder ein Oszilloskop oder streut `printf` in die Firmware.
- **Moment des Werts:** Der erste Waveform-Screen nach dem Einstecken, auf dem er eine Zeit ablesen oder ein dekodiertes Byte sehen kann und dem er *glaubt*. `blueprint.md` sagt es selbst: „I plugged in the analyzer and it just worked.“

Die Annahmen sind gut belegt. Das Blueprint ist in Zielgruppe und Erfolgsdefinition ungewöhnlich klar.

## Was gut funktioniert

1. **Der Weg zum Wert ist kurz.** Gerät erkennen, Firmware laden und auf die Re-Enumeration warten passieren automatisch beim Start (`AppModel.swift:61-106`). Danach reicht **ein Klick** auf „Capture“ (oder ⌘K), und nach rund 3 s steht die Waveform da. Es gibt kein Konto, keinen Wizard und keine Kanal-Konfiguration vorab.
2. **Sinnvolle Defaults:** 8 MHz und 10 ms ergeben eine brauchbare erste Aufnahme. Nach der Aufnahme wird automatisch eingepasst, und zwei Cursor mit Δt-Anzeige liegen schon da (`AppModel.swift:446-455`). Der Nutzer sieht sofort, *dass* man messen kann.
3. **Kanal-Umbenennung ist durchdacht:** Tab/Shift-Tab springt zum nächsten Kanal, Esc bricht ab, ein leerer Name fällt auf `D<n>` zurück (`WorkspaceView.swift:218-248`, `AppModel.swift:368-373`). Die Decoder nutzen diese Namen für das automatische Mapping. Die Idee ist richtig, nur sieht man sie nicht (siehe S2-1).
4. **Die Navigation folgt den Mac-Gesten:** Pinch-Zoom, Scroll-Pan und Zoom am Mauszeiger (`WaveformSurface.swift:194-223`). Das fühlt sich nativ an und nicht nach Qt.

## Findings

### S1-1 — Der Startbildschirm widerspricht sich: „Ready to capture“ oben, „Connect your analyzer to begin“ in der Mitte
**Severity:** S1 · **Ort:** `LogicFlow/Views/WorkspaceView.swift:11-15`, `:126-129` · Screenshots `01-launch-ready-but-connect.jpg`, `02-capturing-empty-state.jpg`
**Beobachtung:** Ist das Gerät bereit, zeigt die Statusleiste „Ready to capture / Ready“. Die Fläche darunter sagt groß „Connect your analyzer to begin“ und bietet „Reconnect“ an. Grund: `EmptyWorkspaceView` erscheint immer, wenn es keine Session gibt, egal in welchem Zustand die App ist. Auch *während* der Aufnahme steht dort noch „Connect your analyzer“ (Screenshot 02).
**Warum das wehtut:** Das ist genau der Moment, in dem der Erstnutzer wissen will, ob er bereit ist. Die App liefert zwei gegensätzliche Antworten, und die größere ist falsch. Das Blueprint-Versprechen „I always know whether I am ready to capture“ bricht auf dem allerersten Bildschirm. Wer „Reconnect“ klickt, stößt einen unnötigen Scan an.
**Vorschlag:** Den Empty State an `appState` koppeln:
- `ready`: Icon, darunter „Analyzer bereit“, ein großer **Capture**-Button (⌘K) und die Zeile „8 MHz · 10 ms · 8 Kanäle“.
- `idleNoDevice`: der heutige Text.
- `uploadingFirmware`/`waitingForReenumeration`: Fortschritt mit dem Text „Analyzer wird vorbereitet …“.
- `capturing`: die live wachsende Waveform oder ein Fortschrittsbalken mit Restzeit.
**Aufwand:** S

### S1-2 — Fehlerdialoge versprechen „Retry“, „Reconnect“ oder „Review Channels“, schließen aber nur. Danach bleibt Capture gesperrt
**Severity:** S1 · **Ort:** `LogicFlow/Views/MainWindowView.swift:63-71`, `LogicFlow/ViewModels/AppModel.swift:53-55`, `:472-490`
**Beobachtung:** `Alert(... dismissButton: .default(Text(error.primaryAction)))`: Der einzige Button trägt den Aktionsnamen und ruft nur `dismissError()` auf. `secondaryAction` („Show Details“) wird nie angezeigt. Außerdem setzt *jeder* Fehler `appState = .errorRecoverable`, auch ein reiner Bedienfehler wie „Decoder mapping incomplete“ (`AppModel.swift:421-428`). `canStartCapture` ist dann `false`. Wer nach einem Decoder-Fehler wieder aufnehmen will, findet den Capture-Button grau und erfährt nicht, dass ein Klick auf „Reconnect“ ihn wieder freischaltet.
**Warum das wehtut:** Der Nutzer klickt „Retry“ und glaubt, es sei erneut versucht worden. Danach klickt er auf einen gesperrten Capture-Button und vermutet einen Hardwaredefekt. Die Statusleiste zeigt dazu „Action needed“ und „The analyzer flow can continue after a retry or fallback action.“ Das sagt nicht, *welche* Aktion gemeint ist.
**Vorschlag:** (a) `UserPresentableError` bekommt eine `primaryAction`-Closure bzw. ein Enum (`.retryPrepare`, `.reconnect`, `.focusChannels`, `.focusRateControl`), die der Alert-Button ausführt. Zweiter Button „Details“ zeigt `diagnostics` zum Kopieren. (b) Bedien- und Validierungsfehler ändern den Gerätezustand nicht. Nur Geräte- und Helper-Fehler setzen `.errorRecoverable`.
**Aufwand:** S

### S1-3 — Die Übersicht zeigt falsche Signale (Aliasing): dieselbe Aufnahme sieht je nach Fensterbreite anders aus
**Severity:** S1 · **Ort:** `LogicFlow/Views/Waveform/WaveformSurface.swift:445-448`, `:459-481` · Screenshots `03-capture-complete.jpg` vs. `05-sidebar-breaks-capture-strip.jpg`
**Beobachtung:** Es ist dieselbe Aufnahme, nur die Fensterbreite unterscheidet sich (Seitenleiste ein/aus). In Screenshot 03 ist D0 ein sauberes Rechtecksignal und D4 eine volle Fläche. In Screenshot 05 ist es umgekehrt: D0 ist eine Fläche, D4 ein scheinbar langsames Rechteck. Ursache: `summarizeBucket` prüft pro Pixel-Spalte nur Anfang, Ende und **3 Stichproben**. Ist `firstValue == lastValue`, zeichnet `drawCompressedLane` auch bei erkannter Flanke keinen senkrechten Strich. Schnelle Signale werden so zu falschen, langsameren Frequenzen.
**Warum das wehtut:** Ein Logic Analyzer, der in der Übersicht eine erfundene Frequenz zeigt, ist schlimmer als keiner. Der Nutzer schließt aus „sieht aus wie ~1 kHz“ auf ein Firmware-Problem, das nicht existiert. Diese Ansicht sieht er nach *jeder* Aufnahme zuerst (automatisches Einpassen).
**Vorschlag:** Den ganzen Bucket auswerten, nicht nur Stichproben. Am besten als vorberechnete Min/Max- bzw. „hat Flanke“-Pyramide je Kanal beim Finalisieren der Session (Mipmap über 2ⁿ Samples), damit es schnell bleibt. Buckets mit Flanke immer als volle Höhe zeichnen (senkrechte Linie oder gefülltes Band), wie es PulseView und Saleae tun.
**Aufwand:** M

### S1-4 — Eine neue Aufnahme überschreibt die bisherige ohne Rückfrage, Beenden ebenso
**Severity:** S1 · **Ort:** `LogicFlow/ViewModels/AppModel.swift:137-162` (setzt `currentSession` neu), kein Dirty-Tracking (kein `isDirty`/`applicationShouldTerminate` im Projekt)
**Beobachtung:** Nach einer Aufnahme mit umbenannten Kanälen, gesetzten Cursorn und dekodierten Events reicht ⌘K oder „Capture“, und alles ist ersatzlos weg. Ein Session-Verlauf fehlt, „Undo“ ebenso. Beim Fenster-Schließen und ⌘Q gibt es keine Warnung. „Save Session“ ist nur in der standardmäßig versteckten Seitenleiste zu finden.
**Warum das wehtut:** Bei sporadischen Fehlern (der Glitch, der einmal pro Stunde passiert) ist *die eine* Aufnahme das Wertvollste, was der Nutzer hat. Gerade dann drückt er reflexhaft noch einmal auf Capture, „um es nochmal zu sehen“.
**Vorschlag:** Die günstigste Lösung zuerst: Jede Aufnahme landet automatisch in einem Verlauf (letzte N Aufnahmen im App-Support-Ordner, Liste in der Seitenleiste „Letzte Aufnahmen“, ⌘[ und ⌘] zum Blättern). Speichern wird dann zum bewussten „Behalten“, und nichts geht mehr verloren. Mittelfristig `DocumentGroup`/`NSDocument` mit eigenem Typ `.logicflowsession`. Damit kommen Dirty-Punkt, Versionen und die Warnung beim Schließen gratis mit.
**Aufwand:** M

### S1-5 — Es gibt keinen Trigger, trotzdem wird eine „TRG“-Markierung gezeichnet
**Severity:** S1 · **Ort:** `LogicFlow/Models/LogicFlowModels.swift:74-85` (Modell hat `rising`/`falling`), `LogicFlow/Views/WorkspaceView.swift:20-82` (keine Trigger-Steuerung), `WaveformSurface.swift:164-166` · Screenshot `03-capture-complete.jpg`
**Beobachtung:** `CaptureConfiguration.trigger` bleibt immer `.immediate`, weil keine UI ihn ändern kann. Die Waveform zeigt trotzdem eine orange „TRG“-Linie bei ~3,7 ms, mitten in einer Aufnahme, die sofort gestartet wurde.
**Warum das wehtut:** Ohne Trigger hängt es vom Zufall ab, ob man das Ereignis erwischt. Bei einem I²C-Transfer, der einmal pro Sekunde kommt, liegt die Trefferquote mit 10 ms Aufnahme bei ~1 %. Der Nutzer kommt also für das typische Debugging gar nicht ans Ziel. Die falsche TRG-Linie suggeriert zusätzlich, dass irgendwo ein Trigger aktiv war.
**Vorschlag:** In die Capture-Leiste einen einzigen Trigger-Picker „Start: Sofort / Steigende Flanke auf … / Fallende Flanke auf …“ mit Kanalwahl (zeigt die umbenannten Namen). Den TRG-Marker nur zeichnen, wenn ein Trigger konfiguriert war. Pre-Trigger-Anteil kann später kommen.
**Aufwand:** M (UI klein, Helper/sigrok-Anbindung real)

### S2-1 — Der Decoder rät die Kanäle stillschweigend, das Ergebnis ist kaum lesbar
**Severity:** S2 · **Ort:** `LogicFlow/ViewModels/AppModel.swift:375-412`, `WaveformSurface.swift:520-540`, `SidebarView.swift:96-110` · Screenshot `04-decoder-label-over-d0.jpg`
**Beobachtung:** Mit Standardnamen (D0–D7) greift das Hint-Matching nicht. Dann wird ohne jede Rückmeldung I²C auf SCL=D0 und SDA=D1 gelegt (SPI: D0–D3, UART: D0/D1). Das Ergebnis „0x3C“ steht als winziges Label *über* der D0-Waveform, ohne eigene Spur und auf der eingepassten Ansicht praktisch unsichtbar. Die Liste „Decoded Events“ (maximal 12 Einträge) steht nur in der versteckten Seitenleiste und ist nicht klickbar. Der Protocol-Picker ist mit 51 pt Breite auf „I…“ abgeschnitten.
**Warum das wehtut:** Der Nutzer weiß nicht, ob er gerade *seinen* Bus dekodiert hat oder zwei beliebige Leitungen. Stimmt das Mapping nicht, sieht er Unsinn oder nichts und kann nicht erkennen, warum. Dass Umbenennen das Mapping steuert, ist nirgends erklärt.
**Vorschlag:** Beim Klick auf „Decode“ ein kleines Popover: „I²C – SCL: [D0 ▾] SDA: [D1 ▾]“, vorausgefüllt mit dem Auto-Mapping, Enter bestätigt. Das gewählte Mapping benennt die Kanäle automatisch um („D0 · SCL“). Dekodierte Bytes bekommen eine eigene Spur unter den Kanälen. Ein Klick auf ein Event in der Liste springt dorthin und zoomt. Picker-Breite auf ≥ 90 pt.
**Aufwand:** M

### S2-2 — Die Analyse-Seitenleiste zerbricht die Capture-Leiste, und das Fenster wächst bei jedem Zustandswechsel
**Severity:** S2 · **Ort:** `LogicFlow/Views/MainWindowView.swift:7-16`, `WorkspaceView.swift:20-82` · Screenshot `05-sidebar-breaks-capture-strip.jpg`
**Beobachtung:** Nach dem Einblenden der Seitenleiste umbricht der Status buchstabenweise („Capt / ure / com / plet / e“), und „Decode“ sowie „Hide Analysis“ schrumpfen auf 18 pt („D“, „H“). Die Fensterhöhe wuchs im Test ohne Zutun von 450 → 489 → 505 → 695 → 790 pt (Capture, Fertig, Seitenleiste, Szenario-Wechsel). Die Steuerelemente springen horizontal, weil die Statusbreite variiert (Rate-Picker bei x=158 während der Aufnahme, x=276 danach).
**Warum das wehtut:** Bei üblichen Laptop-Breiten werden die Kernbedienelemente unbedienbar. Springende Bedienelemente führen zu Fehlklicks direkt nach der Aufnahme, also genau dann, wenn man weiterarbeiten will.
**Vorschlag:** Status links mit fester Breite und `lineLimit(1)`, Controls mit `fixedSize()`, Seitenleiste als echte `NavigationSplitView`/Inspector (`.inspector(isPresented:)`, macOS 14), die die Workspace-Breite respektiert. `minWidth`/`minHeight` für das Fenster setzen und keine inhaltsabhängige Fenstergröße.
**Aufwand:** S

### S2-3 — Ein Panel, drei Namen, kein Kanalinhalt
**Severity:** S2 · **Ort:** `MainWindowView.swift:58-60` („Analysis“/„Hide Analysis“), `WorkspaceView.swift:66-68` („Channels“/„Hide Analysis“), `SidebarView.swift`
**Beobachtung:** Dasselbe Panel heißt in der Toolbar „Analysis“ und in der Capture-Leiste „Channels“. Es enthält aber keine Kanäle, sondern „Quick actions“ (Open/Save Session, Run Decoder), Szenario, Protocol, Decoded Events und Last export. „Run Decoder“ und „Protocol“ stehen doppelt (Capture-Leiste *und* Seitenleiste).
**Warum das wehtut:** Der Button „Channels“ verspricht etwas anderes, als danach passiert. „Save Session“, die wichtigste Aktion gegen Datenverlust (S1-4), steckt in einem Panel, dessen Name nichts mit Speichern zu tun hat.
**Vorschlag:** Open/Save in das Standard-Menü „File“ (⌘O/⌘S) und raus aus der Seitenleiste. Das Panel einheitlich „Inspector“ nennen (SF Symbol `sidebar.right`) und darin nur Session-Infos, Decoder-Ergebnisse und Messwerte zeigen. Den zweiten Decoder-Einstieg streichen.
**Aufwand:** S

### S2-4 — Die Aufnahmelänge ist eine freie Zahl ohne Grenzen, Einheit oder Rückmeldung
**Severity:** S2 · **Ort:** `WorkspaceView.swift:39-47`, `LogicFlow/Services/AcquisitionService.swift:303-306`
**Beobachtung:** Der Picker „Length: ms | Samples“ steht neben einem Zahlenfeld ohne Einheit. 0, negative Werte oder sehr kleine Werte werden still auf 4096 Samples angehoben. Nach oben gibt es keine Grenze: 60 000 ms bei 24 MHz sind 1,44 Mrd. Samples als `[UInt16]`, also ~2,9 GB im RAM, ohne Warnung. Die resultierende Dauer bzw. Sample-Zahl wird nirgends angezeigt.
**Warum das wehtut:** Der Nutzer muss im Kopf Rate × Dauer rechnen, um zu wissen, ob seine Aufnahme sinnvoll ist. Diese Rechnung sollte die Maschine übernehmen. Der Worst Case ist ein hängender oder abstürzender Mac mitten im Debugging.
**Vorschlag:** Ein einziges Feld „Dauer“ mit Einheiten-Suffix (µs/ms/s), daneben grau abgeleitet „= 80 000 Samples · 160 KB“. Werte auf ein sinnvolles Maximum begrenzen (z. B. 500 MB) und den Grund daneben schreiben („Maximal 10 s bei 24 MHz“). Den Samples-Modus in die Einstellungen verschieben.
**Aufwand:** S

### S2-5 — Export: immer CSV, ohne sichtbare Bestätigung
**Severity:** S2 · **Ort:** `MainWindowView.swift:51-56`, `SidebarView.swift:112-122`
**Beobachtung:** Der Toolbar-Button „Export“ exportiert fest als CSV, RAW ist über die UI nicht erreichbar. Nach dem Speichern erscheint nur in der (meist versteckten) Seitenleiste „Last export“ mit Dateinamen, ohne Pfad und ohne „Im Finder zeigen“.
**Warum das wehtut:** Wer die Daten in Python oder sigrok weiterverarbeiten will, braucht das Binärformat. Ohne Bestätigung weiß der Nutzer nicht, ob der Export geklappt hat und wo die Datei liegt.
**Vorschlag:** Format-Picker als Accessory-View im `NSSavePanel` (CSV/RAW), danach kurz „Exportiert nach … — Im Finder zeigen“ in der Statusleiste.
**Aufwand:** S

### S2-6 — Messen heißt Kopfrechnen: nur Δt, keine Frequenz, kein Einrasten an Flanken
**Severity:** S2 · **Ort:** `WaveformSurface.swift:704-737` (`cursorMeasurementDetails`), `:276-289` (Selektion)
**Beobachtung:** Cursor zeigen nur den Zeitabstand zum Nachbarn. Frequenz (1/Δt), Periode oder Duty Cycle fehlen, ebenso eine Anzeige „Flanken zwischen C1 und C2“. Cursor rasten nicht an Flanken ein. Bei einer Shift-Drag-Auswahl erscheint keine Dauer.
**Warum das wehtut:** „Mit welcher Frequenz läuft mein Takt?“ ist eine der häufigsten Fragen an einen Logic Analyzer. Heute muss der Nutzer zwei Cursor pixelgenau auf Flanken ziehen und 1/Δt im Kopf rechnen.
**Vorschlag:** Bei Hover über einen Kanal Frequenz und Duty Cycle des sichtbaren Abschnitts automatisch zeigen (die Daten sind vorhanden). Cursor beim Ziehen an die nächste Flanke des ausgewählten Kanals einrasten lassen (⌥ hält das Einrasten aus). Neben Δt auch „1/Δt = 400 kHz“ anzeigen.
**Aufwand:** M

### S2-7 — Wichtige Gesten sind unsichtbar, und Entfernen hat kein Undo
**Severity:** S2 · **Ort:** `WorkspaceView.swift:190` (Doppelklick zum Umbenennen), `WaveformSurface.swift:236-271` (Doppelklick/Rechtsklick entfernt Cursor, Shift-Drag selektiert, Doppelklick ins Leere = Zoom to Fit)
**Beobachtung:** Kein Tooltip, kein Kontextmenü und kein Menüeintrag verraten diese Interaktionen. Ein Rechtsklick in die Nähe eines Cursors löscht ihn sofort (Trefferzone ±8 pt), ohne Undo.
**Warum das wehtut:** Der Nutzer muss sich Gesten merken, die nirgends stehen. Wer ein Kontextmenü erwartet, verliert stattdessen einen Cursor, den er gerade mühsam positioniert hat.
**Vorschlag:** Rechtsklick öffnet ein Kontextmenü („Cursor hier setzen“, „Cursor entfernen“, „Kanal umbenennen …“, „Auf Auswahl zoomen“). Cursor-Änderungen laufen über den `UndoManager`. Die Kanalnamen bekommen `.help("Doppelklick zum Umbenennen")`.
**Aufwand:** S

### S3-1 — Die UI-Texte sprechen Helper-Sprache und wiederholen sich
**Severity:** S3 · **Ort:** `LogicFlow/Models/LogicFlowModels.swift:472-502`, `WorkspaceView.swift:97-114`
**Beobachtung:** Die Statusleiste zeigt Titel und Untertitel mit fast gleichem Inhalt („Ready to capture / Ready“, „Capturing / Capturing“). Fehler- und Status-Texte verwenden Implementierungsbegriffe: „acquisition helper“, „FX2LAFW-compatible device“, „re-enumeration“, „runtime firmware“, „The analyzer flow can continue after a retry or fallback action.“
**Vorschlag:** Den Untertitel nutzen, um *Information* zu liefern statt Wiederholung:
- Ready: „8 MHz · 10 ms · 8 Kanäle“
- Capturing: „noch 2 s“
- Complete: „80 000 Samples · vor 3 s“

Copy-Beispiele:
- `waitingForReenumeration`: „Analyzer startet neu … (dauert bis zu 3 s)“
- `errorRecoverable`: „Analyzer antwortet nicht. Kabel prüfen und ⌘R drücken.“
- `errorFatal`: „Die Verbindung zum Messdienst ist abgebrochen. LogicFlow neu starten.“
**Aufwand:** S

### S3-2 — Barrierefreiheit: Die Waveform ist für VoiceOver eine leere Fläche
**Severity:** S3 · **Ort:** `WaveformSurface.swift` (keine `accessibility*`-Overrides), `WorkspaceView.swift:174-176`; im ganzen Projekt kein `accessibilityLabel` und kein `.help(`
**Beobachtung:** Der ausgewählte Kanal ist nur über einen farbigen Punkt und einen 10-%-Hintergrund erkennbar. Die Waveform liefert keine Accessibility-Elemente (keine Kanäle, keine Cursorwerte). Die Toolbar besteht aus Text-Buttons ohne Icons und ohne Tooltips. Das ist bereits in `KNOWN_LIMITATIONS.md` vermerkt.
**Vorschlag:** Mindestens Kanäle als `NSAccessibilityElement` mit Label „D0, aktuell High, 12 Flanken sichtbar“ und Cursor als Elemente mit Zeitwert. Die Toolbar bekommt SF Symbols mit Label.
**Aufwand:** M

### S3-3 — Diagnosen sind gesammelt, aber nicht erreichbar
**Severity:** S3 · **Ort:** `AppModel.swift:13-14` (`diagnostics`, `helperDiagnostics`), keine View liest sie; `QA_CHECKLIST.md` („Diagnostics panel shows state timeline and firmware search paths“)
**Beobachtung:** Die App protokolliert 200 Zustandswechsel und kennt die Firmware-Suchpfade. Die UI zeigt davon nichts, „Show Details“ wird nie angeboten (S1-2). Die QA-Checkliste markiert ein Diagnose-Panel als „Pass“, das es im aktuellen Stand nicht gibt.
**Vorschlag:** Menü „Help → Diagnose kopieren“ legt Zustandsverlauf, Helper-Version und Firmware-Pfade in die Zwischenablage, fertig für ein Issue. Die QA-Checkliste korrigieren.
**Aufwand:** S

## Umsetzung (2026-12-10)

Alle 15 Findings sind im Arbeitsverzeichnis umgesetzt (nicht committet). `swift test`: 27 Tests, 0 Fehler, 2 übersprungen (nur im Demo-Modus). Der Demo-Build ist ohne neue Warnungen durchgelaufen und in der App durchgeklickt. Screenshots `after-*.jpg` in [`ux-review-2026-12-10/`](ux-review-2026-12-10/).

| Finding | Umsetzung | Beleg |
|---|---|---|
| S1-1 Widersprüchlicher Startbildschirm | Der Empty State folgt `appState`: bereit → großer Capture-Button mit Einstellungen, Aufnahme → Fortschritt und Stop, Fehler → Reconnect und Diagnose | `WorkspaceView.swift` `EmptyWorkspaceView`, `after-01-ready.jpg` |
| S1-2 Fehlerbuttons ohne Wirkung | `ErrorRecoveryAction`: Der Alert-Button führt die Aktion aus (Reconnect, Decoder-Kanäle, Einstellungen), dazu „Copy Details“. Bedienfehler sperren Capture nicht mehr | `AppModel.performRecovery`, Tests `testUsageErrorKeepsCaptureAvailable`, `testRecoveryReconnectsAfterDeviceError` |
| S1-3 Aliasing | `SampleActivityIndex` wertet jede Flanke über eine Block-Pyramide aus (64ⁿ), wird beim Streaming inkrementell erweitert. Spalten mit Flanke werden in voller Höhe gezeichnet | `SampleActivityIndex.swift`, 4 Tests gegen Brute Force, `after-02-capture-complete.jpg` |
| S1-4 Überschreiben ohne Rückfrage | Verlauf der letzten 8 Aufnahmen (Budget 50 Mio. Samples, gespeicherte werden zuerst verworfen), ⌘[ und ⌘], Markierung „Not saved“, ⌘S speichert in-place, Rückfrage beim Beenden | `AppModel` „Capture history“, `LogicFlowApp.AppDelegate`, Test `testNewCaptureKeepsPreviousCaptureInHistory` |
| S1-5 Kein Trigger | Start: Immediately / Rising / Falling auf wählbarem Kanal. Durchgereicht bis `sr_session_trigger_set` mit 10 % Pre-Trigger. TRG-Marker nur bei Flankentrigger; die Mocks melden den Trigger an einer echten Flanke | `SigrokBridge.mm`, `CaptureStrip.triggerControl`, Test `testImmediateCaptureShowsNoTriggerMarker` |
| S2-1 Decoder rät still | Decode-Dialog mit vorausgefüllter Kanalzuordnung, Umbenennung D0 → SCL usw., eigene Decoder-Spur, Sprung zum ersten Event, klickbare Event-Liste | `DecoderSetupView`, `after-03-decoder-lane.jpg` |
| S2-2 Layout bricht und Fenster wächst | Feste Höhe der Leiste, `fixedSize`-Controls, Status mit `lineLimit(1)`, `.inspector` statt `HStack`, feste Mindestgröße, Decode-Button immer an derselben Stelle | `MainWindowView.swift`, `WorkspaceView.CaptureStrip` |
| S2-3 Ein Panel, drei Namen | Einheitlich „Inspector“ (⌥⌘I). Open, Save und Export im File-Menü, doppelte Decoder-Einstiege entfernt | `SidebarView.swift`, `LogicFlowApp.swift` |
| S2-4 Länge ohne Grenzen | Ein Feld „Duration … ms“ mit „80 000 samples · 156 KB“ darunter, Begrenzung auf 100 Mio. Samples mit Hinweis „Max … ms at … MHz“ | `CaptureConfiguration.clampedForCapture`, Test `testCaptureLengthIsClampedToMemoryBudget` |
| S2-5 Export | Format-Auswahl im Speichern-Dialog (CSV/RAW), danach „Exported … – Show in Finder“ | `ExportFormatAccessory`, `AppModel.exportCurrentSession` |
| S2-6 Messen im Kopf | Frequenz und Duty Cycle des gewählten Kanals im sichtbaren Bereich, 1/Δt zwischen Cursorn, Δt und Frequenz der Auswahl, Cursor rasten an Flanken ein (⌥ = frei) | `WaveformNSView.drawChannelMeasurement`, `snappedSample` |
| S2-7 Unsichtbare Gesten | Kontextmenü (Cursor setzen/entfernen, Auswahl zoomen/löschen, Kanal umbenennen), Undo/Redo für Cursor, Namen und Decoder, Tooltips, Rechtsklick löscht nichts mehr direkt | `WaveformNSView.menu(for:)`, `AppModel.registerSessionUndo` |
| S3-1 Helper-Sprache | Alle Status- und Fehlertexte neu, der Untertitel trägt Information (Einstellungen, Restzeit, Samples) | `LogicFlowModels.swift` `presentation`, `AppModel.statusDetail` |
| S3-2 Barrierefreiheit | Accessibility-Elemente für Kanäle (mit Frequenz bzw. Zustand), Cursor und Decoder-Events. Kanalzeilen mit Label und Aktion „Rename“, Auswahl zusätzlich fett mit Balken, Toolbar-Icons mit Label und Tooltip, „Kontrast erhöhen“ schaltet das High-Contrast-Palette | `WaveformNSView.accessibilityChildren`, `ChannelListView` |
| S3-3 Diagnose unerreichbar | Help ▸ Copy Diagnostics, „Copy Details“ im Fehlerdialog, QA-Checkliste korrigiert | `AppModel.diagnosticsReport` |

**Offen bzw. nicht verifiziert:**
- Der Trigger an echter Hardware (libsigrok-Trigger-API und `SR_CONF_CAPTURE_RATIO`) ist ungetestet. Ohne Gerät war nur der Mock-Pfad prüfbar. Die Konstanten folgen der libsigrok-API (`SR_TRIGGER_RISING = 3`, `SR_TRIGGER_FALLING = 4`, `SR_CONF_CAPTURE_RATIO = 30001`). Bitte am Board gegenprüfen.
- „Waiting for trigger“ erscheint nur, solange der Helper noch keinen Trigger gemeldet hat. Die Mocks melden ihn sofort, deshalb war der Zustand nur im Code zu sehen.
- Kontextmenü, Einrasten an Flanken und Undo sind im Code umgesetzt, aber nicht per Klick getestet: Das Testwerkzeug kann im Hintergrund keine Rechtsklicks und Drags auf die Waveform senden.
- Die Fensterwiederherstellung von der alten `WindowGroup` auf das neue `Window` lieferte beim allerersten Start des neuen Builds kein Fenster. Ab dem zweiten Start erscheint es zuverlässig. Bestehende Installationen könnten das einmal sehen.
- Der Szenario-Picker wirkt im Demo-Build weiterhin nur auf den In-App-Mock, nicht auf den XPC-Helper (Entwicklerwerkzeug, kein Nutzerfluss).

## Die unbequemen Fragen

1. **Ist LogicFlow ein Messgerät oder ein Viewer?** Ohne Trigger (S1-5) und mit verfälschter Übersicht (S1-3) ist die App heute ein hübscher Viewer für Zufallsausschnitte. Welches dieser beiden Probleme muss gelöst sein, bevor jemand anderes als das Team die App benutzt?
2. **Ist eine Aufnahme ein Dokument oder ein flüchtiger Zustand?** Davon hängen ab: Speichern im Menü, Dirty-Tracking, ein Verlauf und ob mehrere Fenster nebeneinander (vorher/nachher) möglich sein sollen. PulseView beantwortet die Frage nicht. Hier liegt eine Chance.
3. **Wer stellt die Kanäle ein, der Nutzer oder der Decoder?** Heute steuern Kanalnamen implizit das Decoder-Mapping. Soll der Nutzer zuerst Kanäle benennen oder zuerst „I²C“ sagen und dann zeigen, wo die Leitungen hängen? Die Antwort entscheidet über S2-1.
4. **Wie oft wird die App ohne angeschlossenes Gerät geöffnet** (alte Session ansehen, Messung mit Kollegen teilen)? Falls oft, ist der Empty State bei `idleNoDevice` mit „Reconnect“ als dritter Option zu wenig. Dann gehört „Letzte Aufnahmen“ an diese Stelle.
5. **Braucht die Seitenleiste eine Daseinsberechtigung?** Was verschwindet, wenn man sie ersatzlos streicht? Open/Save gehören ins Menü, der Decoder in die Capture-Leiste, das Szenario in den Debug-Build. Übrig bleiben die Decoded Events, und die gehören als Spur in die Waveform.

## Nicht geprüft

- **Echte Hardware:** Erkennung, Firmware-Upload und Re-Enumeration am echten WeAct-Board. Geprüft wurde nur die Demo-Build mit Mock/XPC-Helper.
- **Fehler-Szenarien live:** Im Demo-Build antwortet der XPC-Helper zuerst (`AcquisitionService.swift:336-342`). Die Auswahl „Upload Failure“ blieb ohne Wirkung (Status weiterhin „Ready to capture“). Die Fehlerdialoge sind daher nur per Code bewertet (S1-2), nicht per Screenshot.
- **Ein unerklärtes Beenden:** Nach der allerersten Aufnahme war die App beim nächsten Screenshot nicht mehr aktiv. Es gab keinen Crash-Report in `~/Library/Logs/DiagnosticReports` und keinen Log-Eintrag. Beim zweiten Start ließ es sich nicht reproduzieren. Das sollte jemand mit angehängtem Debugger noch einmal prüfen.
- **Eingabe von Unsinn ins Längenfeld:** Das Hintergrund-Tippen wurde von der Testumgebung abgelehnt. Das Verhalten (Untergrenze 4096, keine Obergrenze) ist aus dem Code belegt, nicht live.
- **VoiceOver, erhöhter Kontrast, sehr große Aufnahmen und Performance, Release-Build ohne Demo-Modus:** nicht geprüft.
