# Hinweise für KI-Assistenten (Codex, Cursor, Copilot, Claude Code, Gemini CLI u. a.)

Dieses Repo liest, prüft, simuliert und erzeugt Schaltungen für **LogicWorks 4** (`.cct`). Vor dem ersten Bau lesen:
[perl/README.md](perl/README.md) (Werkzeuge, Bauplan-Befehle, Testdateien) und [docs/LOGICWORKS.md](docs/LOGICWORKS.md)
(was beim Öffnen in LogicWorks abstürzt und warum).

## Eine Schaltung bauen

Alle Befehle laufen im Hauptordner dieses Repos. Fehlt `target/lwcct.jar`, zuerst `mvn -q package -DskipTests`:
ohne sie prüft `lw-check` nicht, ob Leitungen am Pin enden.

Vor dem Bauen:
- **Ablageort:** Ergebnisse nie in diesem Repo ablegen, sondern dort, wo der Nutzer es sagt. Sagt er nichts, fragen.
- **Abgabe, Aufgabe, Praktikum:** Dann gibt es meist ein Aufgabenblatt mit festen Vorgaben. Erst danach fragen, nicht
  selbst eine Spezifikation erfinden.
- Fehlt sonst etwas (Bitbreite, Bedienelemente), sinnvoll annehmen und die Annahmen am Ende nennen.
- Nur in den Ordnern suchen, die der Nutzer nennt, nicht auf der ganzen Festplatte.

1. **Spezifikation klären:** Eingänge, Ausgänge, Bedienelemente (Hex Keyboard, Binary Switch, Anzeige, Lampe) oder
   Ports, wenn die Schaltung später ein Baustein werden soll.
2. **Bauplan schreiben**, als Textdatei oder erzeugt von einem kleinen Skript. Vorbild: `perl/t/addierer4.txt`
   (4-Bit-Addierer von Grund auf).
   - Start ist die leere Datei `perl/Leer.cct`. Bauteile kommen aus den LogicWorks-Bibliotheken, dafür muss
     LogicWorks installiert sein.
   - Typ- und Pinnamen nachsehen, nicht raten: `perl perl/lw-clf.pl list` listet alle Bauteile mit ihren Pins
     (z. B. `NOT` → `INA OUT`, `D Flip Flop wo/SQ/` → `D CLK R/ Q`, `Clock` → `Q0`).
     Register mit Laden: `Reg-8` hat kein Enable. Dafür je Bit `D Flip Flop En wo/SQ/` (`D CLK EN R/ Q`) nehmen.
   - Jeden Pin anschließen. Unbenutzte Gatter-Eingänge an +5V oder Ground.
   - Ab etwa 8 Signalen, die gemeinsam zwischen Blöcken laufen, einen Bus verwenden (`bus`, `breakout`, oder die
     fertige Schaltung mit `lw-busbau` neu zeichnen). Faustregel für lw-busbau: etwa 8 Bausteine je Spalte;
     Bausteine eines Bits (z. B. Register-Bit und Volladdierer) in dieselbe Spalte. Jedes Signal auf genau einem Bus, nie eine Leitung von
     Breakout zu Breakout. Siehe docs/LOGICWORKS.md, Abschnitt 4.
   - Hilfsnetze eindeutig benennen.
   - Eigene Bausteine aus einer `.clf`: `library PFAD/meine.clf`, dann `gate H TYPNAME pin=netz ...` wie bei jedem Bauteil.
   - Am Ende `anordnen @0,0`, dann `wire alle`. Wurden Pins an schon gezeichnete Netze gehängt, auch `wire anbinden alle`.
   - Jede Verbindung wird als Leitung gezeichnet, nie nur per Namen, außer der Nutzer will es ausdrücklich. Findet
     `wire` keinen Weg, bricht `lw-build` mit FEHLER ab: dann Bauteile weiter auseinander setzen und neu bauen.
3. **Bauen und fertig machen.** Kein Werkzeug überschreibt seine Eingabe, deshalb über Zwischennamen:
   ```
   perl perl/lw-build.pl perl/Leer.cct plan.txt S_roh.cct
   perl perl/lw-blatt.pl S_roh.cct S_blatt.cct
   perl perl/lw-pegel.pl S_blatt.cct Schaltung.cct --time 100 --set "SCHALTER=0@0"
   ```
   - Hinweise wie „offener Eingang DS_D3 angeschlossen“ sind normal: Solche Stummel verhindern Abstürze in
     LogicWorks und bleiben ungezeichnet. Ein Hex Keyboard ohne `STB=` wird zum „Hex Keyboard wo/STB“.
   - `lw-blatt` passt das Zeichenblatt an.
   - `lw-pegel` speichert einen Anfangszustand. Sonst liefern nie umgelegte Schalter in LogicWorks Z, siehe
     docs/LOGICWORKS.md. `--set` nimmt Bauteilnamen von Schaltern und Hex-Tastaturen. `--time`: lang genug, dass
     alle Gatter durchgerechnet sind (100 reicht für Schaltnetze). Die Meldung „unbekannt (X), nicht gespeichert“
     für Stummel ist normal. Flipflops starten als X:
     - mit Reset-Eingang einen kurzen Reset-Puls setzen: `--time 15 --set "RESET=1@0,0@8"`;
     - ohne Reset über die erste Taktflanke einen Wert laden. Der `Clock` von lw-build beginnt mit 1, die erste
       steigende Flanke kommt bei t = 20. Also z. B. `--time 35 --set "LADEN=1@0,0@25" --set "KB=0@0"`.
     - Ausnahme Bausteine (Unterschaltungen): Speicher darin startet in LogicWorks immer als X, lw-pegel wirkt nur
       auf der obersten Ebene. Solche Bausteine brauchen einen CLR- bzw. Reset-Eingang. Im Bericht sagen, dass man
       nach dem Öffnen einmal CLR betätigt.
4. **Prüfen**, immer die fertige Datei, jedes muss ohne Befund sein. Ein Hinweis ist nie „bekannt“ oder normal:
   er zeigt einen Fehler, den man vor dem Weiterbauen behebt.
   - `perl perl/lw-check.pl Schaltung.cct --all` (Verdrahtung und, mit `target/lwcct.jar`, Leitungsenden am Pin auf
     allen Ebenen). Die Ausgabe muss `Leitungsenden am Pin: ok` enthalten, nicht `NICHT geprueft`.
   - `perl perl/lw-funk.pl Schaltung.cct` (nichts nur per Namen verbunden; Bus-Signale über Breakouts sind erlaubt)
5. **Testen:** eine `.lwt`-Testdatei schreiben, Vorbild `perl/t/addierer4.lwt`.
   - Die Zeile `schaltung` auf die eigene Datei setzen (Pfad relativ zur `.lwt`).
   - Kombinatorisch möglichst alle Eingangsfälle, bei vielen Fällen die Tabelle mit einem kleinen Skript erzeugen.
   - Mit eigenem `Clock`: `schritt 20`, `start 10`, `abtasten 19`, ein Schritt je Takt. Ohne Clock einen Handtakt mit
     `takt` (perl/README.md, lw-test).
   - Lange Gatterketten (z. B. Übertrag über 8 Bit) brauchen länger als ein Takt von 20. Die Laufzeit zeigt
     `perl perl/lw-pfad.pl Schaltung.cct`. Dann den Clock langsamer stellen oder `schritt`/`abtasten` vergrößern.
   - **Sollwerte aus der Spezifikation berechnen**, nie aus der Simulation abschreiben.
   - `perl perl/lw-test.pl test.lwt` muss `ERGEBNIS: N/N` melden.
   - Lange Tests (über 1000 Schritte, Minuten): in unabhängige Dateien teilen, jede beginnt mit CLR/Reset, gemeinsame
     Festlegungen per `einbinden`. Zum schnellen Nachprüfen `--schritte VON-BIS`. Einen langen Lauf einmal im
     Hintergrund starten und abwarten, nie einen zweiten daneben. Ab 30 s meldet lw-sim den Fortschritt.
6. **Gegenprobe:** eine Kopie des Bauplans mit einem absichtlichen Fehler bauen (eine Zeile ändern, z. B. einen
   Gatter-Eingang an ein anderes Netz). Derselbe Test muss ihn finden: `lw-test test.lwt --circuit fehler.cct` meldet
   `<<< FEHLER` und endet mit Exit-Code 1.
7. **In LogicWorks öffnen**, wenn LogicWorks installiert ist (Windows):
   `powershell -ExecutionPolicy Bypass -File perl/lw-open-check.ps1 -File C:\voller\Pfad\Schaltung.cct`
   muss `OK` und den Dateinamen im Titel melden. In PowerShell aufrufen; aus Git Bash den Pfad mit Schrägstrichen
   schreiben (`C:/voller/Pfad/Schaltung.cct`), sonst gehen die Backslashes verloren. Nur diese Prüfung findet Abstürze beim Laden.
8. **Dem Nutzer sagen**, was offen ist: was nur simuliert und nicht in LogicWorks geklickt wurde, und Annahmen
   zur Spezifikation (z. B. was eine Lampe bei Subtraktion bedeutet).

## Eine Schaltung untersuchen („geht nicht“)

1. Die Prüfungen aus Schritt 4 und 7 laufen lassen, mit `--all`, also auch in allen Bausteinen. Eine Leitung neben dem
   Pin findet nur `lw-check` mit `lwcct.jar`: `lw-sim` rechnet dann trotzdem richtig, LogicWorks verbindet sie aber nicht.
2. Ohne Befund nach dem Symptom fragen (welcher Schalter, welche Anzeige, was erwartet, was passiert), dann dort suchen.
3. Den Fehler mit Stelle nennen (Bauteil, Pin, Ebene) und eine korrigierte Kopie anbieten, nie das Original ändern.

## Einen Baustein mit Testschaltung bauen

Vorbild: 8-Bit-Register `REG8` mit Bidir-Datenport, Pläne `perl/t/reg8_innen.txt` und `perl/t/reg8_test.txt`, Test
`perl/t/reg8.lwt`. Der Repo-Test (`perl/t/werkzeuge.t`) läuft genau diese Kette:

```
perl perl/lw-build.pl    perl/Leer.cct perl/t/reg8_innen.txt innen_roh.cct       # Innenschaltung mit Ports
perl perl/lw-busbau.pl   innen_roh.cct innen.cct --columns 2                      # ab ~8 Signalen mit Bus
perl perl/lw-baustein.pl perl/Leer.cct innen.cct REG8 reg8_typ.cct --left "LADEN LESEN CLK CLR" --bidir "D7 D6 D5 D4 D3 D2 D1 D0"
perl perl/lw-build.pl    reg8_typ.cct perl/t/reg8_test.txt test_roh.cct          # Testschaltung setzt gate R REG8 ...
perl perl/lw-busbau.pl   test_roh.cct test_bus.cct --columns 2
perl perl/lw-blatt.pl    test_bus.cct test_blatt.cct
perl perl/lw-pegel.pl    test_blatt.cct Reg8_Test.cct --time 20 --set "CLR=1@0,0@10"
perl perl/lw-test.pl     perl/t/reg8.lwt --circuit Reg8_Test.cct
```

- Port-Namen der Innenschaltung werden die Pin-Namen. Ihre Reihenfolge am Symbol legen `--left`, `--right` und
  `--bidir` fest. Bidir-Pins stehen links.
- Ports gehören nur in die Innenschaltung. Die Testschaltung hat Schalter, Tastaturen und Anzeigen.
- Ein Bidir-Port braucht innen einen Tri-State-Treiber und außen einen zweiten, der nur bei „Schreiben“ treibt. Sonst
  meldet lw-sim BUSKONFLIKT. `EN` am `Buffer-8 T.S.` ist LOW-aktiv, `OE/` am `Buffer-4 T.S.` ebenso.
- Speicher im Baustein braucht einen CLR-Eingang (siehe Schritt 3, lw-pegel).
- Danach Schritte 4 bis 8 wie oben, für beide Dateien: die Innenschaltung allein und die Testschaltung.

Regeln:
- `.cct`-Dateien nie von Hand oder mit Texteditoren ändern, nur mit den Werkzeugen. Die Dateien sind binär.
- Eingabedateien werden nicht überschrieben. Eine Datei, die gerade in LogicWorks offen ist, nicht überschreiben.
- Alle Verbindungen als gezeichnete Leitungen, nicht nur über Netznamen.

## Am Repo selbst arbeiten

- Testgetrieben: erst ein Test, der rot ist, dann der Code.
- `mvn test` prüft die Java-Bibliothek, die Perl-Werkzeuge (`perl/t/werkzeuge.t`) und dass Perl- und Java-Parser
  dieselbe Netzliste lesen. Mit `-Dlwcct.corpus=ORDNER` zusätzlich jede `.cct` eines Ordners.
- Keine privaten Pfade, Namen oder Schaltungen in dieses Repo.
