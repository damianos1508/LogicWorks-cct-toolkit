package lwcct;

/**
 * Part symbol of a type: the QuickDraw version-1 PICT in {@code (c(r ..))}, drawn as SVG elements in type
 * coordinates (1 PICT pixel = 14 units, origin = top left of the type's frame {@code (\x9B ..)}, where the pin
 * points are measured from). See docs/FORMAT.md, sections 3.4 and 4.1.
 */
final class Pict {
    static final int SCALE = 14;

    private final String s;
    private final int ox, oy;
    private int pos, penH, penV, fontSize = 9;
    private boolean fillWhite = true, penWhite, bold;   // pattern all zero = white: LogicWorks paints white with it
    private int[] lastRect, lastPoly;
    private int ovW, ovH;
    private final StringBuilder out = new StringBuilder();

    private Pict(String s, int ox, int oy) {
        this.s = s;
        this.ox = ox;
        this.oy = oy;
    }

    private static String blob(Cct.Type t) {
        Node c = t.node() == null ? null : t.node().kid('c');
        return c == null || c.kid('r') == null ? null : c.kid('r').str();
    }

    /** picFrame in type coordinates {left, top, right, bottom}, or null without a picture. */
    static int[] frame(Cct.Type t) {
        String b = blob(t);
        if (b == null || b.length() < 10) return null;
        int[] o = origin(t, b);
        return new int[] {u16(b, 4) * SCALE - o[0], u16(b, 2) * SCALE - o[1], u16(b, 8) * SCALE - o[0], u16(b, 6) * SCALE - o[1]};
    }

    /**
     * Type origin: the picture's own frame, which LogicWorks puts at the top left of the part box. The type's (\x9B)
     * record is only the gate body (without blank rows and pin lines): taking it put AND/OR/XOR 42..56 units too high.
     */
    private static int[] origin(Cct.Type t, String b) {
        return new int[] {u16(b, 4) * SCALE, u16(b, 2) * SCALE};
    }

    /** SVG elements of the symbol, or null if the type has no picture or it uses an opcode not handled here. */
    static String toSvg(Cct.Type t) {
        String b = blob(t);
        if (b == null || b.length() < 12) return null;
        int[] o = origin(t, b);
        Pict p = new Pict(b, o[0], o[1]);
        return p.run() ? p.out.toString() : null;
    }

    private static int u16(String b, int i) {
        return b.charAt(i) << 8 | b.charAt(i + 1);
    }

    private int u8() {
        return s.charAt(pos++);
    }

    private int s8() {
        return (byte) s.charAt(pos++);
    }

    private int u16() {
        int v = u16(s, pos);
        pos += 2;
        return v;
    }

    private int s16() {
        return (short) u16();
    }

    private int x(int h) {
        return h * SCALE - ox;
    }

    private int y(int v) {
        return v * SCALE - oy;
    }

    /** QuickDraw rect top, left, bottom, right -> {x0, y0, x1, y1}. */
    private int[] rect() {
        int top = s16(), left = s16(), bottom = s16(), right = s16();
        return new int[] {x(left), y(top), x(right), y(bottom)};
    }

    private boolean run() {
        pos = 10;   // size word, picFrame
        if (u8() != 0x11 || u8() != 0x01) return false;   // version 1 only
        while (pos < s.length()) {
            int op = u8();
            if (op == 0xFF) return true;
            if (!op(op)) return false;
        }
        return false;   // no end opcode
    }

    private boolean op(int op) {
        switch (op) {
            case 0x00 -> { }
            case 0x01, 0x70, 0x71, 0x72, 0x73, 0x74, 0x80, 0x81, 0x82, 0x83, 0x84 -> {   // region or polygon
                int start = pos, size = u16();
                if (op >= 0x70 && op <= 0x74) {
                    pos += 8;
                    int n = (size - 10) / 4;
                    lastPoly = new int[2 * n];
                    for (int i = 0; i < n; i++) {
                        int v = s16(), h = s16();
                        lastPoly[2 * i] = x(h);
                        lastPoly[2 * i + 1] = y(v);
                    }
                    poly(op & 7);
                }
                pos = start + size;
            }
            case 0x02, 0x10 -> pos += 8;
            case 0x09 -> penWhite = white();
            case 0x0A -> fillWhite = white();
            case 0x03, 0x05, 0x08, 0x15, 0x16 -> pos += 2;
            case 0x04 -> bold = (u8() & 1) != 0;   // TxFace, bit 0 = bold (title of subcircuit symbols)
            case 0x06, 0x07, 0x0C, 0x0E, 0x0F -> pos += 4;
            case 0x0B -> {
                ovH = s16() * SCALE;
                ovW = s16() * SCALE;
            }
            case 0x0D -> fontSize = u16();
            case 0x11 -> pos += 1;
            case 0x20 -> {
                int v = s16(), h = s16();
                penV = s16();
                penH = s16();
                line(h, v, penH, penV);
            }
            case 0x21 -> {
                int v = s16(), h = s16();
                line(penH, penV, h, v);
                penH = h;
                penV = v;
            }
            case 0x22 -> {
                int v = s16(), h = s16(), dh = s8(), dv = s8();
                line(h, v, penH = h + dh, penV = v + dv);
            }
            case 0x23 -> {
                int dh = s8(), dv = s8();
                line(penH, penV, penH += dh, penV += dv);
            }
            case 0x28 -> {
                penV = s16();
                penH = s16();
                text(x(penH), y(penV), "start", str(u8()));
            }
            case 0x29 -> {
                penH += u8();
                text(x(penH), y(penV), "start", str(u8()));
            }
            case 0x2A -> {
                penV += u8();
                text(x(penH), y(penV), "start", str(u8()));
            }
            case 0x2B -> {
                penH += u8();
                penV += u8();
                text(x(penH), y(penV), "start", str(u8()));
            }
            case 0x2C -> {   // font id + Pascal string; the length word is sometimes wrong (Hex Keyboard: 10 for "Arial")
                pos += 4;
                int n = u8();
                pos += n;
            }
            case 0x2E -> {
                int n = u16();   // not "pos += u16()": that would add to the old pos
                pos += n;
            }
            case 0x30, 0x31, 0x32, 0x33, 0x34, 0x40, 0x41, 0x42, 0x43, 0x44, 0x50, 0x51, 0x52, 0x53, 0x54 -> {
                lastRect = rect();
                shape(op);
            }
            case 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x48, 0x49, 0x4A, 0x4B, 0x4C, 0x58, 0x59, 0x5A, 0x5B, 0x5C -> {
                if (lastRect == null) return false;
                shape(op);
            }
            case 0x60, 0x61, 0x62, 0x63, 0x64 -> {
                lastRect = rect();
                arc(op & 7, s16(), s16());
            }
            case 0x68, 0x69, 0x6A, 0x6B, 0x6C -> {
                if (lastRect == null) return false;
                arc(op & 7, s16(), s16());
            }
            case 0x78, 0x79, 0x7A, 0x7B, 0x7C -> {
                if (lastPoly == null) return false;
                poly(op & 7);
            }
            case 0xA0 -> pos += 2;
            case 0xA1 -> {
                int kind = u16(), size = u16(), start = pos;
                if (kind == 0x0F9B && size >= 14 && s.startsWith("LOGK", pos)) label();
                pos = start + size;
            }
            default -> {
                return false;
            }
        }
        return pos <= s.length();
    }

    /** LogicWorks text in a long comment: "LOGK", v, h, alignment (1 left, 2 centre, 3 right), flags, length, text. */
    private void label() {
        pos += 4;
        int v = s16(), h = s16(), align = u16();
        pos += 2;
        String text = str(u16());
        // LogicWorks centres pin names on v; the centred title hangs below v (checked on screen, HalbAddierer symbol)
        text(x(h), y(v), align == 3 ? "end" : align == 2 ? "middle" : "start", align == 2 ? "text-before-edge" : "central", text);
    }

    private String str(int n) {
        String t = s.substring(pos, Math.min(s.length(), pos + n));
        pos += n;
        return t;
    }

    /** verb: 0 frame, 1 paint, 2 erase, 3 invert, 4 fill. */
    private boolean white() {
        boolean zero = true;
        for (int i = 0; i < 8; i++) zero &= u8() == 0;
        return zero;
    }

    private String style(int verb) {
        return switch (verb) {
            case 0 -> penWhite ? " fill=\"none\" stroke=\"#fff\"" : " fill=\"none\"";
            case 1 -> penWhite ? " fill=\"#fff\" stroke=\"none\"" : " fill=\"#000\" stroke=\"none\"";
            case 2 -> " fill=\"#fff\" stroke=\"none\"";
            case 4 -> fillWhite ? " fill=\"#fff\" stroke=\"none\"" : " fill=\"#000\" stroke=\"none\"";
            default -> null;   // invert: no equivalent on paper
        };
    }

    private void line(int h1, int v1, int h2, int v2) {
        // square caps: a QuickDraw line covers its end pixels too
        out.append(String.format("<line x1=\"%d\" y1=\"%d\" x2=\"%d\" y2=\"%d\" stroke-linecap=\"square\"%s/>", x(h1), y(v1), x(h2), y(v2),
                penWhite ? " stroke=\"#fff\"" : ""));
    }

    private void shape(int op) {
        String st = style(op & 7);
        if (st == null) return;
        int[] r = framed(op & 7);
        int w = r[2] - r[0], h = r[3] - r[1];
        if ((op & 0xF0) == 0x50)
            out.append(String.format("<ellipse cx=\"%d\" cy=\"%d\" rx=\"%d\" ry=\"%d\"%s/>", r[0] + w / 2, r[1] + h / 2, w / 2, h / 2, st));
        else
            out.append(String.format("<rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\"%s%s/>", r[0], r[1], w, h,
                    (op & 0xF0) == 0x40 ? String.format(" rx=\"%d\" ry=\"%d\"", ovW / 2, ovH / 2) : "", st));
    }

    /** QuickDraw arc: angle 0 = 12 o'clock, positive = clockwise. Frame = open arc, the others = pie wedge. */
    private void arc(int verb, int start, int extent) {
        String st = style(verb);
        if (st == null) return;
        int[] r = framed(verb);
        double cx = (r[0] + r[2]) / 2.0, cy = (r[1] + r[3]) / 2.0, rx = (r[2] - r[0]) / 2.0, ry = (r[3] - r[1]) / 2.0;
        double a0 = Math.toRadians(start), a1 = Math.toRadians(start + extent);
        String p0 = pt(cx + rx * Math.sin(a0), cy - ry * Math.cos(a0)), p1 = pt(cx + rx * Math.sin(a1), cy - ry * Math.cos(a1));
        String a = "A" + pt(rx, ry) + " 0 " + (Math.abs(extent) > 180 ? 1 : 0) + " " + (extent > 0 ? 1 : 0) + " " + p1;
        out.append("<path d=\"").append(verb == 0 ? "M" + p0 + " " + a : "M" + pt(cx, cy) + " L" + p0 + " " + a + " Z")
                .append('"').append(st).append("/>");
    }

    /**
     * A QuickDraw frame stays inside its rectangle while a line hangs right and down of its points; relative to the
     * lines the frame's centre line is therefore one pen pixel shorter to the right and bottom.
     */
    private int[] framed(int verb) {
        int[] r = lastRect;
        return verb == 0 ? new int[] {r[0], r[1], r[2] - SCALE, r[3] - SCALE} : r;
    }

    private static String pt(double x, double y) {
        return Math.round(x) + " " + Math.round(y);
    }

    private void poly(int verb) {
        String st = style(verb);
        if (st == null) return;
        StringBuilder pts = new StringBuilder();
        for (int i = 0; i < lastPoly.length; i += 2) pts.append(i == 0 ? "" : " ").append(lastPoly[i]).append(',').append(lastPoly[i + 1]);
        out.append(verb == 0 ? "<polyline" : "<polygon").append(" points=\"").append(pts).append('"').append(st).append("/>");
    }

    private void text(int x, int y, String anchor, String t) {
        text(x, y, anchor, null, t);
    }

    private void text(int x, int y, String anchor, String baseline, String t) {
        out.append(String.format("<text x=\"%d\" y=\"%d\" font-size=\"%d\" fill=\"#000\" stroke=\"none\"%s%s%s>%s</text>", x, y, fontSize * SCALE,
                anchor.equals("start") ? "" : " text-anchor=\"" + anchor + "\"",
                baseline == null ? "" : " dominant-baseline=\"" + baseline + "\"", bold ? " font-weight=\"bold\"" : "", SvgExport.escape(t)));
    }
}
