package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;
import java.util.regex.Pattern;
import javax.xml.parsers.DocumentBuilderFactory;
import org.junit.jupiter.api.Test;
import org.w3c.dom.Document;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

class SvgExportTest {
    private static final Pattern PATH_POINT =
            Pattern.compile("(?:M|A-?\\d+ -?\\d+ 0 \\d \\d )(-?\\d+) (-?\\d+)");

    static Document xml(String svg) throws Exception {
        return DocumentBuilderFactory.newInstance().newDocumentBuilder()
                .parse(new ByteArrayInputStream(svg.getBytes(StandardCharsets.UTF_8)));
    }

    static NodeList group(Document d, String cls) {
        NodeList gs = d.getElementsByTagName("g");
        for (int i = 0; i < gs.getLength(); i++) {
            Element g = (Element) gs.item(i);
            if (g.getAttribute("class").equals(cls)) return g.getChildNodes();
        }
        throw new AssertionError("keine Gruppe " + cls);
    }

    static int count(NodeList l, String tag) {
        int n = 0;
        for (int i = 0; i < l.getLength(); i++) if (l.item(i).getNodeName().equals(tag)) n++;
        return n;
    }

    @Test
    void oneLinePerWireAndStub() throws Exception {
        Cct c = Fixtures.load("TFF3BitZaehler.cct");
        Document d = xml(SvgExport.toSvg(c, c.top()));
        assertEquals("svg", d.getDocumentElement().getNodeName());
        long wires = c.top().nets().stream().mapToLong(n -> n.wires().size()).sum();
        long busWires = c.top().buses().stream().mapToLong(b -> b.wires().size()).sum();
        long stubs = c.top().nets().stream().flatMap(n -> n.pins().stream()).filter(p -> p.stub() != null).count()
                + c.top().buses().stream().flatMap(b -> b.pins().stream()).filter(p -> p.stub() != null).count();
        assertEquals(wires, count(group(d, "wires"), "line"));
        assertEquals(busWires, count(group(d, "buses"), "line"));
        assertEquals(stubs, count(group(d, "pins"), "line"));
        assertTrue(count(group(d, "dots"), "circle") > 0);
    }

    @Test
    void symbolOrBoxForPartsButNotForBreakouts() throws Exception {
        Cct c = Fixtures.load("TFF3BitZaehler.cct");
        long breakouts = c.top().devices().stream().filter(dv -> c.typeOf(dv).name().equals("Breakout")).count();
        Document d = xml(SvgExport.toSvg(c, c.top()));
        assertEquals(c.top().devices().size() - breakouts, count(group(d, "devices"), "rect") + count(group(d, "symbols"), "g"));
        assertEquals(0, count(group(d, "devices"), "rect"), "every part here has a library symbol");
    }

    @Test
    void namesAreShownAndEscaped() throws Exception {
        Cct c = Fixtures.load("Halbaddierer.cct");
        c.top().devices().get(2).nameNode().setStr("a<&>");
        String svg = SvgExport.toSvg(Cct.parse(c.toBytes()), Cct.parse(c.toBytes()).top());
        assertTrue(xml(svg).getDocumentElement().getTextContent().contains("a<&>"));
        assertTrue(svg.contains(">carry<"));
    }

    @Test
    void controlCharactersInNamesKeepTheXmlValid() throws Exception {
        Cct c = Fixtures.load("Halbaddierer.cct");
        c.top().devices().get(2).nameNode().setStr("a\1b\u0085c");
        assertTrue(xml(SvgExport.toSvg(c, Cct.parse(c.toBytes()).top())).getDocumentElement().getTextContent().contains("a b"));
    }

    static Element text(Document d, String content) {
        NodeList ts = d.getElementsByTagName("text");
        for (int i = 0; i < ts.getLength(); i++) if (ts.item(i).getTextContent().equals(content)) return (Element) ts.item(i);
        throw new AssertionError("kein Text " + content);
    }

    @Test
    void portNamesSitWhereLogicWorksPutsThem() throws Exception {
        // Halbaddierer.cct: Port In "a" (\x91 5, W -658 -2B5) = rechtsbuendig links vom Port,
        // Port Out "sum" (IA, \x91 3) linksbuendig rechts davon
        Cct c = Fixtures.load("Halbaddierer.cct");
        Document d = xml(SvgExport.toSvg(c, c.top()));
        Element a = text(d, "a"), sum = text(d, "sum");
        assertEquals("-1624", a.getAttribute("x"));
        assertEquals("-693", a.getAttribute("y"));
        assertEquals("end", a.getAttribute("text-anchor"));
        assertEquals("central", a.getAttribute("dominant-baseline"));
        assertNotEquals("end", sum.getAttribute("text-anchor"));
        assertEquals("central", sum.getAttribute("dominant-baseline"));
    }

    @Test
    void symbolTextLikeLogicWorks() throws Exception {
        // Unterschaltungs-Symbol: Pin-Namen mittig auf Pin-Hoehe, Titel fett mit der Oberkante am Rahmen
        Cct c = Fixtures.load("Volladdierer.cct");
        Document d = xml(SvgExport.toSvg(c, c.top()));
        assertEquals("central", text(d, "carry").getAttribute("dominant-baseline"));
        Element title = text(d, "HalbAddierer");
        assertEquals("bold", title.getAttribute("font-weight"));
        assertEquals("text-before-edge", title.getAttribute("dominant-baseline"));
    }

    @Test
    void andOutlineHasNoStep() throws Exception {
        // QuickDraw: Rahmen-Boegen liegen im Rechteck, Linien haengen rechts unter ihren Punkten
        // -> unten buendig wie in LogicWorks
        Cct c = Fixtures.load("Halbaddierer.cct");
        Cct.Type and = c.types().values().stream().filter(t -> t.name().equals("AND-2")).findFirst().orElseThrow();
        String svg = Pict.toSvg(and);
        int lineBottom = Pattern.compile("y[12]=\"(-?\\d+)\"").matcher(svg).results()
                .mapToInt(m -> Integer.parseInt(m.group(1))).max().orElseThrow();
        int arcBottom = PATH_POINT.matcher(svg).results()
                .mapToInt(m -> Integer.parseInt(m.group(2))).max().orElseThrow();
        assertEquals(lineBottom, arcBottom, svg);
        assertTrue(svg.contains("stroke-linecap=\"square\""), "Linien decken ihr Endpixel ab");
    }

    @Test
    void gateTipSitsOnOutputPin() throws Exception {
        // Das PICT liegt mit seinem eigenen Rahmen im Kasten ab W, nicht mit dem Koerperkasten (\x9B):
        // sonst sitzt das Gatter zu hoch
        for (String f : new String[] {"Halbaddierer.cct", "Volladdierer.cct"}) {
            Cct c = Fixtures.load(f);
            for (Cct.Type t : c.types().values()) {
                if (!t.name().matches("(AND|XOR|OR)-2")) continue;
                Cct.Pin out = t.pins().stream().filter(p -> p.name().equals("OUT")).findFirst().orElseThrow();
                int[] tip = PATH_POINT.matcher(Pict.toSvg(t)).results()
                        .map(m -> new int[] {Integer.parseInt(m.group(1)), Integer.parseInt(m.group(2))})
                        .max(java.util.Comparator.comparingInt(p -> p[0])).orElseThrow();
                assertTrue(Math.abs(tip[1] - out.y()) <= 14, t.name() + ": Spitze y=" + tip[1] + ", Pin OUT y=" + out.y());
            }
        }
    }

    @Test
    void viewBoxCoversDrawing() throws Exception {
        Cct c = Fixtures.load("Halbaddierer.cct");
        String[] vb = xml(SvgExport.toSvg(c, c.top())).getDocumentElement().getAttribute("viewBox").split(" ");
        int x0 = Integer.parseInt(vb[0]), y0 = Integer.parseInt(vb[1]);
        int x1 = x0 + Integer.parseInt(vb[2]), y1 = y0 + Integer.parseInt(vb[3]);
        for (Cct.Net n : c.top().nets())
            for (Cct.Segment s : n.wires())
                assertTrue(s.x1() > x0 && s.x2() < x1 && s.y1() > y0 && s.y2() < y1, s.toString());
    }
}
