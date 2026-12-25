# Perl-Werkzeuge für LogicWorks 4

Diese Skripte lesen und schreiben `.cct`-Dateien von LogicWorks 4 direkt, ohne dass LogicWorks läuft.
Damit kann man Schaltungen prüfen, simulieren, testen und nach einem Bauplan umbauen.

Gebraucht wird nur Perl, zum Beispiel das aus Git for Windows (Git Bash), ohne weitere Module.
LogicWorks selbst braucht man nur für:
- `lw-shot`, `lw-click` und `lw-open-check`, die das echte Programm fernsteuern,
- Bauteile, die `lw-build` neu aus den LogicWorks-Bibliotheken holt.

Alle Beispiele laufen im Hauptordner des Repos mit den Dateien aus `src/test/resources/` und `perl/t/`.
GROSS geschriebene Dateinamen (`EIN.cct`, `AUS.cct`, `ZIEL.cct`, `LIB.clf`, `SCHALTUNG.cct` …) sind Platzhalter für eigene
Dateien, `[…]` ist optional.

| Skript | Zweck |
|---|---|
| `lw-info`      | Netzliste: Bauteile, Netze, verbundene Pins |
| `lw-check`     | Verdrahtungsfehler finden |
| `lw-offen`     | offene Pins und Netze mit nur einem Anschluss, in allen Ebenen |
| `lw-funk`      | Verbindungen, die nur über den Netznamen bestehen statt über gezeichnete Leitungen |
| `lw-sim`       | Zeitsimulation, auch durch Unterschaltungen hindurch |
| `lw-test`      | Testtabelle (`.lwt`) simulieren, Soll und Ist vergleichen |
| `lw-pfad`      | kritischer Pfad in ns oder in Stufen |
| `lw-ge`        | Fläche in Gatteräquivalenten |
| `lw-build`     | Schaltung nach Bauplan ändern: Bauteile, Verbindungen, Busse, Leitungen |
| `lw-teil`      | Bauplan auf das Innere einer Unterschaltung anwenden |
| `lw-baustein`  | aus einer Schaltung mit Ports eine Unterschaltung (Baustein) machen |
| `lw-einsetzen` | Innenschaltung eines Bausteins durch eine andere Datei ersetzen |
| `lw-busbau`    | oberste Ebene mit einem Kamm-Bus neu zeichnen |
| `lw-prom`      | PROM-Typ mit Inhalt aus einer raw-hex-Datei einfügen |
| `lw-clf`       | Bibliotheken (`.clf`) lesen und schreiben |
| `lw-pegel`     | Anfangspegel in die Datei schreiben |
| `lw-delay`     | Gatterverzögerung als Attribut setzen |
| `lw-blatt`     | Zeichenblatt an den Inhalt anpassen |
| `lw-svg`       | Übersichtsbild (SVG, optional PNG) ohne LogicWorks |
| `lw-shot.ps1`, `lw-click.ps1`, `lw-open-check.ps1` | in LogicWorks öffnen, klicken, fotografieren, Öffnen prüfen |
Jedes Skript beschreibt im Kopf alle Optionen. Das Dateiformat steht in [../docs/FORMAT.md](../docs/FORMAT.md).

Für alle Skripte gilt:
- Eine unbekannte Option oder ein unbrauchbarer Wert ist ein Fehler, nichts wird still übergangen.
- Kein Werkzeug überschreibt seine Eingabedatei. Einzige Ausnahme ist `lw-clf set` ohne `--target`, dort bleibt eine `.bak`.
- Bibliotheken (`.clf`) liest nur `lw-clf`. Die anderen Werkzeuge brauchen eine Schaltung und melden sonst einen Fehler.

Gemeinsame Teile:

| Datei | Inhalt |
|---|---|
| `LWcct.pm`      | Dateiformat lesen und schreiben, Optionen, Dateien sicher speichern |
| `LWlib.pm`      | Bauteiltypen aus `.clf` übernehmen oder selbst erzeugen |
| `LWmodels.pm`, `LWlogic.pm` | Verhalten der Bauteile für `lw-sim`; Fläche und Stufen der Gatter, PROM-Inhalt |
| `LWdrawing.pm`, `LWunion.pm` | gezeichnete Teilstücke eines Netzes; zusammenhängende Mengen |
| `LWedit.pm`, `LWbuses.pm`, `LWwires.pm`, `LWroute.pm`, `LWlayout.pm` | Teile von `lw-build`: Schaltung ändern, Busse, Leitungen, Wegsuche, `anordnen` |
| `LwWindow.ps1`  | LogicWorks öffnen, bedienen, fotografieren, schließen |

## Tests

```bash
perl perl/t/build.t                                                       # ein Bereich
for t in perl/t/*.t; do perl $t > /dev/null 2>&1 || echo "FEHLER $t"; done     # alle, einige Minuten
```

`mvn test` startet sie nebeneinander mit, wenn `perl` im Pfad liegt.

- Geprüft wird jedes Perl-Werkzeug mit den Beispieldateien des Repos. Wo ein Werkzeug eine Schaltung ändert,
  muss die geänderte Schaltung danach ihren Test bestehen (`perl/t/*.lwt`).
- Fehlerfälle sind dabei: offener Port, falsche Verdrahtung, Verbindung nur per Namen.
- LogicWorks wird für die Tests nicht gebraucht. Von den PowerShell-Skripten sind deshalb nur Syntax, Dateiprüfung und
  Fehlermeldungen getestet. Tests mit Bibliotheksteilen werden ohne LogicWorks-Bibliotheken übersprungen.

## Umgebungsvariablen

| Variable | Bedeutung |
|---|---|
| `LW_LIBDIRS` | weitere Ordner mit eigenen `.clf`, mit `;` getrennt. Ohne die Variable wird der aktuelle Ordner durchsucht. Die LogicWorks-Bibliotheken unter `C:\Program Files (x86)\LogicWorks 4.0\LIBS` kommen immer zuerst. |

---

## lw-info: Was ist verbunden?

```bash
perl perl/lw-info.pl src/test/resources/Halbaddierer.cct            # oberste Ebene
perl perl/lw-info.pl src/test/resources/Volladdierer.cct --all      # auch Unterschaltungen
perl perl/lw-info.pl src/test/resources/Volladdierer.cct --types    # Bauteiltypen mit allen Pins
```

Beispielzeile: `N4  -  #2(XOR-2).OUT  #5[sum](Port Out).PIN1`

- Netz 4 verbindet den Ausgang des XOR-Gatters #2 mit dem Port *sum*.
- `#2` ist die Bauteilnummer (hexadezimal), `[sum]` der Name des Bauteils, sofern es einen hat.
- Steht am Ende `[Pegel 0]`, ist das der zuletzt gespeicherte Wert des Netzes. Daran sieht man zum Beispiel, was an
  einem Hex-Keyboard eingestellt ist.

## lw-check: Verdrahtungsfehler finden

```bash
perl perl/lw-check.pl src/test/resources/Volladdierer.cct --all
```

| Meldung | Bedeutung |
|---|---|
| `KEINE QUELLE`    | Das Netz hat nur Eingänge. Kein Ausgang treibt den Pegel. |
| `MEHRERE QUELLEN` | Zwei Ausgänge treiben dasselbe Netz. Erlaubt sind mehrere Ground- oder +5V-Symbole und mehrere Tri-State-Ausgänge (Bus). |
| `NUR 1 ANSCHLUSS` | Eine Leitung hängt nur an einem Pin. |
| `OFFENER EINGANG` | Ein Eingangspin hängt an keiner Leitung. |
| `BUS-NAME`        | Ein Breakout-Pin liegt nicht im Netz seines Signalnamens. |
| `BUS-INHALT`      | Das Signal fehlt in der Signalliste des Busses. |
| `BUS-DOPPELT`     | Das Signal liegt auf zwei Bussen. Es gehört auf genau einen. |
| `BUS-BRUECKE`     | Eine Leitung verbindet zwei Breakouts (gleicher oder anderer Bus): eine zweite, gleichwertige Verbindung. |
| `KOORDINATE`      | Ein Teil liegt außerhalb -32768..32767. LogicWorks speichert 16 Bit und verliert dort beim Speichern Leitungen. |

Danach prüft `lw-check` mit `target/lwcct.jar`, ob die Leitungsenden genau an den Pins sitzen, auf allen Ebenen
(`Leitungsenden am Pin: ok` oder die Stellen). Eine Leitung neben dem Pin rechnet `lw-sim` richtig, LogicWorks
verbindet sie aber nicht. Fehlt die jar, steht dort `Leitungsenden NICHT geprueft`; bauen mit
`mvn -q package -DskipTests`. Eine andere jar: Umgebungsvariable `LWCCT_JAR`.

Exit-Code 1, wenn etwas gefunden wurde.

## lw-offen und lw-funk

```bash
perl perl/lw-offen.pl src/test/resources/Volladdierer.cct     # offene Pins, Netze mit 1 Anschluss; Exit-Code 1 bei Befund
perl perl/lw-funk.pl  src/test/resources/Volladdierer.cct     # Netze, die nur per Namen verbunden sind
```

`lw-funk` zählt je Netz die gezeichneten Teilstücke. Ein Netz aus mehreren Teilstücken ist nur über den gleichen
Namen verbunden („Funkverbindung“). Netze an Breakouts werden als Bus-Signale getrennt gezählt. Hat ein Teilstück eines Bus-Signals keinen eigenen
Breakout, hängt es nur per Namen am Bus und zählt als Funkverbindung. `--all` listet auch die Bus-Signale auf,
`--inst` prüft zusätzlich die Instanzkopien der Bausteine.

## lw-sim: Zeitsimulation

Jedes Bauteil hat eine Laufzeit von 1 Zeiteinheit, wie in LogicWorks. Ein Gatter mit dem Attribut `Delay.Dev`
(siehe `lw-delay`) hat die dort eingetragene Laufzeit. Unterschaltungen werden mitgerechnet.

```bash
perl perl/lw-sim.pl src/test/resources/Halbaddierer.cct --time 60 \
     --set "a=0@0,1@20" --set "b=1@0,0@40" --watch "#3.PIN1,#4.PIN1,#5.PIN1,#6.PIN1" --changes
```

| Option | Bedeutung |
|---|---|
| `--set REF=V@T,...` | Quelle zu bestimmten Zeiten setzen. REF ist ein Port-In-Name, ein Bauteilname oder `#id`. Bei Hex-Keyboards ist V eine Hex-Ziffer, bei Port Bidir auch `Z`. Ohne `--set` gilt der gespeicherte Wert. |
| `--bus NAME=REF.PIN0..PINn` | Pins zu einer Hexzahl zusammenfassen, niederwertigstes Bit zuerst |
| `--watch A,B` | Signale beobachten: Netzname, `REF.PIN`, Busname oder `INST/Netz` (Netz im Inneren des Bauteils INST) |
| `--sample S,D` | ab Zeit S alle D Zeiteinheiten eine Zeile (Standard: einmal je Taktperiode) |
| `--changes` | bei jeder Änderung eine Zeile, also das Timing-Diagramm als Text |
| `--writes` | jedes Schreiben in einen RAM-Baustein mit Adresse und Wert |
| `--rom DATEI=A0,..:D0,..` | PROM-Ersatz: raw-hex-Datei, treibt die Netze D0.. abhängig von den Adressnetzen A0.. |
| `--time N` | Simulationsdauer (Standard 800) |

Unterstützte Bauteile:
- Gatter: NAND, AND, OR, NOR, XOR, XNOR, NOT, Buffer.
- Tri-State-Treiber `Buffer-n T.S.`: Mehrere Treiber an einem Netz sind erlaubt. Treiben zwei aktive Treiber
  gegeneinander, meldet ein Abschnitt `BUSKONFLIKT` Netz und Zeitpunkt.
- Speicher und Zähler: `Reg-n`, D-Flipflops (mit R/, S/, EN), `Counter-n`, `Shift Reg-n`, RAM-Bausteine mit A\*, DI\*, DO\* und /WE.
- Quellen: Clock, Binary Switch, Hex Keyboard, +5V, Ground, Port In, Port Bidir.
- Busse und Breakouts als Durchverbindung.
- PROMs aus dem PLA/PROM-Wizard (Pins In0.. und Out0..): Der Inhalt wird aus der Datei gelesen.

Unbekannte Pegel erscheinen als `X` (Bus `??`), hochohmige als `Z`. Ein Bauteil, das der Simulator nicht kennt,
meldet er als „nicht simuliert“.

## lw-test: Testtabelle mit Soll-Ist-Vergleich

```bash
perl perl/lw-test.pl perl/t/volladdierer.lwt                          # ein Test
perl perl/lw-test.pl perl/t/*.lwt --quiet                             # mehrere, nur Fehler und Ergebnis
perl perl/lw-test.pl perl/t/halbaddierer.lwt --circuit andere.cct   # gleicher Test, andere Schaltung
perl perl/lw-test.pl perl/t/halbaddierer.lwt --html tabelle.html      # Tabelle als HTML
```

Eine Testdatei legt einmal Eingänge, Takt und Ausgänge fest. Danach steht pro Zeile ein Schritt `Eingaben -> Sollwerte`.
`perl/t/halbaddierer.lwt`:

```
schaltung ../../src/test/resources/Halbaddierer.cct     # Pfad relativ zur Testdatei
schritt 20                                              # Dauer eines Schritts
abtasten 15                                             # Ablesezeitpunkt im Schritt
eingang a a                                             # Name, dann Port-In-Name, Bauteilname oder #id
eingang b b
ausgang S #5.PIN1
ausgang C #6.PIN1
a=0 b=0 -> S=0 C=0
a=1 b=1 -> S=0 C=1
```

Weitere Zeilen:
- `eingang DI #3,#2`: zwei Hex-Keyboards als eine Zahl, höherwertiges zuerst.
- `eingang Reset #C ruhe 1 puls 0 50`: Taster. Der Wert gilt nur von +0 bis +50 im Schritt, sonst der Ruhewert.
- `takt CLK #D 40 60`: Handtakt am Schalter, 1 ab +40, 0 ab +60.
- `start 10`: Beginn des ersten Schritts (Standard 0).
- Schaltung mit eigenem `Clock` (10,10): `schritt 20`, `start 10`, `abtasten 19`. Dann wechseln die Eingänge in der
  Tiefphase, die steigende Flanke bei +10 übernimmt sie, und abgelesen wird kurz vor dem nächsten Wechsel.
- `ausgang DO #5.D3..D0,#4.D3..D0`: mehrere Bits, höchstwertiges zuerst.
- `simopt --rom ...`: zusätzliche Optionen für lw-sim.
- `einbinden andere.lwt`: Festlegungen und Schritte einer anderen Testdatei übernehmen.
- `gegenprobe`: Die Schaltung enthält absichtlich einen Fehler. Der Test gilt als bestanden, wenn er ihn findet.

Werte:
- Hex wie an der Anzeige (`A1`), binär bei passender Stellenzahl. `0x`/`0b` erzwingen die Schreibweise.
- Beim Soll zusätzlich `Z` (hochohmig) und `-` (egal).

Ausgabe: je Schritt Ist-Werte und „ok“ oder „FEHLER“, am Ende `ERGEBNIS: N/N Schritte richtig`.
Exit-Code 0 = alles richtig, 1 = Fehler in der Schaltung, 2 = Fehler in der Testdatei.

Lange Tests:
- `--schritte 500-999` vergleicht nur diese Schritte (Nummern wie in der Ausgabe). Bei mehreren Testdateien gilt der Bereich für jede. Simuliert wird trotzdem ab 0 bis
  zum letzten, weil der Zustand davon abhängt. Es spart also nur bei frühen Bereichen Zeit.
- Schneller ist es, die Tabelle in unabhängige Dateien zu teilen, jede mit CLR/Reset am Anfang. Festlegungen teilen
  sie per `einbinden`.
- Läuft eine Simulation länger als 30 s, meldet lw-sim auf STDERR den Fortschritt:
  `lw-sim: t=54960 von 102500 (53 %), noch etwa 25 s`.

## lw-pfad: kritischer Pfad

```bash
perl perl/lw-pfad.pl src/test/resources/Volladdierer.cct            # Laufzeit in ns
perl perl/lw-pfad.pl src/test/resources/Volladdierer.cct --stages   # Anzahl Bauteile hintereinander
```

- Quellen sind Port In, Schalter und Flipflop-Ausgänge. Ziele sind Port Out, Anzeigen und Flipflop-Eingänge.
  Bausteine werden mit ihrem Inneren gerechnet.
- Laufzeiten (74S-Typwerte, ns):
  - UND/ODER/NAND/NOR/NOT 5, XOR/XNOR 10,5
  - Mux-8 12 (Daten) / 18 (Auswahl), Mux-4/2 7,5 / 15
  - Tri-State-Treiber 6 / 10 (Freigabe), Wizard-PROM 35
  - Flipflop Takt→Q 9, Setup 3
- `--stages`: jedes Bauteil zählt 1, ohne ns-Annahmen.
- `--ge`: Stufen in Zellen der Gatteräquivalent-Tabelle (siehe `lw-ge`). Breitere Gatter zählen als Baum.
- `--shortest`: kürzester Weg von Flipflop zu Flipflop, für die Hold-Prüfung.
- `--to NETZ,..`: nur diese Ziele. `--all`: alle Ziele ausgeben.
- `--time NETZ,..`: Ankunftszeit einzelner Netze.
- `--names`: gleichnamige, aber getrennt gezeichnete Netze einer Ebene zusammenfassen.

## lw-ge: Fläche in Gatteräquivalenten

```bash
perl perl/lw-ge.pl src/test/resources/Volladdierer.cct [--only NAME] [--blocks]
```

- Zählt alle Bauteile mit dem Inneren der Bausteine. Die GE-Werte je Gatter stehen im Kopf des Skripts.
- Breitere Gatter werden als Baum aus Tabellen-Gattern gerechnet, XOR-n als (n-1) XOR2.
- PROM und 74181 werden gezählt, aber ohne Wert gemeldet.
- `--only NAME`: nur ein Bauteil der obersten Ebene, zum Beispiel ohne die Testumgebung drumherum.

## lw-build: Schaltung nach Bauplan ändern

```bash
perl perl/lw-build.pl EIN.cct PLAN.txt AUS.cct
```

Die Eingabedatei wird nie überschrieben. Am Ende prüft `lw-build` das Ergebnis wie `lw-check`.
Der Bauplan hat einen Befehl pro Zeile, Kommentare beginnen mit `# `. Fehler im Bauplan meldet
`lw-build` mit Zeilennummer, bevor etwas geschrieben wird.

Beispiel aus `perl/t/build.t`: Das XOR-Gatter des Halbaddierers wird gelöscht, neu gesetzt und als
Leitungen verdrahtet. Danach besteht die neue Schaltung `perl/t/halbaddierer.lwt`.

```
delete #2
gate X2 XOR-2 @70,-560
connect na #3.PIN1 X2.INA
connect nb #4.PIN1 X2.INB
connect ns X2.OUT #5.PIN1
wire alle
wire anbinden alle
```

| Befehl | Wirkung |
|---|---|
| `delete #3 #E..#1D G7` | Bauteile entfernen: per `#id`, Bereich oder Name |
| `delete alle` | alle Bauteile entfernen, zum Beispiel um eine Datei als leere Hülle zu nutzen (fertig leer: `perl/Leer.cct`) |
| `disconnect #1.A0` | Pin aus seinem Netz lösen |
| `place G40 NAND-2 @2100,3000` | Bauteil einfügen. Ohne `@x,y` kommt es ins Raster. |
| `connect U #12.OUT G9.INA` | Pins ins Netz *U* legen |
| `gate G2 D Flip Flop wo/SQ/ D=D0 CLK=CLK Q=Q0` | beliebiges Bauteil einfügen und verbinden |
| `gate NAME Typ {Gruppe Nr} ...` | bei gleichnamigen Typen (z. B. Port In mit Pin links oder rechts) genau einen wählen |
| `nand2 G1 A B Y` | NAND-2 mit INA=A, INB=B, OUT=Y |
| `rename alt neu` | Netz umbenennen |
| `grid 2100,-4200,1890,630,13` | Raster: Start x,y, Spaltenabstand, Zeilenabstand, Zeilen je Spalte |
| `library Simulation Gates.clf` | Typen bevorzugt aus dieser Bibliothek holen |
| `anordnen @0,0` | alle Bauteile ohne `@x,y` nach Signalfluss in Spalten anordnen |
| `bus S 8400` | senkrechte Busleitung *S* bei x = 8400 |
| `breakout S s0,s1,s2,s3 @3500 links` | Breakout an Bus *S* bei y = 3500, Signale von oben nach unten |
| `busjoin BUS1 BUS2 Y` | Buslinien unten bei y = Y verbinden |
| `wire alle`, `wire NETZ...` | Netze als echte Leitungen zeichnen |
| `wire zuerst NETZ...` | diese Netze vor allen anderen legen, in dieser Reihenfolge |
| `wire anbinden NETZ...`, `wire anbinden alle` | Pins, die per `connect` zu einem schon gezeichneten Netz kamen, mit einer Leitung an diese Zeichnung anschließen |

Koordinaten sind LogicWorks-Einheiten, dezimal oder `0x..`. Das Raster ist 70.
Ein `@x,y` wird so verschoben, dass die Pins im 70er-Raster liegen (mit Meldung). `anordnen` bricht lange Schaltungen
in Bänder um, damit alle Koordinaten im Bereich von LogicWorks bleiben.

- Typ- und Pinnamen aller Bauteile: `perl perl/lw-clf.pl list` (siehe lw-clf).
- `gate KA Hex Keyboard ...` ohne `STB=` setzt „Hex Keyboard wo/STB“, denn ein offener `STB` lässt LogicWorks
  abstürzen.
- Ein `Clock` bekommt immer 10,10 (Periode 20).
- Busse: Ein Signal steht in genau einem `breakout`. `wire alle` hängt jeden anderen Pin an den nächsten Breakout
  seines Signals, nie zwei Breakouts aneinander. `lw-check` meldet `BUS-DOPPELT`, wenn ein Signal auf zwei Bussen liegt.

**`connect`:**
- Gibt es das Netz schon, kommen die Pins dazu.
- Sonst wird das Netz des ersten schon angeschlossenen Pins übernommen und umbenannt. So gibt man einem vorhandenen
  Netz einen Namen.
- Pins aus einem anderen Netz werden umgehängt. Das Skript meldet es.

**Verbindung per Name oder als Leitung:**
- Ohne `wire` bekommt jeder neu verbundene Pin einen kurzen Stummel mit dem Netznamen. In LogicWorks sind Pins mit
  gleichem Netznamen verbunden.
- `wire` legt jede Leitung mit einer Wegsuche auf dem 70er-Raster: um Bauteile herum, nie auf einer fremden Leitung,
  Kreuzungen nur senkrecht, möglichst wenige Knicke.
- An Abzweigungen setzt es den Verbindungspunkt so, wie LogicWorks ihn speichert.
- `wire alle` erfasst nur Netze, die `lw-build` selbst angelegt hat. Von Hand gezeichnete Leitungen bleiben unverändert.
- Findet `wire` für ein Netz keinen Weg, meldet `lw-build` FEHLER und endet mit Exit-Code 1: nichts wird still nur
  per Namen verbunden. Dann Bauteile weiter auseinander setzen und neu bauen.
- Mit `lw-funk` prüft man, ob danach noch etwas nur per Namen verbunden ist.

**Bauteile aus Bibliotheken:**
- Fehlt ein Typ in der Datei, holt `lw-build` ihn aus den Bibliotheken.
- Gesucht wird zuerst in `Simulation Gates`, `Simulation Logic`, `Simulation IO`, `CONNECT` und `DemoLib`, dann in den
  übrigen LogicWorks-Bibliotheken, zuletzt in den eigenen `.clf` (siehe `LW_LIBDIRS`).
- Der Typ wird so umgewandelt, wie LogicWorks es beim Platzieren tut.
- Unterschaltungen aus einer Bibliothek (z. B. `library meine.clf`, dann `gate H HalbAddierer a=x ...`) packt
  `lw-build` aus und setzt sie mit `lw-baustein --symbol` ein. Sie behalten das Symbol aus der Bibliothek.
- PROM- und RAM-Bausteine mit Dateninhalt kommen so nicht herein: dafür `lw-prom`.

**Busse:**
- `bus` legt eine senkrechte Busleitung an, `breakout` setzt Abzweigungen darauf. Die Linie reicht durch alle Breakouts.
- Jedes Signal eines Breakouts wird mit dem gleichnamigen Netz verbunden.
- Signal k eines Breakouts `@y` liegt bei y + k × 140. Der Anschlusspunkt liegt 350 Einheiten rechts der Buslinie,
  mit `links` 350 Einheiten links.
- Ein Breakout mit n Signalen belegt auf der Linie y + 70 bis y + n × 140. Breakouts dürfen sich nicht überlappen.
- `wire alle` verbindet jeden anderen Pin eines Bus-Netzes mit dem nächstgelegenen Breakout-Pin desselben Netzes.
  Den Rest zeigt der Bus.

## lw-teil: Bauplan im Inneren einer Unterschaltung

```bash
perl perl/lw-teil.pl EIN.cct TYPNAME PLAN.txt AUS.cct
perl perl/lw-teil.pl EIN.cct TYPNAME "busbau:--columns 3" AUS.cct     # lw-busbau auf die Innenschaltung
```

Die Ports der Unterschaltung dürfen sich dabei nicht ändern, das Symbol bleibt gleich.
Die Instanzkopien des Bausteins werden entfernt. LogicWorks legt sie beim nächsten Speichern neu an.

## lw-baustein: Unterschaltung aus einer Schaltung machen

```bash
perl perl/lw-baustein.pl ZIEL.cct src/test/resources/Halbaddierer.cct HA AUS.cct [--left "a b"] [--right "sum carry"]
```

- Die Blockschaltung braucht **Port In** und **Port Out**, bei Bedarf **Port Bidir** (`--bidir "..."`).
  Die Port-Namen werden zu den Pin-Namen.
- Es entsteht der Typ NAME mit Rechteck-Symbol: Eingänge links, Ausgänge rechts, Pins im Abstand 140.
- `--symbol LIB.clf`: statt des Rechtecks das Symbol des gleichnamigen Typs aus dieser Bibliothek übernehmen.
- Fehlende Typen werden mitkopiert, auch weitere Bausteine. So lassen sich Bausteine verschachteln.
- Danach mit lw-build setzen, z. B. `gate U1 HA a=x b=y sum=s carry=c`. `lw-sim` und `lw-test` rechnen das Innere mit.

## lw-einsetzen: Innenschaltung ersetzen

```bash
perl perl/lw-einsetzen.pl HUELLE.cct TYPNAME INNEN.cct AUS.cct
```

- Die oberste Ebene von INNEN.cct wird die Schaltung des Typs TYPNAME in HUELLE.cct, zum Beispiel eine neu
  gezeichnete Fassung in eine Datei mit fertigem Prüfstand.
- Das Symbol bleibt, die Pins werden über die Port-Namen zugeordnet.
- Fensterdaten, die LogicWorks beim Speichern einer offenen Innenebene ablegt, werden entfernt. Sonst würde
  LogicWorks die Datei in dieser Ebene öffnen.

## lw-busbau: mit einem Bus neu zeichnen

```bash
perl perl/lw-busbau.pl EIN.cct AUS.cct [--columns N] [--order A,B/C,D] [--output-line 1] [--port-spacing 490]
```

- Die Bausteine stehen in N Spalten, dazwischen senkrechte Buslinien. Unten werden die Linien zu einem Bus verbunden.
- Jeder Pin bekommt einen Breakout auf seiner Höhe.
- Eine Buslinie ohne Breakout (z. B. eine Spalte nur mit Schaltern) entfällt. Wird der Aufbau höher oder breiter als
  LogicWorks speichern kann (32767), bricht lw-busbau mit Fehler ab: dann mehr Spalten.
- +5V und Ground kommen nicht auf den Bus. Jeder Pin daran bekommt ein eigenes Symbol über (+5V) bzw. unter (Ground)
  seinem Baustein, mit einer kurzen Leitung.
- Port In links außen, Port Out und Anzeigen rechts außen.
- `--order` legt die Reihenfolge fest, `/` trennt Spalten.
- Die Netzliste bleibt gleich. Unbenannte Bauteile bekommen Namen.

## lw-prom: PROM mit Inhalt einfügen

```bash
perl perl/lw-prom.pl ZIEL.cct src/test/resources/MULT_PROM.hex MULT AUS.cct --new --outputs "P0 P1 P2 P3"
perl perl/lw-prom.pl ZIEL.cct daten.hex NAME AUS.cct --replace
perl perl/lw-prom.pl ZIEL.cct daten.hex NAME AUS.cct --template WIZARD.cct --template-type TYP
```

- raw-hex: ein Wort je Adresse ab 0, wie beim Wizard. Die Zahl der Worte muss eine Zweierpotenz sein.
- `--new` erzeugt den Typ selbst:
  - Ausgänge `--outputs`, erster Name = Bit 0,
  - Adresseingänge `--inputs` (Standard In0..),
  - Reihenfolge am Symbol mit `--order`.
- `--replace` brennt nur den Inhalt eines vorhandenen PROM-Typs neu.
- `--template` übernimmt Symbol und Pins eines mit dem Wizard erzeugten PROM gleicher Breite. NAME muss dann so lang
  sein wie der Vorlagenname.
- Danach mit lw-build setzen: `gate MC NAME In0=.. Out0=..`.

## lw-clf: Bibliotheken lesen und schreiben

```bash
perl perl/lw-clf.pl list                                       # alle Bibliotheken von LogicWorks: Bauteile mit Pinnamen
perl perl/lw-clf.pl list  LIB.clf                              # eine Bibliothek
perl perl/lw-clf.pl extract LIB.clf NAME DATEI                 # Unterschaltung als .cct, PROM/RAM als Rohdaten
perl perl/lw-clf.pl set   LIB.clf NAME --circuit X_innen.cct   # Unterschaltung aus einer Schaltung mit Ports
perl perl/lw-clf.pl set   LIB.clf A,B,C --from H.cct          # Einträge aus Typen einer Schaltung
perl perl/lw-clf.pl copy  LIB.clf --target NEU.clf             # unverändert neu schreiben
```

- Ohne `--target` wird LIB.clf selbst geändert. Die neue Fassung wird erst vollständig geschrieben und gegengelesen,
  dann ersetzt sie die alte. Die vorige Fassung bleibt als `LIB.clf.bak`.

- Schreibt nicht, solange LogicWorks läuft, weil LogicWorks Bibliotheken offen hält.
- Alte Fassungen eines Eintrags ohne Verzeichniseintrag fallen beim Schreiben weg.

## lw-pegel: Anfangszustand speichern

```bash
perl perl/lw-pegel.pl EIN.cct AUS.cct --time 120 --set "START=1@0"
```

- LogicWorks rechnet beim Öffnen nichts neu aus. Jedes Netz behält den gespeicherten Pegel.
- Eine mit lw-build erzeugte Datei hat keine Pegel, die Anzeigen zeigen deshalb „Z“.
- `lw-pegel` simuliert bis zur Zeit T und speichert den Pegel jedes benannten Netzes. Die `--set`-Werte werden als
  Schalterstellung gespeichert.
- Flipflops starten als X. Für einen definierten Anfang einen Reset-Puls geben, der vor T wieder endet:
  `--time 15 --set "RESET=1@0,0@8" --set "EN=1@0"` speichert Zähler = 0, Reset = 0 und Enable = 1.
- Ohne Reset einen Wert über die erste Taktflanke laden. Der `Clock` von lw-build beginnt mit 1, die erste steigende
  Flanke kommt bei t = 20: `--time 35 --set "LADEN=1@0,0@25" --set "KB=0@0"`.
- Nur die oberste Ebene: Flipflops in Bausteinen startet LogicWorks beim Öffnen immer als X, es baut jede Instanz
  neu (2026-12 auch mit vollständiger Instanzkopie samt Pegeln geprüft). Dafür einen CLR- bzw. Reset-Eingang vorsehen.

## lw-delay: Verzögerung eintragen

```bash
perl perl/lw-delay.pl EIN.cct AUS.cct --type NAME[,NAME..] [--rule ge|N]
```

- Setzt das Attribut `Delay.Dev` für die Gatter in den genannten Bausteinen. `top` steht für die oberste Ebene.
- `--rule ge`: Stufen wie `lw-pfad --ge`.
- `--rule N`: N für alle Gatter.
- LogicWorks und lw-sim lesen das Attribut.

## lw-blatt: Zeichenblatt anpassen

```bash
perl perl/lw-blatt.pl EIN.cct AUS.cct [--margin 700]
```

- Setzt das Seitenraster (A4 hoch) so, dass die ganze oberste Ebene auf dem Blatt liegt.
- Mit lw-build erzeugte Dateien haben kein Blatt, sonst ragt eine große Schaltung über den Rand.

## lw-svg: Übersichtsbild

```bash
perl perl/lw-svg.pl src/test/resources/Volladdierer.cct bild.svg [--png bild.png] [--width 2400] [--area x0,y0,x1,y1]
```

- Zeichnet die oberste Ebene: Bauteile als Kästen mit Namen, Pins, Leitungen, Busse.
- `--png` druckt das Bild mit Edge headless.
- Es soll Anordnung und Leitungsführung zeigen, nicht das Aussehen in LogicWorks. Ein Bild mit Symbolen erzeugt
  `java -jar target/lwcct.jar svg`.

## In LogicWorks öffnen (Windows, PowerShell)

```powershell
powershell -ExecutionPolicy Bypass -File perl\lw-shot.ps1 -File X.cct -Png bild.png [-Window] [-Menu "Simulation>Clear Unknowns"] [-Keep]
powershell -ExecutionPolicy Bypass -File perl\lw-open-check.ps1 -File X.cct
powershell -ExecutionPolicy Bypass -File perl\lw-click.ps1 -Real -File X.cct -Out bilder -Steps "reset:290,41 348,125;s1:1413,448"
```

- **`lw-shot`:**
  - öffnet die Datei in einem neuen LogicWorks-Fenster und speichert ein Bildschirmfoto,
  - schließt das Fenster danach und beantwortet „Speichern?“ mit *Nein*, die Datei bleibt also unverändert,
  - lässt andere LogicWorks-Fenster unberührt,
  - `-Window` nimmt nur das eigene Fenster auf, auch wenn es verdeckt ist,
  - `-Menu` führt Menübefehle aus.
- **`lw-open-check`:** meldet `OK` oder `FEHLER` mit dem Text des Fehlerdialogs (Exit-Code 1). Erscheint die Datei nach
  46 s nicht im Fenster, ist das auch ein `FEHLER`.
- **Drucker:** LogicWorks fragt beim Öffnen den Standarddrucker nach der Blattgröße und wartet, wenn er nicht antwortet.
  Die Skripte brechen das Warten ab, sobald Windows es meldet (nach 4 bis 13 s). Mit einem erreichbaren Standarddrucker,
  zum Beispiel „Microsoft Print to PDF“, entfällt das Warten.
- **`lw-click`:**
  - führt Schritte aus: Klicks an Bildschirmpunkten, warten, dann ein Foto `<name>.png`,
  - Schalter reagieren nur mit `-Real`, also echten Mausklicks.
