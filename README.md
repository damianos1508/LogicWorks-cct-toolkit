# LogicWorks-cct-toolkit

Java-Bibliothek und Kommandozeile für LogicWorks-4-Schaltungen (`.cct`): einlesen, als Objektmodell darstellen,
bytegenau zurückschreiben, nach SVG oder Verilog exportieren. Keine Laufzeit-Abhängigkeiten, Java 21+.

Das Dateiformat ist in **[docs/FORMAT.md](docs/FORMAT.md)** beschrieben.

## Bauen

```
mvn package          # Tests + target/lwcct.jar
```

Die Tests lesen zusätzlich alle `.cct`/`.clf` unter `C:\Schaltungen`, falls vorhanden
(anderer Ordner: `mvn test -Dlwcct.corpus=PFAD`). Ist Icarus Verilog installiert (`winget install Icarus.Verilog`,
Standardpfad `C:\iverilog\bin`, sonst `-Dlwcct.iverilog=PFAD`), wird jeder Verilog-Export damit übersetzt und ein
Teil davon simuliert; ohne iverilog werden diese Tests übersprungen.

## Kommandozeile

```
java -jar target/lwcct.jar info    Halbaddierer.cct            # Typen, Bauteile, Netze, Busse
java -jar target/lwcct.jar write   Halbaddierer.cct kopie.cct  # über das Modell neu schreiben (bytegleich)
java -jar target/lwcct.jar svg     Halbaddierer.cct bild.svg   # Übersichtsbild, dazu bild.TYP.svg je Unterschaltung
java -jar target/lwcct.jar verilog Halbaddierer.cct ha.v       # strukturelle Verilog-Netzliste
```

Ohne Ausgabedatei schreiben `svg` und `verilog` auf die Standardausgabe. `write` überschreibt nie die
Eingabedatei. Exit-Code 0 = ok, 1 = Fehler (z. B. kaputte Datei), 2 = falscher Aufruf.

## Bibliothek

```java
Cct c = Cct.read(Path.of("Volladdierer.cct"));
for (Cct.Device d : c.top().devices())
    System.out.println(d.id() + " " + c.typeOf(d).name() + " " + d.name());

Cct.Type ha = c.types().get("48 1");          // Typschlüssel "Gruppe Index"
Cct.Circuit inner = c.circuitOf(ha);          // Innenschaltung einer Unterschaltung

c.top().devices().get(1).nameNode().setStr("A_IN");   // Änderung über den Knoten
c.write(Path.of("Volladdierer_neu.cct"));              // alles andere bleibt bytegleich

String svg = SvgExport.toSvg(c, c.top());
String v   = VerilogExport.toVerilog(c, "Volladdierer");
```

| Klasse | Aufgabe |
|---|---|
| `Node` | verlustfreier S-Ausdruck-Parser/-Schreiber (auch `.clf`) |
| `Cct` | Objektmodell: `Type`, `Pin`, `Device`, `Net`, `Bus`, `Segment`, `Attach`, `Circuit` |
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
- **Bearbeiten**: kein typisiertes Editier-API (Bauteile setzen, verdrahten). Dafür gibt es die Perl-Werkzeuge
  im circuits-Repo (`lw-build`); hier ändert man Knoten direkt.
- `.clf`-Bibliotheken nur auf Syntaxebene.
