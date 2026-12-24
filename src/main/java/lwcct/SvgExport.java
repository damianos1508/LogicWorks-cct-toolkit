package lwcct;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Overview drawing of one circuit level as SVG, in file coordinates (y down, like LogicWorks).
 * Wires, bus lines and pin stubs are drawn exactly as stored; parts with their library symbol (PICT, see
 * {@link Pict}) placed by {@link Cct#placement}. A part without a usable picture becomes a box around the
 * inner ends of its pins, labelled with its name and type.
 */
public final class SvgExport {
    private static final int PAGE_MARGIN = 400;
    private static final int BOX_MARGIN = 70;
    private static final int LABEL_GAP = 40, SIGNAL_GAP = 20, LABEL_HEIGHT = 200;

    private final Cct cct;
    private final Cct.Circuit circuit;
    private final Extent page = new Extent();
    private final Map<String, List<Cct.Point>> pinsOfDevice = new HashMap<>();   // device id -> body ends of its stubs
    private final StringBuilder wires = new StringBuilder(), buses = new StringBuilder(), pins = new StringBuilder(),
            dots = new StringBuilder(), boxes = new StringBuilder(), symbols = new StringBuilder(), labels = new StringBuilder();

    private SvgExport(Cct cct, Cct.Circuit circuit) {
        this.cct = cct;
        this.circuit = circuit;
    }

    public static String toSvg(Cct cct, Cct.Circuit circuit) {
        SvgExport export = new SvgExport(cct, circuit);
        export.draw();
        return export.document();
    }

    private void draw() {
        for (Cct.Net net : circuit.nets()) {
            net.wires().forEach(s -> wire(wires, s));
            net.pins().forEach(this::stub);
        }
        for (Cct.Bus bus : circuit.buses()) {
            bus.wires().forEach(s -> wire(buses, s));
            bus.pins().forEach(this::stub);
        }
        circuit.devices().forEach(this::device);
    }

    private String document() {
        Extent view = page.isEmpty() ? new Extent(0, 0, 1, 1) : page.grown(PAGE_MARGIN);
        return String.format("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"%d %d %d %d\" style=\"background:#fff\">\n",
                        view.x0, view.y0, view.width(), view.height())
                + group("wires", "stroke=\"#c00\" stroke-width=\"14\"", wires)
                + group("buses", "stroke=\"#06c\" stroke-width=\"56\"", buses)
                + group("pins", "stroke=\"#000\" stroke-width=\"12\"", pins)
                + group("symbols", "stroke=\"#000\" stroke-width=\"14\" fill=\"none\" font-family=\"Arial\"", symbols)
                + group("devices", "stroke=\"#000\" stroke-width=\"16\" fill=\"#f4f4f4\"", boxes)
                + group("dots", "fill=\"#c00\"", dots)
                + group("labels", "font-family=\"Arial\" font-size=\"126\" fill=\"#d0d\"", labels)
                + "</svg>\n";
    }

    private static String group(String cssClass, String style, StringBuilder content) {
        return "<g class=\"" + cssClass + "\" " + style + ">\n" + content + "</g>\n";
    }

    // ------------------------------------------------------------------ lines

    private void wire(StringBuilder target, Cct.Segment s) {
        line(target, s);
        for (Cct.Point p : s.dots()) dots.append(String.format("<circle cx=\"%d\" cy=\"%d\" r=\"30\"/>\n", p.x(), p.y()));
    }

    private void line(StringBuilder target, Cct.Segment s) {
        target.append(String.format("<line x1=\"%d\" y1=\"%d\" x2=\"%d\" y2=\"%d\"/>\n", s.x1(), s.y1(), s.x2(), s.y2()));
        page.add(s.x1(), s.y1());
        page.add(s.x2(), s.y2());
    }

    /** Pin stub; its body end feeds the part box, a breakout's signal name goes at the tip. */
    private void stub(Cct.Attach attach) {
        Cct.Segment s = attach.stub();
        if (s == null) return;
        line(pins, s);
        pinsOfDevice.computeIfAbsent(attach.device(), id -> new ArrayList<>()).add(s.bodyEnd());
        if (attach.label() != null) label("signal", s.tip().x(), s.tip().y() - SIGNAL_GAP, attach.label());
    }

    // ------------------------------------------------------------------ parts

    private void device(Cct.Device device) {
        Cct.Type type = cct.typeOf(device);
        if (type != null && type.isBreakout()) return;   // just bus + stubs
        String symbol = type == null ? null : Pict.toSvg(type);
        if (symbol != null) symbol(device, type, symbol);
        else box(device, type);
    }

    private void symbol(Cct.Device device, Cct.Type type, String symbol) {
        Cct.Placement p = cct.placement(device);
        int[] frame = Pict.frame(type);
        Extent placed = new Extent();
        placed.add(p.apply(frame[0], frame[1]));
        placed.add(p.apply(frame[2], frame[3]));
        page.add(placed);
        symbols.append(String.format("<g transform=\"matrix(%d %d %d %d %d %d)\">%s</g>\n",
                p.a(), p.b(), p.c(), p.d(), p.e(), p.f(), symbol));
        if (device.name() != null) deviceName(device, placed);
    }

    private void box(Cct.Device device, Cct.Type type) {
        Extent body = new Extent();
        pinsOfDevice.getOrDefault(device.id(), List.of()).forEach(body::add);
        if (body.isEmpty() && type != null)   // shortcut: unconnected parts are placed unrotated, fine for an overview
            type.pins().forEach(p -> body.add(device.x() + p.x(), device.y() + p.y()));
        if (body.isEmpty()) body.add(device.x(), device.y());
        Extent box = body.grown(BOX_MARGIN);
        page.add(box.x0, box.y0 - LABEL_HEIGHT);
        page.add(box.x1, box.y1);
        boxes.append(String.format("<rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\"/>\n",
                box.x0, box.y0, box.width(), box.height()));
        String typeName = type == null ? "?" + device.typeKey() : type.name();
        if (device.name() == null) {
            label("name", box.x0, box.y0 - LABEL_GAP, typeName);
        } else {
            deviceName(device, box);
            label("type", (box.x0 + box.x1) / 2, (box.y0 + box.y1) / 2, typeName);
        }
    }

    /** Device name where LogicWorks draws it, or above the part if the file stores no position. */
    private void deviceName(Cct.Device device, Extent part) {
        Cct.NameSpot spot = device.nameSpot();
        if (spot == null) {
            label("name", part.x0, part.y0 - LABEL_GAP, device.name());
            return;
        }
        String anchor = switch (spot.justification() & 6) {
            case 6 -> " text-anchor=\"middle\"";
            case 4 -> " text-anchor=\"end\"";
            default -> "";
        };
        String baseline = (spot.justification() & 1) != 0 ? " dominant-baseline=\"central\"" : "";
        text("name", spot.at().x(), spot.at().y(), anchor + baseline, device.name());
    }

    private void label(String cssClass, int x, int y, String text) {
        text(cssClass, x, y, cssClass.equals("type") ? " text-anchor=\"middle\" fill=\"#555\"" : "", text);
    }

    private void text(String cssClass, int x, int y, String attributes, String text) {
        labels.append(String.format("<text class=\"%s\" x=\"%d\" y=\"%d\"%s>%s</text>\n",
                cssClass, x, y, attributes, escape(text)));
    }

    /** XML text; control characters, which XML 1.0 forbids, become spaces. */
    static String escape(String s) {
        return s.replaceAll("[\\x00-\\x1F]", " ")
                .replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;");
    }

    /** Smallest rectangle around the points added so far. */
    private static final class Extent {
        private int x0 = Integer.MAX_VALUE, y0 = Integer.MAX_VALUE, x1 = Integer.MIN_VALUE, y1 = Integer.MIN_VALUE;

        Extent() {}

        Extent(int x0, int y0, int x1, int y1) {
            add(x0, y0);
            add(x1, y1);
        }

        void add(int x, int y) {
            x0 = Math.min(x0, x);
            y0 = Math.min(y0, y);
            x1 = Math.max(x1, x);
            y1 = Math.max(y1, y);
        }

        void add(Cct.Point p) {
            add(p.x(), p.y());
        }

        void add(Extent other) {
            add(other.x0, other.y0);
            add(other.x1, other.y1);
        }

        Extent grown(int margin) {
            return new Extent(x0 - margin, y0 - margin, x1 + margin, y1 + margin);
        }

        int width() {
            return x1 - x0;
        }

        int height() {
            return y1 - y0;
        }

        boolean isEmpty() {
            return x0 > x1;
        }
    }
}
