# How-to

Schritt-für-Schritt-Rezepte. Jedes Beispiel ist mit den Beispieldateien in `src/test/resources` ausprobiert
(`Halbaddierer.cct`, `DFF3BitZaehler.cct`); die Ausgaben unten sind echte Ausgaben.
Die Befehle laufen im Hauptordner des Repos. Zum Nachmachen die beiden Dateien vorher dorthin kopieren:
`cp src/test/resources/Halbaddierer.cct src/test/resources/DFF3BitZaehler.cct .`
Für eine eigene Schaltung statt `Halbaddierer.cct` deren Pfad einsetzen.

- [1. Installieren und bauen](#1-installieren-und-bauen)
- [2. Eine Schaltung ansehen (`info`)](#2-eine-schaltung-ansehen-info)
- [3. Ein Bild erzeugen (`svg`)](#3-ein-bild-erzeugen-svg)
- [4. Mit Verilog simulieren (`verilog` + Icarus)](#4-mit-verilog-simulieren-verilog--icarus)
- [5. Eine Datei per Programm ändern (Bibliothek)](#5-eine-datei-per-programm-ändern-bibliothek)
- [6. Die Tests laufen lassen](#6-die-tests-laufen-lassen)
- [7. Wenn etwas nicht klappt](#7-wenn-etwas-nicht-klappt)

## 1. Installieren und bauen

Voraussetzungen: **JDK 21 oder neuer** und **Maven 3.9+** (`java -version`, `mvn -v`).

```
git clone https://github.com/damianos1508/LogicWorks-cct-toolkit.git
cd LogicWorks-cct-toolkit
mvn package
```

Ergebnis: `target/lwcct.jar` (ohne Abhängigkeiten, läuft überall mit Java 21+). Schneller ohne Tests:
`mvn package -DskipTests`.

Optional für Abschnitt 4: Icarus Verilog (`winget install Icarus.Verilog`, landet in `C:\iverilog\bin`).

## 2. Eine Schaltung ansehen (`info`)

```
java -jar target/lwcct.jar info Halbaddierer.cct
```

```
Halbaddierer.cct: 4 Typen, 6 Bauteile, 4 Netze, 0 Busse
Typen
  [1 1] AND-2: INA INB OUT(aus)
  [5 2] XOR-2: INA INB OUT(aus)
  [3E 1] Port In: PIN1(aus)
  [3E 2] Port Out: PIN1
Bauteile
  #1 AND-2 at (140,-1120)
  #3 [a] Port In at (-1610,-770)
  #5 [sum] Port Out at (1820,-420) IA
  ...
Netze
  N1 -: #1.INA #4[b].PIN1 #2.INB
  ...
```

So liest man es:

- `[1 1]` ist der Typschlüssel „Gruppe Index“, mit ihm holt man den Typ in der Bibliothek (`c.types().get("1 1")`).
- `(aus)` markiert Ausgänge.
- `#5` ist die Objekt-ID des Bauteils, `[sum]` sein Name.
- `IA` ist die Lage: gespiegelt links↔rechts (Tabelle in [FORMAT.md](FORMAT.md), Abschnitt 4.1).
- Ein Netz listet seine Anschlüsse als `#Bauteil.Pin`.

## 3. Ein Bild erzeugen (`svg`)

```
java -jar target/lwcct.jar svg Halbaddierer.cct ha.svg
```

- `ha.svg` zeigt die oberste Ebene: Bauteile mit ihrem LogicWorks-Symbol in richtiger Lage, Leitungen, Busse und Namen.
- Für jede Unterschaltung entsteht zusätzlich `ha.TYP.svg` mit ihrer Innenschaltung.
- Öffnen kann man das in jedem Browser.
- Symbole, die nicht lesbar sind (Bitmaps im Symbol), werden als Kasten mit Pin-Namen gezeichnet.

## 4. Mit Verilog simulieren (`verilog` + Icarus)

### 4.1 Kombinatorisch: Halbaddierer

```
java -jar target/lwcct.jar verilog Halbaddierer.cct ha.v
```

Aus den Port-In/Port-Out-Bauteilen werden die Modulports. Das Modul heißt wie die Datei:

```verilog
module Halbaddierer (a, b, sum, carry);
  ...
  and d1 (n3, n1, n2);
  xor d2 (n4, n2, n1);
```

Testbench `ha_tb.v` dazu:

```verilog
module tb;
  reg a, b; wire sum, carry;
  Halbaddierer dut (.a(a), .b(b), .sum(sum), .carry(carry));
  integer i;
  initial begin
    for (i = 0; i < 4; i = i + 1) begin
      {a, b} = i; #10;
      $display("a=%b b=%b -> sum=%b carry=%b", a, b, sum, carry);
    end
    $finish(0);
  end
endmodule
```

```
iverilog -o ha.vvp ha.v ha_tb.v
vvp -n ha.vvp
```

```
a=0 b=0 -> sum=0 carry=0
a=0 b=1 -> sum=1 carry=0
a=1 b=0 -> sum=1 carry=0
a=1 b=1 -> sum=0 carry=1
```

### 4.2 Mit Takt und Schaltern: 3-Bit-Zähler

Hat eine Schaltung keine Ports, sondern Schalter, Takt und Proben, wird das Modul ohne Ports erzeugt. Man
greift dann mit hierarchischen Namen hinein:

- **Netze** heißen wie in LogicWorks (`q0`, `clk`), unbenannte `nC`, `n10`, …
- **Bauteile** heißen `d` + Objekt-ID (`d6` = `#6`). Bei einem Namenskonflikt mit einem Netz wird `_` angehängt (`d1_`).
- **Schalter** (`Binary Switch`, `Hex Keyboard`) starten mit dem in der Datei gespeicherten Pegel. Umschalten geht über `dut.dN.state = …`.
- **Takt** (`Clock`) läuft mit den Zeiten aus der Datei.

```
java -jar target/lwcct.jar info DFF3BitZaehler.cct     # welche #ID ist welcher Schalter?
java -jar target/lwcct.jar verilog DFF3BitZaehler.cct z.v
```

```verilog
module tb;
  DFF3BitZaehler dut ();
  initial begin
    dut.d6.state = 1; #5 dut.d6.state = 0;    // Schalter R kurz auf 1: Zähler löschen
    repeat (9) @(posedge dut.clk) #1 $display("t=%0t  q2q1q0=%b%b%b", $time, dut.q2, dut.q1, dut.q0);
    dut.d4.state = 0;                         // Schalter u = 0: rückwärts
    repeat (3) @(posedge dut.clk) #1 $display("t=%0t  q2q1q0=%b%b%b (runter)", $time, dut.q2, dut.q1, dut.q0);
    $finish(0);
  end
endmodule
```

```
t=21  q2q1q0=001
t=41  q2q1q0=010
...
t=161  q2q1q0=000
t=181  q2q1q0=001
t=201  q2q1q0=000 (runter)
t=221  q2q1q0=111 (runter)
```

Wichtig:

- **`$finish(0)`** beendet die Simulation. Ein `Clock`-Modul läuft sonst endlos weiter.
- **Welche Bibliotheksteile Verhalten haben**, steht in [FORMAT.md](FORMAT.md), Abschnitt 3.1. Andere werden leere Module mit dem Kommentar `behaviour not modelled`.
- **Unterschaltungen** werden eigene Module, Wizard-PROMs eine ROM-Tabelle.

## 5. Eine Datei per Programm ändern (Bibliothek)

Das Modell hält den kompletten Dateibaum. Was man nicht anfasst, wird **bytegleich** zurückgeschrieben.
Beispiel: den Eingang `a` in `A_IN` umbenennen.

```java
import lwcct.*;
import java.nio.file.Path;

public class Umbenennen {
    public static void main(String[] args) throws Exception {
        Cct c = Cct.read(Path.of(args[0]));
        for (Cct.Device d : c.top().devices())
            if ("a".equals(d.name())) d.nameNode().setStr("A_IN");
        c.write(Path.of(args[1]));
    }
}
```

```
java -cp target/lwcct.jar Umbenennen.java Halbaddierer.cct ha_neu.cct
java -jar target/lwcct.jar info ha_neu.cct      # #3 [A_IN] Port In ...
```

LogicWorks öffnet die geänderte Datei normal.

Weitere Einstiegspunkte:

| Aufgabe | Aufruf |
|---|---|
| Typ eines Bauteils | `c.typeOf(device)` |
| Innenschaltung einer Unterschaltung | `c.circuitOf(type)` |
| Wo ein Pin in der Zeichnung liegt | `c.placement(device)` liefert die Matrix `{a,b,c,d,e,f}`, dann `x' = a·x + c·y + e`, `y' = b·x + d·y + f` |
| Rohknoten (alles, wofür es kein Feld gibt) | `device.node()`, `type.node()`; Aufbau in [FORMAT.md](FORMAT.md) |
| SVG / Verilog im Programm | `SvgExport.toSvg(c, c.top())`, `VerilogExport.toVerilog(c, "Name")` |

Es gibt **kein** Java-Editier-API zum Setzen oder Verdrahten von Bauteilen. Dafür die Perl-Werkzeuge in `perl/`
nehmen (`lw-build`, Beschreibung in [perl/README.md](../perl/README.md)), danach mit `check` prüfen:

```
java -jar target/lwcct.jar check neu.cct     # Leitungen, die nicht am Pin enden (alle Ebenen)
```

## 6. Die Tests laufen lassen

```
mvn test
```

Die Tests laufen auf vier Ebenen:

- **Fixtures:** Eingebaute Beispieldateien laufen immer.
- **Korpus:** Mit `mvn test -Dlwcct.corpus=D:\meine\schaltungen` wird jede `.cct`/`.clf` dieses Ordners gelesen, bytegleich zurückgeschrieben, exportiert und auf Lage der Leitungsenden geprüft.
- **Icarus:** Ist Icarus installiert, wird jeder Verilog-Export übersetzt und ein Teil simuliert. Anderer Pfad: `-Dlwcct.iverilog=D:\iverilog\bin`.
- **Perl:** Liegt `perl` im Pfad, laufen die Tests der Perl-Werkzeuge (`perl/t/werkzeuge.t`) mit. Außerdem muss der Perl-Parser aus jeder Datei dieselbe Netzliste lesen wie die Java-Bibliothek.

Fehlt Korpus, Icarus oder Perl, werden diese Tests übersprungen, nicht rot.

## 7. Wenn etwas nicht klappt

| Meldung / Effekt | Ursache, Abhilfe |
|---|---|
| Exit-Code 1, z. B. `Record '?' nicht geschlossen (Byte 300)` | Die Datei ist kein gültiger S-Ausdruck, meist weil sie abgeschnitten ist (Kopie unvollständig, Speichern abgebrochen). Eine vollständige Fassung nehmen (`.bak` von LogicWorks). |
| Exit-Code 2 | Falscher Aufruf; ohne Argumente zeigt `java -jar lwcct.jar` die Hilfe. |
| `Die Eingabedatei wird nicht ueberschrieben` | `write` überschreibt nie die Eingabedatei; anderen Ausgabenamen angeben. |
| Bauteil im SVG nur als Kasten | Sein Symbol enthält eine Bitmap oder einen nicht unterstützten PICT-Befehl ([FORMAT.md](FORMAT.md), Abschnitt 7). |
| Verilog-Modul ist leer (`behaviour not modelled`) | Für dieses Bibliotheksteil gibt es noch kein Verhaltensmodell. Selbst eins schreiben und statt des leeren Moduls einbinden. |
| `vvp` endet nicht | Es fehlt `$finish(0)` in der Testbench (ein Takt läuft endlos). |
