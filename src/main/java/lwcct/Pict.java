package lwcct;

/**
 * Part symbol of a type: the QuickDraw version-1 PICT in {@code (c(r ..))}, drawn as SVG elements in type
 * coordinates (1 PICT pixel = 14 units, origin = top left of the picture frame, where the pin points are
 * measured from). See docs/FORMAT.md, sections 3.4 and 4.1.
 */
final class Pict {
    private static final int SCALE = 14;
    private static final int HEADER_LENGTH = 10;   // size word, picFrame

    // drawing verbs, the low three bits of the shape opcodes
    private static final int FRAME = 0, PAINT = 1, ERASE = 2, FILL = 4;
    // shape families, the high four bits of the shape opcodes
    private static final int RECT = 0x30, ROUND_RECT = 0x40, OVAL = 0x50, ARC = 0x60, POLYGON = 0x70, REGION = 0x80;
    private static final int SAME_SHAPE = 8;       // opcode bit: use the previous rectangle or polygon again

    private static final int LOGICWORKS_COMMENT = 0x0F9B;
    private static final int ALIGN_CENTRE = 2, ALIGN_RIGHT = 3;

    private final String data;
    private final int originX, originY;
    private final StringBuilder out = new StringBuilder();
    private int pos = HEADER_LENGTH;

    private int penH, penV;
    private int fontSize = 9;
    private boolean bold;
    private boolean fillWhite = true, penWhite;   // pattern all zero = white: LogicWorks paints white with it
    private int[] lastRect, lastPolygon;
    private int cornerWidth, cornerHeight;

    /**
     * The origin is the picture's own frame, which LogicWorks puts at the top left of the part box. The type's
     * (\x9B) record is only the gate body (without blank rows and pin lines): taking it put AND/OR/XOR 42..56 units
     * too high.
     */
    private Pict(String data) {
        this.data = data;
        this.originX = u16(data, 4) * SCALE;
        this.originY = u16(data, 2) * SCALE;
    }

    /** picFrame in type coordinates {left, top, right, bottom}, or null without a picture. */
    static int[] frame(Cct.Type type) {
        String data = picture(type);
        if (data == null) return null;
        return new int[] {0, 0, (u16(data, 8) - u16(data, 4)) * SCALE, (u16(data, 6) - u16(data, 2)) * SCALE};
    }

    /** SVG elements of the symbol, or null if the type has no picture or one that cannot be read completely. */
    static String toSvg(Cct.Type type) {
        String data = picture(type);
        if (data == null) return null;
        Pict pict = new Pict(data);
        try {
            return pict.drawAll() ? pict.out.toString() : null;
        } catch (StringIndexOutOfBoundsException e) {   // truncated picture: the caller draws a box instead
            return null;
        }
    }

    private static String picture(Cct.Type type) {
        Node c = type.node() == null ? null : type.node().kid('c');
        Node blob = c == null ? null : c.kid('r');
        return blob == null || blob.str() == null || blob.str().length() < HEADER_LENGTH ? null : blob.str();
    }

    // ------------------------------------------------------------------ reading

    private static int u16(String data, int at) {
        return data.charAt(at) << 8 | data.charAt(at + 1);
    }

    private int u8() {
        return data.charAt(pos++);
    }

    private int s8() {
        return (byte) data.charAt(pos++);
    }

    private int u16() {
        int v = u16(data, pos);
        pos += 2;
        return v;
    }

    private int s16() {
        return (short) u16();
    }

    private String string(int length) {
        String s = data.substring(pos, pos + length);
        pos += length;
        return s;
    }

    /** QuickDraw rect top, left, bottom, right -> {x0, y0, x1, y1}. */
    private int[] rect() {
        int top = s16(), left = s16(), bottom = s16(), right = s16();
        return new int[] {x(left), y(top), x(right), y(bottom)};
    }

    /** Eight bytes; all zero = white. */
    private boolean patternIsWhite() {
        boolean white = true;
        for (int i = 0; i < 8; i++) white &= u8() == 0;
        return white;
    }

    private int x(int h) {
        return h * SCALE - originX;
    }

    private int y(int v) {
        return v * SCALE - originY;
    }

    // ------------------------------------------------------------------ opcodes

    private boolean drawAll() {
        if (u8() != 0x11 || u8() != 0x01) return false;   // version 1 only
        while (pos < data.length()) {
            int opcode = u8();
            if (opcode == 0xFF) return true;
            if (!execute(opcode)) return false;
        }
        return false;   // no end opcode
    }

    /** Draws or skips one opcode; false if it is unknown. */
    private boolean execute(int opcode) {
        if (opcode >= RECT && opcode < REGION) return shape(opcode & 0xF0, (opcode & SAME_SHAPE) != 0, opcode & 7);
        switch (opcode) {
            case 0x00 -> { }                                                // NOP
            case 0x01, 0x80, 0x81, 0x82, 0x83, 0x84 -> pos += u16(data, pos);   // clip or region; the size counts itself
            case 0x02, 0x10 -> pos += 8;                                    // background pattern, text ratio
            case 0x03, 0x05, 0x08, 0x15, 0x16, 0xA0 -> pos += 2;            // font, modes, font fractions, short comment
            case 0x04 -> bold = (u8() & 1) != 0;                            // title of subcircuit symbols
            case 0x06, 0x07, 0x0C, 0x0E, 0x0F -> pos += 4;                  // extra space, pen size, origin, colours
            case 0x09 -> penWhite = patternIsWhite();
            case 0x0A -> fillWhite = patternIsWhite();
            case 0x0B -> {
                cornerHeight = s16() * SCALE;
                cornerWidth = s16() * SCALE;
            }
            case 0x0D -> fontSize = u16();
            case 0x11 -> pos += 1;                                          // version
            case 0x20, 0x21, 0x22, 0x23 -> line(opcode);
            case 0x28, 0x29, 0x2A, 0x2B -> text(opcode);
            case 0x2C -> {   // font id + Pascal string; the length word is sometimes wrong (Hex Keyboard: 10 for "Arial")
                pos += 4;
                string(u8());
            }
            case 0x2E -> string(u16());                                     // glyph state
            case 0xA1 -> longComment();
            default -> {
                return false;
            }
        }
        return pos <= data.length();
    }

    /** 0x20 line, 0x21 line from pen, 0x22 short line, 0x23 short line from pen. */
    private void line(int opcode) {
        if (opcode == 0x20 || opcode == 0x22) {
            penV = s16();
            penH = s16();
        }
        int fromH = penH, fromV = penV;
        if (opcode == 0x20 || opcode == 0x21) {
            penV = s16();
            penH = s16();
        } else {
            penH += s8();
            penV += s8();
        }
        // square caps: a QuickDraw line covers its end pixels too
        out.append(String.format("<line x1=\"%d\" y1=\"%d\" x2=\"%d\" y2=\"%d\" stroke-linecap=\"square\"%s/>",
                x(fromH), y(fromV), x(penH), y(penV), penWhite ? " stroke=\"#fff\"" : ""));
    }

    /** 0x28 text at a point, 0x29 / 0x2A / 0x2B text moved right / down / both from the last one. */
    private void text(int opcode) {
        if (opcode == 0x28) {
            penV = s16();
            penH = s16();
        }
        if (opcode == 0x29 || opcode == 0x2B) penH += u8();
        if (opcode == 0x2A || opcode == 0x2B) penV += u8();
        appendText(x(penH), y(penV), "", string(u8()));
    }

    private void longComment() {
        int kind = u16(), size = u16(), start = pos;
        if (kind == LOGICWORKS_COMMENT && size >= 14 && data.startsWith("LOGK", pos)) label();
        pos = start + size;
    }

    /** LogicWorks text in a long comment: "LOGK", v, h, alignment (1 left, 2 centre, 3 right), flags, length, text. */
    private void label() {
        pos += 4;
        int v = s16(), h = s16(), align = u16();
        pos += 2;
        String anchor = switch (align) {
            case ALIGN_RIGHT -> " text-anchor=\"end\"";
            case ALIGN_CENTRE -> " text-anchor=\"middle\"";
            default -> "";
        };
        // LogicWorks centres pin names on v; the centred title hangs below v (checked on screen, HalbAddierer symbol)
        String baseline = align == ALIGN_CENTRE ? "text-before-edge" : "central";
        appendText(x(h), y(v), anchor + " dominant-baseline=\"" + baseline + "\"", string(u16()));
    }

    private void appendText(int x, int y, String alignment, String text) {
        out.append(String.format("<text x=\"%d\" y=\"%d\" font-size=\"%d\" fill=\"#000\" stroke=\"none\"%s%s>%s</text>",
                x, y, fontSize * SCALE, alignment, bold ? " font-weight=\"bold\"" : "", SvgExport.escape(text)));
    }

    // ------------------------------------------------------------------ shapes

    /** Reads the shape's own geometry (unless it reuses the last one) and draws it; false if it cannot be drawn. */
    private boolean shape(int family, boolean same, int verb) {
        if (verb > FILL) return false;
        if (family == POLYGON) {
            if (!same) lastPolygon = polygonPoints();
            if (lastPolygon == null) return false;
            polygon(style(verb), verb);
            return pos <= data.length();
        }
        if (!same) lastRect = rect();
        if (lastRect == null) return false;
        if (family == ARC) {
            int start = s16(), extent = s16();
            arc(style(verb), verb, start, extent);
        } else {
            box(style(verb), verb, family);
        }
        return true;
    }

    private int[] polygonPoints() {
        int start = pos, size = u16();
        pos += 8;   // bounding box
        int[] points = new int[Math.max(0, (size - 10) / 4) * 2];
        for (int i = 0; i < points.length; i += 2) {
            int v = s16(), h = s16();
            points[i] = x(h);
            points[i + 1] = y(v);
        }
        pos = start + size;
        return points;
    }

    /** SVG attributes for a verb, or null for invert, which has no equivalent on paper. */
    private String style(int verb) {
        return switch (verb) {
            case FRAME -> penWhite ? " fill=\"none\" stroke=\"#fff\"" : " fill=\"none\"";
            case PAINT -> filled(penWhite);
            case ERASE -> filled(true);
            case FILL -> filled(fillWhite);
            default -> null;
        };
    }

    private static String filled(boolean white) {
        return " fill=\"" + (white ? "#fff" : "#000") + "\" stroke=\"none\"";
    }

    private void box(String style, int verb, int family) {
        if (style == null) return;
        int[] r = outline(verb);
        int width = r[2] - r[0], height = r[3] - r[1];
        if (family == OVAL) {
            out.append(String.format("<ellipse cx=\"%d\" cy=\"%d\" rx=\"%d\" ry=\"%d\"%s/>",
                    r[0] + width / 2, r[1] + height / 2, width / 2, height / 2, style));
            return;
        }
        String corners = family == ROUND_RECT ? String.format(" rx=\"%d\" ry=\"%d\"", cornerWidth / 2, cornerHeight / 2) : "";
        out.append(String.format("<rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\"%s%s/>",
                r[0], r[1], width, height, corners, style));
    }

    /** QuickDraw arc: angle 0 = 12 o'clock, positive = clockwise. Frame = open arc, the others = pie wedge. */
    private void arc(String style, int verb, int start, int extent) {
        if (style == null) return;
        int[] r = outline(verb);
        double cx = (r[0] + r[2]) / 2.0, cy = (r[1] + r[3]) / 2.0, rx = (r[2] - r[0]) / 2.0, ry = (r[3] - r[1]) / 2.0;
        double from = Math.toRadians(start), to = Math.toRadians(start + extent);
        String first = pair(cx + rx * Math.sin(from), cy - ry * Math.cos(from));
        String last = pair(cx + rx * Math.sin(to), cy - ry * Math.cos(to));
        String curve = "A" + pair(rx, ry) + " 0 " + (Math.abs(extent) > 180 ? 1 : 0) + " " + (extent > 0 ? 1 : 0) + " " + last;
        String path = verb == FRAME ? "M" + first + " " + curve : "M" + pair(cx, cy) + " L" + first + " " + curve + " Z";
        out.append("<path d=\"").append(path).append('"').append(style).append("/>");
    }

    /**
     * A QuickDraw frame stays inside its rectangle while a line hangs right and down of its points; relative to the
     * lines the frame's centre line is therefore one pen pixel shorter to the right and bottom.
     */
    private int[] outline(int verb) {
        int[] r = lastRect;
        return verb == FRAME ? new int[] {r[0], r[1], r[2] - SCALE, r[3] - SCALE} : r;
    }

    private static String pair(double x, double y) {
        return Math.round(x) + " " + Math.round(y);
    }

    private void polygon(String style, int verb) {
        if (style == null) return;
        StringBuilder points = new StringBuilder();
        for (int i = 0; i < lastPolygon.length; i += 2) {
            if (i > 0) points.append(' ');
            points.append(lastPolygon[i]).append(',').append(lastPolygon[i + 1]);
        }
        out.append(verb == FRAME ? "<polyline" : "<polygon")
                .append(" points=\"").append(points).append('"').append(style).append("/>");
    }
}
