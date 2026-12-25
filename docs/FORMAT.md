# LogicWorks 4 – Dateiformat `.cct` / `.clf`

Diese Beschreibung ist keine Herstellerdoku. Ihre Aussagen sind durch Ausprobieren überprüft (Dateien erzeugen, in
LogicWorks 4 öffnen, Verhalten beobachten, gespeicherte Dateien vergleichen) oder als Annahme markiert:

- **[geprüft]** – im Korpus nachgezählt oder in LogicWorks ausprobiert,
- **[Test]** – durch einen Test in diesem Repo abgesichert (Klasse in Klammern),
- **[Annahme]** – plausibel, aber nicht bewiesen.

Korpus = 138 `.cct`/`.clf`-Dateien des Autors, mit LogicWorks 4 erstellt (Stand 07.12.2026). Zahlen sind hexadezimal,
wenn nicht anders gesagt.

## 1. Syntax

Eine Datei ist **ein** binärsicherer S-Ausdruck. Ein Record ist

```
'(' Tag Inhalt ')'
```

- **Tag** = genau 1 Byte direkt nach `(`, z. B. `F`, `8`, `<`, `B`, oder ein Byte ≥ 0x80 (`\x83`, `\x88`, …).
- **Inhalt** = beliebige Folge aus Text (Atome) und Kind-Records, auch gemischt: `(94(7…)(7…))` hat das Atom `4`
  und zwei Kinder. Leerzeichen trennen Atome. **[Test: NodeTest]**
- **Zahlen** sind hexadezimal in Großbuchstaben, negative mit `-`: `(W8C -460)` = (140, −1120). **[geprüft]**
  Koordinaten sind 16 Bit: generierte Dateien schreiben −25076 auch als `9E0C`, und Positionen am Rand laufen
  über (32830 ≙ −32706). Das Modell liest sie vorzeichenbehaftet 16 Bit. **[Test]**
- **Strings** haben eine Längenangabe und **kein** schließendes Anführungszeichen:
  `(g5 "Hallo)` – Muster `(Tag [Leerzeichen]LÄNGE Leerzeichen " Bytes)`. Der Inhalt darf `(`, `)` und
  Zeilenumbrüche enthalten, er wird nur über die Länge übersprungen. Das gilt für jeden Tag (`g`, `h`, `j`, …);
  vor der Länge kann ein Leerzeichen stehen (`(j 3 "abc)`). **[Test: NodeTest]**
- **Blobs**: `(rLÄNGE Bytes)` (Bilder, Druckereinstellungen, PROM-Daten) und in Bibliotheken
  `(\x8BLÄNGE"Bytes)` (eingebettete Datei). Über die Länge übersprungen. **[Test: NodeTest]**
- **Zeichensatz**: Bytes, keine Kodierung. Namen sind praktisch Windows-1252; dieses Werkzeug hält jedes Byte als
  ISO-8859-1-Zeichen und schreibt es unverändert zurück.
- **Nachspann**: Hinter dem Ende des äußersten Records können Restbytes stehen. Gesehen in eigenen Bibliotheken:
  LogicWorks überschreibt die Datei offenbar, ohne sie zu kürzen, sodass das Ende einer älteren, längeren
  Fassung stehen bleibt. Alles nach dem ersten vollständigen Top-Record wird ungelesen mitgeschrieben, in Java wie in Perl.
  **[Test: NodeTest, RoundTripTest, dateien.t]**

**Bytegenauer Round-Trip:** Parsen und Schreiben ergibt für alle Korpusdateien dieselben Bytes. Beim Schreiben
wird die Längenangabe eines geänderten Strings neu berechnet. **[Test: RoundTripTest]**

## 2. Aufbau einer `.cct`

```
(F41000103 D                       Kopf: Version
  (V(gA "LogicWorks)(g3 "DMT)(g4 "CCSL))
  (3 …)                            unbekannt
  (9 n (7(\x88 0)(h1 "a)) …)       Portliste – nur, wenn die Datei als Unterschaltung taugt
  (\x85 …) …                       ~97 Attribut-Definitionen
  (8 …) …                          Typen (Bauteilsymbole)
  (E …))                           oberste Schaltungsebene
```

**[geprüft]** Neue Typen werden direkt vor `(E` eingefügt.

### 2.1 Attribut-Definition `(\x85 …)`

```
(\x85(G401010)(\x8710)(\x8450)(gC "DateStamp.OS))
```
`G` = Flags, `\x84` = Attribut-ID (hex), `g` = Name. Bauteile verweisen später nur auf die ID
(`(\x83(\x844F)…)` = Attribut 4F „DateStamp.Dev"). **[geprüft]**

## 3. Typ `(8 …)`

```
(8 (G2)? (l ID) (m ..)? (j "Name) (U Gruppe Index) (c(r PICT)) (\x9B Rahmen) Attribute…
   (9 n nIn nOut Pin…) (e(r Daten))? (E Innenschaltung)?)
```

Beispiel (AND-2 aus `Halbaddierer.cct`, Bild gekürzt):

```
(8(l1A0D9C6)(j5 "AND-2)(U1 1)(c(rA3 <PICT>)(\x9B71C B1A 914 C78)
  (\x83(\x85(g7 "LibName))(G9002)(g14 "Simulation Gates.clf)) …
  (93 2 1 (7(W0 8C)(\x880)(I2)(\x958C)(h3 "INA))
          (7(W0 118)(\x880)(I2)(\x958C)(h3 "INB))
          (7(W1EA D2)(\x881)(\x958C)(h3 "OUT))))
```

| Feld | Bedeutung |
|---|---|
| `U g i` | **Typschlüssel**. Bauteile verweisen mit `(X g i)` darauf. Gruppe ist für Bibliotheksteile frei wählbar (nur eindeutig), **Unterschaltungen müssen Gruppe 48 haben**, sonst simuliert LogicWorks sie nicht. **[geprüft]** |
| `j` | Name, rechts evtl. mit Leerzeichen aufgefüllt. Fehlt bei den namenlosen Gattern der 74181-Innenschaltung (7400DEVS): Gruppe 1 = AND, 2 = NAND. **[geprüft]** |
| `c(r PICT)` | Symbol als QuickDraw-v1-PICT, 1 PICT-Pixel = 14 Einheiten (siehe 3.4). |
| `\x9B` | Kasten des Gatterkörpers (links oben rechts unten, absolut in PICT-Einheiten×14), ohne leere Zeilen und Pin-Striche am Rand des Bildes; bei AND-2 42 Einheiten unter dem Bildrand, bei XOR-2 28 rechts und 56 unter ihm. Für Zeichnen und Pins **nicht** der Ursprung (siehe 3.4). **[Test]** |
| `(\x83(\x85(g "Name))(G..)(g "Wert))` | Attribut mit Namen inline (LibPath, LibName, TestVectors.Dev, …). |
| `9 n nIn nOut` | Pinliste; danach je Pin ein `7`-Record. |
| `e(r ..)` | Daten eines Wizard-PROM/RAM, siehe 3.2. |
| `E` | Innenschaltung einer Unterschaltung (gleicher Aufbau wie die oberste Ebene). |

### 3.1 Pin `(7 …)`

```
(7 (W x y) (\x88 Art)? (I Richtung)? (\x95 Länge)? (G1)? (h "Name))
```

- Die **Pinnummer** ist die 1-basierte Position in der Liste; Netze verweisen mit `(Y Bauteil Pinnummer)` darauf.
- `W` = innerer Endpunkt (am Körper) relativ zum Bauteilursprung.
- **Art** `\x88`: 0 Eingang, 1 Ausgang, 2 Tri-State, 3 Quelle (Schalter, Tastatur) / Bidir, 7 Bus-Pin (Breakout),
  8 Ground, 9 +5V. Fehlt → 0. Achtung: *Port In* hat Art 1 (treibt nach innen), *Port Out* Art 0. **[geprüft]**
- **Richtung** `I` (in die der Stummel vom Körper wegläuft): fehlt = rechts, 2 = links, 1 = unten, 0 = oben.
  Im Korpus kommen nur diese vier vor; Typ-Pin + Richtung + Länge ergibt bei ungedrehten Bauteilen in
  112 429 von 114 129 Anschlüssen genau den gespeicherten Stummel. **[geprüft]**
- **Länge** `\x95`: Stummellänge, Standard 8C (140).
- `G1` = Inversionskreis (low-aktiver Eingang, z. B. „AND-3 (2-Inv)"). **[geprüft]**

**Verhalten aus `TestVectors.Dev`**: Bibliothekstypen tragen ihre Prüftabelle als Attribut, z. B.
`$TIME $I S/ $I R/ $I D $I CLK $E Q/ $E Q` und dann Zeilen mit Werten (`.X` unbekannt, `.DC` egal). Daraus für die
D-Flipflops **[geprüft]**: steigende CLK-Flanke übernimmt D; `S/`/`R/` wirken sofort und LOW-aktiv. **Ausnahme
„D Flip Flop n.i. RS“** (n.i. = nicht invertiert): S und R sind HIGH-aktiv, obwohl die Pins `S/` und `R/` heißen
(Zeile `1 0 0 0 → Q/=0 Q=1`). „D Flip Flop En wo/SQ/“: EN HIGH-aktiv, EN=0 hält bei Flanke **[geprüft]**.

Weitere Bibliotheksteile nach ihren Vektoren (`lwcct.PartModels`, jede Regel in `PartModelsTest` gegen die
Vektorzeilen mit Icarus Verilog simuliert) **[Test]**:

| Teil | Verhalten |
|---|---|
| T Flip Flop | steigende C-Flanke kippt bei T=1; R/ asynchron LOW-aktiv |
| JK Flip Flop (n.i.) | J K wie üblich bei C-Flanke; S R asynchron; S und R zugleich → Q = Q/ = 1. Flankenrichtung steigend **[Annahme]**: die Vektoren geben nur Pulse `.C` |
| Reg-n | steigende CLK übernimmt D; CLR asynchron HIGH-aktiv („inv CLR“: LOW-aktiv) |
| Counter-n | CLR asynchron HIGH; Flanke: LD=0 lädt D (EN egal), sonst EN=0 zählt (UP=1 auf, 0 ab); CO=0 am letzten Zustand der Zählrichtung |
| Shift Reg-n | Flanke: LD=0 lädt D, sonst schiebt Q0→Q1…, SI nach Q0 |
| Mux-n | Q = D[S]; EN (mit Inversionskreis) inaktiv → Q = **1** (T.S.-Varianten: Z) |
| Decoder-n | gewählter Ausgang 0, Rest 1; EN/ = 1 → alle 1 |
| Buffer-n T.S. | Q = D bei aktivem Enable, sonst Z |
| Binary Switch, Hex Keyboard | Startwert = gespeicherter Pegel der Netze, sonst Z |
| Clock | Bauteil-Attribut `(\x83(\x84 37)(G1041002)(g "10,10"))` (Delay.Dev) = HIGH-Zeit,LOW-Zeit; beginnt HIGH wie lw-sim **[Annahme]** |
| Wizard-PROM | Daten aus `(e(r …))`, siehe 3.2 – gegen die Hex-Datei geprüft, aus der er erzeugt wurde |
| Wizard-RAM | schreibt DI an A, solange /WE=0 (pegelgesteuert); /CE, /OE ignoriert **[Annahme]** |
| TSBUF4 (74xx) | PIN1–4 → PIN5–8 bei PIN9=0, sonst Z **[Annahme]** (keine Vektoren, Regel aus lw-sim) |

Häufige Pinbelegungen: NAND-2 = INA 1, INB 2, OUT 3; „D Flip Flop wo/SQ/" = D 1, CLK 2, R/ 3 (asynchron,
low-aktiv), Q 4; Wizard-PROM = In0… dann Out0…

### 3.2 PROM-Daten (PLA/PROM/RAM-Wizard)

`(e(r Daten))`: 8 Byte Kopf (`00 01 80 00 00 00` + 2 Byte Länge der Masken), danach je Ausgang j eine Wertemaske
und eine Unbekannt-Maske mit je 2^n Bit, little endian, Bit a = Adresse a. LogicWorks ordnet die Datenspalten den
Ausgängen in Pin-Reihenfolge zu. **[geprüft]** (Im Objektmodell nicht ausgewertet; Zugriff über `type.node()`;
der Verilog-Export macht daraus eine ROM-Tabelle, unbekannte Bits als `x`.)

### 3.3 Breakout (Bus-Abzweig)

Typ „Breakout", Schlüssel `29 n`. Pin 1 „Bus", Art 7, bei (0,46), Richtung unten, Länge (n−1)·8C+46.
Signal-Pins bei (8C, i·8C), Länge D2. LogicWorks benennt die Signal-Pins nach den Signalen (`Bus u q0`), Typen
werden über Instanzen hinweg wiederverwendet. **[geprüft]**

### 3.4 Symbol (PICT)

`(c(r …))` ist ein QuickDraw-PICT Version 1: Größenwort, picFrame (oben links unten rechts), `11 01`, dann
Opcodes mit 1 Byte bis `FF`. Typ-Koordinate = PICT-Pixel × 14 − linke obere Ecke des PICT-Rahmens: LogicWorks legt das Bild mit seinem Rahmen in den Kasten ab `W`. Dann sitzt die Spitze jedes Gatters auf Pin OUT und die Pin-Striche im Bild auf den Pins (`SvgExportTest.gateTipSitsOnOutputPin`); mit `\x9B` als Ursprung saßen AND/OR/XOR 42–56 Einheiten zu hoch. **[Test]**
Vorkommende Opcodes: Linien `20–23`, Rechteck/Oval `30–5C`, Bögen `60–6C` (Winkel 0 = 12 Uhr, im
Uhrzeigersinn), Polygone `70–7C`, Text `28–2B`, Stift/Füllmuster `09`/`0A`, Fonts `03 04 0D 2C 2E`,
Kommentare `A0`/`A1`. LogicWorks-eigenheiten:

- Gatter werden erst mit **weißem Stiftmuster** (`09 00…00`) per `61 paintArc` ausgefüllt, dann umrandet.
- Pixelmodell von QuickDraw (Stift 1×1): Eine Linie färbt die Pixel rechts unter ihren Punkten, auch das Endpixel;
  ein Rahmen (Rechteck, Oval, Bogen) bleibt innerhalb seines Rechtecks. Im SVG: Linien mit eckigen Enden, Mittellinie
  eines Rahmens rechts und unten ein Pixel (14) kürzer. Sonst endet der Bogen des UND eine Stufe unter der Grundlinie.
  **[Test]**
- Pin- und Titeltexte von Unterschaltungs-Symbolen stehen in Langkommentaren `A1 0F9B`: `"LOGK"`, v, h,
  Ausrichtung (0/1 links, 2 Mitte, 3 rechts), Flags, Länge, Text. `0F9C–0F9F` tragen Font und Farben.
- Das Längenwort von `2C` (Fontname) ist manchmal falsch (Hex Keyboard: 10 für „Arial“, also 8 Byte);
  verlässlich ist das Pascal-Längenbyte nach der 2-Byte-Font-ID. **[Test]**

`Pict.toSvg` setzt das in SVG-Elemente um (alle Symbole im Korpus, `SymbolTest`).

## 4. Schaltung `(E …)`

```
(E (G4400) (}Zähler) (v ..) (1 Ansicht)? (2 Druckdaten)? (K1 Blatt)?
   (<Bauteil …)…  (B Netz …)…  (C Bus …)…)
```

`(}hex)` ist der Zähler für Objekt-IDs `(z..)`; bei jedem neuen Objekt erhöhen. **[geprüft]**

### 4.1 Bauteil `(< …)`

```
(<ID (G2)? (W x y) (I Lage)? (X g i) (z uid)
    (\x83(\x844F)(G5002)(gA "Zeitstempel))?
    (\x83(G151106)(\x821(^(\x91..)(W lx ly)))(g "Name))?
    (E Instanzkopie)?)
```

Beispiel: `(<3(G2)(W-64A -302)(X3E 1)(z12)(\x83(G151106)(\x821(^(\x915)(W-658 -2B5)))(g1 "a))` =
Bauteil 3, Typ `3E 1` (Port In), Name „a" mit Beschriftung bei (−658, −2B5).

- **ID** ist hexadezimal. In einer Unterschaltung müssen die IDs lückenlos 1…N sein, sonst lehnt LogicWorks die
  Datei mit Code 3217 ab. **[geprüft]**
- **Lage** `I` (hex) = Spiegelbit 8 (oben↔unten, zuerst angewendet) + Drehung: 0 = 90° gegen den Uhrzeigersinn
  (Bildschirm, y nach unten), 1 = 90° im Uhrzeigersinn, 2 = 180°, 3 oder fehlt = keine. Also `A` = links↔rechts
  gespiegelt, `B` = oben↔unten. Danach wird die Box [0, ⌈picBreite⌉₇₀] × [0, ⌈picHöhe⌉₇₀] (PICT-Rahmen ×14,
  auf das 70er-Raster aufgerundet) so verschoben, dass ihre linke obere Ecke auf `W` liegt. Beispiel Port Out
  (Bild 224×154 → Box 280×210) mit `IA` bei W (2660, −1330): Pin (210, 70) → (2660+280−210, −1330+70).
  Geprüft an jedem Stummel des Korpus (`SymbolTest`, Codes 0 1 2 8 9 A B) **[Test]**; `Cct.placement` liefert
  die Matrix. Ältere Fassungen von lw-build spiegelten Teile mit nur einem Pin um 210 falsch; solche Dateien findet `check`.
- **Name**: Attribut mit `G151106` (sichtbar) bzw. `G141106` (versteckt). `(W lx ly)` ist der Anker der Beschriftung
  in Blattkoordinaten, `\x91` die Ausrichtung: Bit 0 = senkrecht mittig, 2 = linksbündig, 4 = rechtsbündig, beide =
  zentriert. LogicWorks speichert Port In mit `5` links vom Symbol, Port Out (`IA`) mit `3` rechts davon.
  **[geprüft]** am Bildschirm, `SvgExportTest`
- **Symboltexte** (PICT-Kommentar „LOGK“): Pin-Namen sitzen senkrecht mittig auf `v`, der zentrierte Titel (Ausrichtung 2)
  hängt mit der Oberkante an `v` und ist fett (TxFace `04 01`). **[geprüft]** am Bildschirm (HalbAddierer)
- **Instanzkopie** `E(G20000)` in Instanzen von Unterschaltungen: LogicWorks simuliert eine Instanz nur, wenn sie
  diese Kopie hat. Dateien, die LogicWorks neu gespeichert hat, haben die Innenschaltung manchmal **nur** hier.
  Einträge darin ohne `W` (`(<id (>(Y id pin)(T2)))`) sind Zustandsrecords, keine Bauteile. **[geprüft]**

### 4.2 Netz `(B …)`

```
(B ID (`a Pegel …)? (@ID (? Gruppe)…) (A Zeit Art (Y dev pin))*)
```

- `` ` ``-Record: zweites Feld = gespeicherter Logikpegel (0, 1, sonst unbestimmt/Z). Zeigt Schalterstellungen;
  LogicWorks rechnet beim Öffnen nicht neu. **[geprüft]**
- `A`-Records: anstehende Simulator-Ereignisse. Ein Ereignis für ein gelöschtes Bauteil lässt LogicWorks beim
  Öffnen abstürzen (Location 7309). **[geprüft]**
- Mehrere **Gruppen** `?` = getrennt gezeichnete Teile desselben Netzes; sie gehören elektrisch zusammen.
- **Getrennte `B`-Records mit gleichem Namen sind NICHT verbunden.** **[geprüft]**
- Netze und Busse teilen sich **einen** ID-Raum; Bus-Signallisten verweisen per ID. Nie umnummerieren.

Beispiel (Netz 1 aus `Halbaddierer.cct`):

```
(B1(@1(?(z20)(Z-5D3 -487 E7 -BD)
  (=(G2)-1A4 -3D4 -1A4 -1EA)(=-1A4 -3D4 0 -3D4) …
  (>(Y1 1)(=(G14)0 -3D4 8C -3D4))
  (>(Y4 1)(=(GC)-578 -1EA -4EC -1EA))
  (>(Y2 2)(=(G14)0 -118 8C -118)))))
```

**Gruppe** `(? (G Flags)? (z uid) (Z Rahmen) (\x83(G151106|G141106)(g "Name))? (= Stück)… (> Anschluss)…)`

**Leitungsstück** `(= (G Flags)? x1 y1 x2 y2)`, Punkte aufsteigend sortiert, Länge 0 ist ungültig: LogicWorks
überspringt es beim Öffnen mit der Warnung „unrecognized data items were skipped … Code 3231“. **[geprüft]**

| Flag | Bedeutung |
|---|---|
| 1 / 2 | Abzweigpunkt an Punkt 1 / 2 (jeder Knoten mit ≥ 3 Enden genau einmal markiert) **[geprüft]** |
| 1000 / 2000 | oberes / unteres Ende einer Buslinie (in generierten Dateien; LogicWorks-gezeichnete Busse haben es nicht) |
| 4000 | versteckt |

**Anschluss** `(> (Y Bauteil Pin) (G2000)? (= (G Flags) x1 y1 x2 y2) (T2|T0)? (\x83 … (g "Label))?)`

- Das `=` ist der **gezeichnete Pin-Stummel in absoluten Koordinaten**. Flag 4 ist immer gesetzt;
  **0x10 → der Bauteilkörper liegt am 2. Punkt, 0x08 → am 1. Punkt** (`G14` / `GC`). Im Beispiel: Bauteil 1 bei
  (8C, −460) + INA (0, 8C) = (8C, −3D4) = 2. Punkt, Stummel läuft 8C nach links. **[geprüft, Test: SvgExportTest]**
- `T2` = treibender Pin (Ausgang, Bus-Pin), `T0` = Ground/+5V.
- Label-Attribut (ID 3) = Signalname an einem Breakout.

### 4.3 Bus `(C …)`

```
(C (@ID (? (G3)(\x893)(z..)(Z..) (= Stück)… (> Anschluss an Breakout-Pin 1, T2)…)) (D NetzID…))
```

Ein Bus ist nur Zeichnung: Die Signale verbinden sich über die Netze, deren IDs in `D` stehen. Die `D`-Liste
muss genau zu den Breakouts passen, sonst „Serious error … code 3027". **[geprüft]**

## 5. Bibliothek `.clf`

```
(F1 (y<8hex Offset des Index>)
  (\x8E(\x8F Name auf 32 aufgefüllt)(\x8BLÄNGE"Bytes))…   Teil-Block (Unterschaltung = ganze Datei, PROM = e-Daten)
  (8(\x8F Name)(l..)(m0)(w Gruppe)?(c PICT)(\x9B..) Attribute (9 Pins (\x88 x y Art Richtung (h Name)(\x95 Länge)?)))…
  (t (u(g "Name)(x<Offset Symbol>)(~<8hex Offset Block>))…))
```

Bibliothekstyp → `.cct`-Typ: `\x8F` wird `j`, `(w g)` wird `(U g i)`, Rahmenpaare a b c d → b a d c, der kompakte
Pin `(\x88 x y Art Richtung …)` wird zum `7`-Record. `\x8D`/`\x8C` sind ältere Fassungen ohne Indexeintrag.
Dieses Werkzeug liest `.clf` nur auf Syntaxebene (`Node`), das Objektmodell gilt für `.cct`.

## 6. Abbildung im Objektmodell (`lwcct.Cct`)

| Record | Java | Hinweis |
|---|---|---|
| ganze Datei | `Cct` (`root` = `Node`) | `Cct.read`, `write`, `toBytes` |
| `(8 …)` direkt unter `F` | `Cct.Type(key, name, pins, node)` | `types()` nach Schlüssel `"g i"` |
| `(7 …)` | `Cct.Pin(number, name, x, y, code, dir, len, inverted)` | `isOutput()` = Art 1 2 3 7 8 9 |
| `(E …)` | `Cct.Circuit(devices, nets, buses, node)` | `top()`, `circuitOf(type)` (Typ, sonst Instanzkopie) |
| `(< …)` mit `W` | `Cct.Device(id, typeKey, x, y, orientation, name, node)` | `nameNode()` zum Umbenennen |
| `(B …)` | `Cct.Net(id, name, level, wires, pins, node)` | |
| `(C …)` | `Cct.Bus(id, name, wires, netIds, pins, node)` | |
| `(= …)` | `Cct.Segment(x1, y1, x2, y2, flags)` | |
| `(> …)` | `Cct.Attach(device, pin, label, stub)` | |

Das Modell ist eine Sicht. Änderungen gehen über die Knoten (`Node.setStr`, Kinder/Atome), danach schreibt
`Cct.write` alles Unberührte bytegleich zurück.

## 7. Bekannte Lücken

- Lage-Codes `3` und `9` sind im Korpus nicht (bzw. nur an Teilen mit Pins auf einer Linie) belegt; ihre
  Bedeutung folgt aus dem Schema Spiegelbit + Drehung **[Annahme]**.
- Records `3`, `v`, `1`, `2`, `K1`, `^` (Ansicht, Druck, Blatt) sind nur teilweise verstanden und werden nur durchgereicht.
- PICT: Clip-Regionen werden ignoriert, Muster nur als weiß/schwarz gedeutet, Bitmaps (`90`/`98`) nicht
  unterstützt – ein solches Symbol wird ein Kasten.
