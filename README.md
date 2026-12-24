# LogicWorks-cct-toolkit

Java-Bibliothek und Kommandozeile für LogicWorks-4-Schaltungen (`.cct`): einlesen, als Objektmodell darstellen,
bytegenau zurückschreiben, nach SVG oder Verilog exportieren. Keine Laufzeit-Abhängigkeiten, Java 21+.

LogicWorks speichert Schaltungen in einem undokumentierten Binärformat. Dieses Projekt hat es nachgebaut
und beschreibt es vollständig in **[docs/FORMAT.md](docs/FORMAT.md)**. Schritt-für-Schritt-Rezepte stehen in
**[docs/HOWTO.md](docs/HOWTO.md)**. Was beim Öffnen in LogicWorks abstürzt und warum: **[docs/LOGICWORKS.md](docs/LOGICWORKS.md)**.
Arbeitsablauf für KI-Assistenten: [AGENTS.md](AGENTS.md) (`CLAUDE.md` und `GEMINI.md` verweisen darauf).

## Was es kann

- **Lesen und zurückschreiben, bytegleich:** Jede Datei aus dem Testkorpus wird gelesen und Byte für Byte gleich zurückgeschrieben. Eine Änderung bleibt auf die geänderte Stelle beschränkt.
- **Objektmodell:** Typen mit Pins und Symbol, Bauteile mit Lage, Netze mit Leitungen und Anschlüssen, Busse, Unterschaltungen auf allen Ebenen.
- **SVG:** Bauteile mit ihrem echten LogicWorks-Symbol (aus dem eingebetteten QuickDraw-PICT), richtig gedreht und gespiegelt, dazu Leitungen und Busse. Pro Unterschaltung ein eigenes Bild.
- **Verilog:** strukturelle Netzliste, ein Modul je Unterschaltung, Verhaltensmodelle für die üblichen Bibliotheksteile (Flipflops, Register, Zähler, Schieberegister, Mux, Decoder, Tristate, Takt, Schalter, Wizard-PROM/-RAM). Die Modelle sind gegen die Testvektoren der Bibliothek geprüft und laufen in Icarus Verilog.
- **Prüfen:** `check` findet Leitungen, die nicht am Pin enden, auf allen Ebenen. LogicWorks verbindet über den Anschluss-Eintrag, solche Fehler fallen deshalb weder beim Öffnen noch in der Simulation auf.
- **Bauen, simulieren, testen (Perl, Ordner `perl/`):** Schaltungen nach Bauplan ändern, Unterschaltungen erzeugen, Zeitsimulation, Testtabellen mit Soll/Ist, kritischer Pfad und mehr. Beschreibung in **[perl/README.md](perl/README.md)**.

## Schnellstart

Voraussetzungen: JDK 21+, Maven 3.9+. Optional für die Verilog-Simulation: Icarus Verilog.

```
git clone https://github.com/damianos1508/LogicWorks-cct-toolkit.git
cd LogicWorks-cct-toolkit
mvn package                                        # Tests + target/lwcct.jar
java -jar target/lwcct.jar info src/test/resources/Halbaddierer.cct   # Beispielschaltung aus dem Repo
```

## Bauen

```
mvn package                # Tests + target/lwcct.jar
mvn package -DskipTests    # nur das Jar
```

Mit `mvn test -Dlwcct.corpus=PFAD` lesen die Tests zusätzlich alle `.cct`/`.clf` eines eigenen Ordners. Dateien darin, die
absichtlich fehlerhaft bleiben, stehen in `PFAD/lwcct-ausnahmen.txt` (je Zeile ein Pfadende, `#` = Kommentar). Ist Icarus Verilog installiert (`winget install Icarus.Verilog`,
Standardpfad `C:\iverilog\bin`, sonst `-Dlwcct.iverilog=PFAD`), wird jeder Verilog-Export damit übersetzt und ein
Teil davon simuliert; ohne iverilog werden diese Tests übersprungen.

## Kommandozeile

`SCHALTUNG.cct` steht für den Pfad zur eigenen Schaltung, die anderen GROSS geschriebenen Namen für frei
wählbare Ausgabedateien. Zum Ausprobieren: `src/test/resources/Halbaddierer.cct`.

```
java -jar target/lwcct.jar info    SCHALTUNG.cct               # Typen, Bauteile, Netze, Busse
java -jar target/lwcct.jar check   SCHALTUNG.cct               # Leitungsenden am Pin (alle Ebenen), Exit 1 bei Befund
java -jar target/lwcct.jar write   SCHALTUNG.cct KOPIE.cct     # über das Modell neu schreiben (bytegleich)
java -jar target/lwcct.jar svg     SCHALTUNG.cct BILD.svg      # Übersichtsbild, dazu BILD.TYP.svg je Unterschaltung
java -jar target/lwcct.jar verilog SCHALTUNG.cct NETZ.v        # strukturelle Verilog-Netzliste
```

Ohne Ausgabedatei schreiben `svg` und `verilog` auf die Standardausgabe. `write` überschreibt nie die
Eingabedatei. Eine Bibliothek (`.clf`) enthält keine Schaltung: `write` kopiert sie, die anderen Befehle melden einen Fehler. Exit-Code 0 = ok, 1 = Fehler (z. B. kaputte Datei) oder Befund bei `check`, 2 = falscher Aufruf.

## Bibliothek

```java
Cct c = Cct.read(Path.of("SCHALTUNG.cct"));   // Pfad zur eigenen Schaltung
for (Cct.Device d : c.top().devices())
    System.out.println(d.id() + " " + c.typeOf(d).name() + " " + d.name());

Cct.Type ha = c.types().get("48 1");          // Typschlüssel "Gruppe Index"
Cct.Circuit inner = c.circuitOf(ha);          // Innenschaltung einer Unterschaltung

c.top().devices().get(1).nameNode().setStr("A_IN");   // Änderung über den Knoten
c.write(Path.of("NEU.cct"));                       // alles andere bleibt bytegleich

String svg = SvgExport.toSvg(c, c.top());
String v   = VerilogExport.toVerilog(c, "Modulname");
```

| Klasse | Aufgabe |
|---|---|
| `Node` | verlustfreier S-Ausdruck-Parser/-Schreiber (auch `.clf`) |
| `Cct` | Objektmodell: `Type`, `Pin`, `Device`, `Net`, `Bus`, `Segment`, `Attach`, `Circuit` |
| `Check` | Zeichnungsprüfungen, die LogicWorks nicht macht (Leitungsenden am Pin) |
| `SvgExport` | Leitungen, Busse, Pin-Stummel wie gespeichert; Bauteile mit ihrem Symbol (`Pict`, `Cct.placement`) |
| `VerilogExport` | Module für Unterschaltungen, Gatter als Verilog-Primitive, Ports, Konstanten |
| `PartModels` | Verhaltensmodelle der Bibliotheksteile (intern, von `VerilogExport` genutzt) |
| `Main` | Kommandozeile |

## Grenzen

- **Verilog**: Verhalten haben einfache Gatter (auch mit Inversionskreisen) und die üblichen Bibliotheksteile:
  D/JK/T-Flipflops, Reg-n, Counter-n, Shift Reg-n, Mux, Decoder, Tristate-Puffer, Takt, Schalter/Hex-Tastatur
  (Startwert aus dem gespeicherten Pegel), Wizard-PROM und -RAM – nach den `TestVectors.Dev` der Bibliothek,
  Annahmen stehen in `docs/FORMAT.md` 3.1. Andere Teile werden leere Module („behaviour not modelled“).
  Schalter setzt man im Testbench über `dut.dN.state = …`. Busse/Breakouts entfallen (nur Zeichnung).
- **SVG**: Bauteile mit ihrem Bibliothekssymbol (PICT) in richtiger Lage; Bitmaps, Clip-Regionen und
  Grautöne der PICTs werden nicht nachgebildet (ein nicht lesbares Symbol wird ein Kasten).
- **Bearbeiten**: kein typisiertes Editier-API (Bauteile setzen, verdrahten) in Java. Dafür gibt es die Perl-Werkzeuge
  in `perl/` (`lw-build`, `lw-baustein`, ...); in Java ändert man Knoten direkt.
- **Perl-Werkzeuge**: eigener Parser (`perl/LWcct.pm`). `ParserAgreementTest` verlangt, dass er aus jeder Datei dieselbe Netzliste liest wie die Java-Bibliothek (Bauteile, Netze, Pegel, auf allen Ebenen). Tests der Werkzeuge in `perl/t`, sie laufen in `mvn test` mit.
- `.clf`-Bibliotheken nur auf Syntaxebene.

## Projektaufbau

```
src/main/java/lwcct/   Node, Cct, Pict, Check, SvgExport, VerilogExport, PartModels, Main
src/test/java/lwcct/   JUnit-Tests (Fixtures, Korpus, Symbole, Icarus)
src/test/resources/    kleine Beispielschaltungen als Fixtures
docs/FORMAT.md         Dateiformat (mit [geprüft]/[Test]/[Annahme] je Aussage)
docs/HOWTO.md          Rezepte: ansehen, Bild, Simulation, Datei ändern, Tests
docs/LOGICWORKS.md     Praxiswissen: Abstürze beim Öffnen, Simulator-Eigenheiten, Bauteile
AGENTS.md              Arbeitsablauf für KI-Assistenten (CLAUDE.md, GEMINI.md verweisen darauf)
perl/                  Perl-Werkzeuge: lw-build, lw-sim, lw-test, lw-baustein, ... (perl/README.md)
```

Entwickelt testgetrieben. Jede Formatregel in `FORMAT.md` hat einen Test, der sie an echten Dateien prüft.

## Lizenz

Nicht-kommerzielle Nutzung (Studium, Lehre, Forschung) ist frei. In jeder Arbeit, die abgegeben, veröffentlicht
oder weitergegeben wird (Abgaben, Abschlussarbeiten, Veröffentlichungen, Lehrmaterial), muss das Repo genannt
werden. Kommerzielle Nutzung nur mit schriftlicher Erlaubnis. Der verbindliche Text steht in [LICENSE](LICENSE).

**Abgaben und Prüfungen:** Ob du das Toolkit für eine Abgabe oder Prüfung verwenden darfst, legen deine
Prüfungsordnung und deine Lehrenden fest, nicht dieses Repo. Wenn du es verwendest, nenne es in der Abgabe
(LICENSE, Abschnitt 3c). Das Repo enthält keine Lösungen zu Kursaufgaben.
