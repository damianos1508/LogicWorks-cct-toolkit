package lwcct;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Overview drawing of one circuit level as SVG, in file coordinates (y down, like LogicWorks).
 * Wires, bus lines and pin stubs are drawn exactly as stored; parts with their library symbol (PICT, see
 * {@link Pict}) placed by {@link Cct#placement}. A part without a usable picture becomes a box around the
 * inner ends of its pins, labelled with its name and type.
 */
public final class SvgExport {
    private SvgExport() {}

    public static String toSvg(Cct cct, Cct.Circuit c) {
        Extent ext = new Extent();
        StringBuilder wires = new StringBuilder(), buses = new StringBuilder(), pins = new StringBuilder(),
                dots = new StringBuilder(), boxes = new StringBuilder(), symbols = new StringBuilder(), labels = new StringBuilder();
        Map<String, List<int[]>> bodies = new LinkedHashMap<>();

        for (Cct.Net n : c.nets()) {
            for (Cct.Segment s : n.wires()) {
                line(wires, s, ext);
                dot(dots, s);
            }
            n.pins().forEach(a -> stub(a, pins, labels, bodies, ext));
        }
        for (Cct.Bus b : c.buses()) {
            for (Cct.Segment s : b.wires()) {
                line(buses, s, ext);
                dot(dots, s);
            }
            b.pins().forEach(a -> stub(a, pins, labels, bodies, ext));
        }
        for (Cct.Device d : c.devices()) {
            Cct.Type t = cct.typeOf(d);
            if (t != null && t.pins().stream().anyMatch(p -> p.code() == 7)) continue;   // breakout: just bus + stubs
            String symbol = t == null ? null : Pict.toSvg(t);
            if (symbol != null) {
                int[] m = cct.placement(d), f = Pict.frame(t);
                int x0 = Integer.MAX_VALUE, y0 = Integer.MAX_VALUE;
                for (int[] p : new int[][] {{f[0], f[1]}, {f[2], f[1]}, {f[0], f[3]}, {f[2], f[3]}}) {
                    int x = m[0] * p[0] + m[2] * p[1] + m[4], y = m[1] * p[0] + m[3] * p[1] + m[5];
                    ext.add(x, y);
                    x0 = Math.min(x0, x);
                    y0 = Math.min(y0, y);
                }
                symbols.append(String.format("<g transform=\"matrix(%d %d %d %d %d %d)\">%s</g>%n", m[0], m[1], m[2], m[3], m[4], m[5], symbol));
                if (d.name() != null && !storedName(labels, d)) text(labels, x0, y0 - 40, d.name(), "name");
                continue;
            }
            List<int[]> pts = bodies.getOrDefault(d.id(), new ArrayList<>());
            if (pts.isEmpty() && t != null)   // shortcut: unconnected parts are placed unrotated, fine for an overview
                t.pins().forEach(p -> pts.add(new int[] {d.x() + p.x(), d.y() + p.y()}));
            if (pts.isEmpty()) pts.add(new int[] {d.x(), d.y()});
            int x0 = Integer.MAX_VALUE, y0 = Integer.MAX_VALUE, x1 = Integer.MIN_VALUE, y1 = Integer.MIN_VALUE;
            for (int[] p : pts) {
                x0 = Math.min(x0, p[0]); y0 = Math.min(y0, p[1]);
                x1 = Math.max(x1, p[0]); y1 = Math.max(y1, p[1]);
            }
            x0 -= 70; y0 -= 70; x1 += 70; y1 += 70;
            ext.add(x0, y0 - 200);
            ext.add(x1, y1);
            boxes.append(String.format("<rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\"/>%n", x0, y0, x1 - x0, y1 - y0));
            String type = t == null ? "?" + d.typeKey() : t.name();
            if (d.name() == null || !storedName(labels, d)) text(labels, x0, y0 - 40, d.name() != null ? d.name() : type, "name");
            if (d.name() != null) text(labels, (x0 + x1) / 2, (y0 + y1) / 2, type, "type");
        }

        int pad = 400;
        int x = ext.x0 - pad, y = ext.y0 - pad, w = ext.x1 - ext.x0 + 2 * pad, h = ext.y1 - ext.y0 + 2 * pad;
        if (ext.empty()) { x = 0; y = 0; w = 1; h = 1; }
        return String.format("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"%d %d %d %d\" style=\"background:#fff\">%n", x, y, w, h)
                + "<g class=\"wires\" stroke=\"#c00\" stroke-width=\"14\">\n" + wires + "</g>\n"
                + "<g class=\"buses\" stroke=\"#06c\" stroke-width=\"56\">\n" + buses + "</g>\n"
                + "<g class=\"pins\" stroke=\"#000\" stroke-width=\"12\">\n" + pins + "</g>\n"
                + "<g class=\"symbols\" stroke=\"#000\" stroke-width=\"14\" fill=\"none\" font-family=\"Arial\">\n" + symbols + "</g>\n"
                + "<g class=\"devices\" stroke=\"#000\" stroke-width=\"16\" fill=\"#f4f4f4\">\n" + boxes + "</g>\n"
                + "<g class=\"dots\" fill=\"#c00\">\n" + dots + "</g>\n"
                + "<g class=\"labels\" font-family=\"Arial\" font-size=\"126\" fill=\"#d0d\">\n" + labels + "</g>\n"
                + "</svg>\n";
    }

    /** Pin stub; the body end (flag 0x10 = 2nd point, else 1st) feeds the part box, a label goes at the tip. */
    private static void stub(Cct.Attach a, StringBuilder pins, StringBuilder labels, Map<String, List<int[]>> bodies, Extent ext) {
        Cct.Segment s = a.stub();
        if (s == null) return;
        line(pins, s, ext);
        boolean bodyAt2 = (s.flags() & 0x10) != 0;
        bodies.computeIfAbsent(a.device(), k -> new ArrayList<>())
                .add(bodyAt2 ? new int[] {s.x2(), s.y2()} : new int[] {s.x1(), s.y1()});
        if (a.label() != null) text(labels, bodyAt2 ? s.x1() : s.x2(), (bodyAt2 ? s.y1() : s.y2()) - 20, a.label(), "signal");
    }

    /**
     * Device name where LogicWorks draws it: {@code (\x83(G151106)(\x82..(^(\x91 f)(W x y)))(g "Name))}, f bit 0 = centred
     * vertically, 2 = left-aligned, 4 = right-aligned, both = centred. False if the file stores no position.
     */
    private static boolean storedName(StringBuilder labels, Cct.Device d) {
        for (Node a : d.node().kids('\u0083')) {
            Node g = a.kid('G'), m = a.kid('\u0082');
            Node p = m == null ? null : m.kid('^');
            if (g == null || !g.atoms().equals("151106") || p == null || p.kid('W') == null || p.kid('\u0091') == null) continue;
            int[] w = p.kid('W').ints();
            int f = Node.hex(p.kid('\u0091').atoms());
            String anchor = (f & 6) == 6 ? "middle" : (f & 4) != 0 ? "end" : "start";
            labels.append(String.format("<text class=\"name\" x=\"%d\" y=\"%d\"%s%s>%s</text>%n", w[0], w[1],
                    anchor.equals("start") ? "" : " text-anchor=\"" + anchor + "\"",
                    (f & 1) != 0 ? " dominant-baseline=\"central\"" : "", escape(d.name())));
            return true;
        }
        return false;
    }

    private static void line(StringBuilder sb, Cct.Segment s, Extent ext) {
        sb.append(String.format("<line x1=\"%d\" y1=\"%d\" x2=\"%d\" y2=\"%d\"/>%n", s.x1(), s.y1(), s.x2(), s.y2()));
        ext.add(s.x1(), s.y1());
        ext.add(s.x2(), s.y2());
    }

    private static void dot(StringBuilder sb, Cct.Segment s) {
        if ((s.flags() & 1) != 0) sb.append(String.format("<circle cx=\"%d\" cy=\"%d\" r=\"30\"/>%n", s.x1(), s.y1()));
        if ((s.flags() & 2) != 0) sb.append(String.format("<circle cx=\"%d\" cy=\"%d\" r=\"30\"/>%n", s.x2(), s.y2()));
    }

    private static void text(StringBuilder sb, int x, int y, String s, String cls) {
        String anchor = cls.equals("type") ? " text-anchor=\"middle\" fill=\"#555\"" : "";
        sb.append(String.format("<text class=\"%s\" x=\"%d\" y=\"%d\"%s>%s</text>%n", cls, x, y, anchor, escape(s)));
    }

    static String escape(String s) {
        return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;");
    }

    private static final class Extent {
        int x0 = Integer.MAX_VALUE, y0 = Integer.MAX_VALUE, x1 = Integer.MIN_VALUE, y1 = Integer.MIN_VALUE;

        void add(int x, int y) {
            x0 = Math.min(x0, x); y0 = Math.min(y0, y);
            x1 = Math.max(x1, x); y1 = Math.max(y1, y);
        }

        boolean empty() {
            return x0 > x1;
        }
    }
}
