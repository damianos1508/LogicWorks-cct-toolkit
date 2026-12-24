package lwcct;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.function.IntFunction;
import java.util.regex.Pattern;

/**
 * Verilog behaviour of the LogicWorks library parts used in practice. Each model follows the part's own
 * TestVectors.Dev attribute in Simulation Logic.clf (checked in PartModelsTest); where a library has no
 * vectors, the rule is that of lw-sim and is marked as an assumption. See docs/FORMAT.md, section 3.1.
 */
final class PartModels {
    private static final String DELAY_ATTRIBUTE = "37";
    private static final int MAX_ADDRESS_BITS = 24;   // far above any wizard part; keeps damaged files from asking for gigabytes

    private final Cct.Type t;
    private final Map<String, Cct.Pin> pins = new HashMap<>();
    private final Map<String, String> ids = new HashMap<>();

    private PartModels(Cct.Type t) {
        this.t = t;
        List<String> l = pinIds(t);
        for (Cct.Pin p : t.pins()) {
            pins.put(p.name(), p);
            ids.put(p.name(), l.get(p.number() - 1));
        }
    }

    /** Pin identifiers of a type, made unique within it. */
    static List<String> pinIds(Cct.Type t) {
        List<String> out = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for (Cct.Pin p : t.pins()) {
            String id = VerilogExport.id(p.name());
            if (!seen.add(id)) {
                id = VerilogExport.id(p.name() + "_" + p.number());
                seen.add(id);
            }
            out.add(id);
        }
        return out;
    }

    /** Module body (declarations already written) for a library part, or null if there is no model. */
    static String body(Cct.Type t) {
        PartModels m = new PartModels(t);
        String n = t.name();
        if (n.matches("Binary Probe|Hex Display|7-Seg Disp.*|LED.*|ASCII Display"))
            return "  // display: input only, no behaviour needed\n";
        if (n.startsWith("D Flip Flop")) return m.dff();
        if (n.startsWith("JK Flip Flop")) return m.jk();
        if (n.equals("T Flip Flop")) return m.tff();
        if (n.matches("Reg-\\d+( inv CLR| wo/CLR)?")) return m.reg();
        if (n.matches("Counter-\\d+") && m.has("LD", "EN", "UP", "CLR", "CO")) return m.counter();
        if (n.matches("Shift Reg-\\d+( Ser\\. In\\.)?")) return m.shift();
        if (n.matches("Mux-\\d+( wo/EN| T\\.S\\.)?")) return m.mux("", n.endsWith("T.S.") ? "1'bz" : "1'b1");
        if (n.matches("Mux-\\d+x\\d+ T\\.S\\.")) return m.muxSections();
        if (n.matches("Decoder-\\d+")) return m.decoder();
        if (n.matches("Buffer-\\d+ T\\.S\\.")) return m.tristate();
        if (n.equals("TSBUF4") && m.has("PIN9")) return m.tsbuf4();
        if (n.equals("Clock")) return m.clock();
        if (isSource(t)) return m.source();
        if (m.has("/WE", "DI0", "DO0", "A0")) return m.ram();
        if (m.has("In0") && t.node() != null && t.node().kid('e') != null) return m.prom();
        return null;
    }

    /**
     * Instance parameters, e.g. {@code #(.HIGH(20), .LOW(20)) }: clock times from the device's Delay.Dev
     * attribute, start level of switches and keyboards from the saved levels of their nets.
     */
    static String params(Cct.Type t, Cct.Device d, IntFunction<Integer> pinLevel) {
        if (t.name().equals("Clock")) return clockTimes(d.attribute(DELAY_ATTRIBUTE));
        if (isSource(t)) return startLevel(new PartModels(t).bus("Q"), pinLevel);
        return "";
    }

    private static String clockTimes(String delay) {
        if (delay == null || !delay.matches("\\d+,\\d+")) return "";
        String[] highLow = delay.split(",");
        return "#(.HIGH(" + highLow[0] + "), .LOW(" + highLow[1] + ")) ";
    }

    private static String startLevel(List<Cct.Pin> msbFirst, IntFunction<Integer> pinLevel) {
        StringBuilder bits = new StringBuilder();
        for (Cct.Pin p : msbFirst) {
            Integer level = pinLevel.apply(p.number());
            bits.append(level == null ? "z" : level.toString());
        }
        boolean neverSet = bits.toString().matches("z*");
        return neverSet ? "" : "#(.INIT(" + msbFirst.size() + "'b" + bits + ")) ";
    }

    private static boolean isSource(Cct.Type t) {
        return t.name().equals("Binary Switch") || t.name().startsWith("Hex Keyboard");
    }

    // ------------------------------------------------------------------ helpers

    private boolean has(String... names) {
        for (String n : names) if (!pins.containsKey(n)) return false;
        return true;
    }

    private String id(String name) {
        return ids.get(name);
    }

    /** Pin is low-active: inversion circle or name ending in "/". */
    private boolean low(String name) {
        return pins.get(name).inverted() || name.endsWith("/");
    }

    /** "!X" for a low-active pin, "X" otherwise: the condition "pin is active". */
    private String active(String name) {
        return (low(name) ? "!" : "") + id(name);
    }

    /** Pins PREFIX0..PREFIXn, highest index first. */
    private List<Cct.Pin> bus(String prefix) {
        Pattern numbered = Pattern.compile(Pattern.quote(prefix) + "\\d{1,6}");
        TreeMap<Integer, Cct.Pin> byIndex = new TreeMap<>();
        for (Cct.Pin p : t.pins())
            if (numbered.matcher(p.name()).matches())
                byIndex.put(Integer.parseInt(p.name().substring(prefix.length())), p);
        return new ArrayList<>(byIndex.descendingMap().values());
    }

    private String cat(List<Cct.Pin> l) {
        return "{" + String.join(", ", l.stream().map(p -> id(p.name())).toList()) + "}";
    }

    // ------------------------------------------------------------------ models

    /** Rising CLK takes D; S/ R/ asynchronous, low-active (n.i. = not inverted: high-active); EN enables the edge. */
    private String dff() {
        if (!has("D", "CLK") || !(has("Q") || has("Q/"))) return null;
        boolean high = t.name().contains("n.i.");   // test vectors set Q with S/=1 despite the pin names
        String r = id("R/"), s = id("S/"), edge = high ? " or posedge " : " or negedge ", act = high ? "" : "!";
        StringBuilder sb = new StringBuilder("  reg state;\n  always @(posedge " + id("CLK"));
        if (r != null) sb.append(edge).append(r);
        if (s != null) sb.append(edge).append(s);
        sb.append(")\n    ");
        if (r != null) sb.append("if (").append(act).append(r).append(") state <= 1'b0;\n    else ");
        if (s != null) sb.append("if (").append(act).append(s).append(") state <= 1'b1;\n    else ");
        if (has("EN")) sb.append("if (").append(id("EN")).append(") ");
        sb.append("state <= ").append(id("D")).append(";\n");
        if (has("Q")) sb.append("  assign ").append(id("Q")).append(" = state;\n");
        if (has("Q/")) sb.append("  assign ").append(id("Q/")).append(" = ~state;\n");
        return sb.toString();
    }

    /** J K on the rising C edge (assumption: vectors only pulse C); S R asynchronous, both set = Q and Q/ 1. */
    private String jk() {
        boolean high = t.name().contains("n.i.");
        String sn = high ? "S" : "S/", rn = high ? "R" : "R/";
        if (!has("J", "K", "C", sn, rn, "Q")) return null;
        String s = (high ? "" : "!") + id(sn), r = (high ? "" : "!") + id(rn), edge = high ? " or posedge " : " or negedge ";
        String sb = "  reg state;\n"
                + "  always @(posedge " + id("C") + edge + id(rn) + edge + id(sn) + ")\n"
                + "    if (" + r + " || " + s + ") state <= " + s + ";\n"
                + "    else case ({" + id("J") + ", " + id("K") + "})\n"
                + "      2'b10: state <= 1'b1;\n      2'b01: state <= 1'b0;\n"
                + "      2'b11: state <= ~state;\n      default: ;\n    endcase\n"
                + "  assign " + id("Q") + " = state;\n";
        if (has("Q/")) sb += "  assign " + id("Q/") + " = (" + r + " && " + s + ") ? 1'b1 : ~state;\n";
        return sb;
    }

    /** Toggles on the rising C edge while T = 1; R/ asynchronous low-active. */
    private String tff() {
        if (!has("T", "C", "R/", "Q")) return null;
        return "  reg state;\n"
                + "  always @(posedge " + id("C") + " or negedge " + id("R/") + ")\n"
                + "    if (!" + id("R/") + ") state <= 1'b0;\n"
                + "    else if (" + id("T") + ") state <= ~state;\n"
                + "  assign " + id("Q") + " = state;\n";
    }

    /** Rising CLK takes D; CLR asynchronous, high-active ("inv CLR": low-active). */
    private String reg() {
        List<Cct.Pin> d = bus("D"), q = bus("Q");
        if (d.isEmpty() || d.size() != q.size() || !has("CLK")) return null;
        StringBuilder sb = new StringBuilder("  reg [" + (q.size() - 1) + ":0] state;\n  always @(posedge " + id("CLK"));
        if (has("CLR")) {
            boolean inv = t.name().contains("inv CLR");
            sb.append(inv ? " or negedge " : " or posedge ").append(id("CLR")).append(")\n    if (")
                    .append(inv ? "!" : "").append(id("CLR")).append(") state <= 0;\n")
                    .append("    else state <= ").append(cat(d)).append(";\n");
        } else sb.append(")\n    state <= ").append(cat(d)).append(";\n");
        return sb.append("  assign ").append(cat(q)).append(" = state;\n").toString();
    }

    /**
     * CLR asynchronous high-active; on the rising CLK: LD = 0 loads D (whatever EN is), else EN = 0 counts
     * up (UP = 1) or down. CO = 0 at the last state of the count direction.
     */
    private String counter() {
        List<Cct.Pin> d = bus("D"), q = bus("Q");
        if (d.size() != q.size() || d.isEmpty()) return null;
        String up = id("UP");
        return "  reg [" + (q.size() - 1) + ":0] state;\n"
                + "  always @(posedge " + id("CLK") + " or posedge " + id("CLR") + ")\n"
                + "    if (" + id("CLR") + ") state <= 0;\n"
                + "    else if (!" + id("LD") + ") state <= " + cat(d) + ";\n"
                + "    else if (!" + id("EN") + ") state <= " + up + " ? state + 1'b1 : state - 1'b1;\n"
                + "  assign " + cat(q) + " = state;\n"
                + "  assign " + id("CO") + " = ~(" + up + " ? &state : ~|state);\n";
    }

    /** Rising CLK: LD = 0 loads D, else shifts towards the higher outputs, SI into Q0. */
    private String shift() {
        List<Cct.Pin> q = bus("Q"), d = bus("D");
        if (q.size() < 2 || !has("CLK", "SI")) return null;
        String shifted = "{state[" + (q.size() - 2) + ":0], " + id("SI") + "}";
        String load = has("LD") && d.size() == q.size()
                ? "    if (!" + id("LD") + ") state <= " + cat(d) + ";\n    else state <= " + shifted + ";\n"
                : "    state <= " + shifted + ";\n";
        return "  reg [" + (q.size() - 1) + ":0] state;\n  always @(posedge " + id("CLK") + ")\n" + load
                + "  assign " + cat(q) + " = state;\n";
    }

    /** One section kQ = kD[S]; EN (low-active, inversion circle) disabled gives off (1, or Z for T.S.). */
    private String mux(String k, String off) {
        List<Cct.Pin> d = bus(k + "D"), s = bus("S");
        String q = id(k + "Q");
        if (d.isEmpty() || s.isEmpty() || q == null) return null;
        String vector = "_d" + k;   // a vector select needs a named vector in Verilog-2001
        String sel = vector + "[" + cat(s) + "]";
        String value = has("EN") ? "(" + active("EN") + ") ? " + sel + " : " + off : sel;
        return "  wire [" + (d.size() - 1) + ":0] " + vector + " = " + cat(d) + ";\n"
                + "  assign " + q + " = " + value + ";\n";
    }

    private String muxSections() {
        StringBuilder sb = new StringBuilder();
        for (int k = 1; has(k + "Q"); k++) {
            String one = mux(String.valueOf(k), "1'bz");
            if (one == null) return null;
            sb.append(one);
        }
        return sb.isEmpty() ? null : sb.toString();
    }

    /** Selected output 0, all others 1; EN/ high = all 1 ("Non Inv.": active-high outputs). */
    private String decoder() {
        List<Cct.Pin> q = bus("Q"), s = bus("S");
        String en = has("EN/") ? "!" + id("EN/") : "1'b1";
        boolean pos = t.name().contains("Non Inv.");
        StringBuilder sb = new StringBuilder();
        for (Cct.Pin p : q) {
            int i = Integer.parseInt(p.name().substring(1));
            String hit = "(" + en + " && " + cat(s) + " == " + i + ")";
            sb.append("  assign ").append(id(p.name())).append(" = ").append(pos ? hit : "!" + hit).append(";\n");
        }
        return sb.toString();
    }

    /** Q = D while the enable (OE/, EN/ or EN with inversion circle) is active, else Z. */
    private String tristate() {
        List<Cct.Pin> d = bus("D"), q = bus("Q");
        String en = has("OE/") ? "OE/" : has("EN/") ? "EN/" : has("EN") ? "EN" : null;
        if (en == null || d.size() != q.size()) return null;
        return "  assign " + cat(q) + " = (" + active(en) + ") ? " + cat(d) + " : " + q.size() + "'bz;\n";
    }

    /** 74xx TSBUF4: PIN1-4 -> PIN5-8 while PIN9 = 0 (assumption from lw-sim; no vectors in the library). */
    private String tsbuf4() {
        return "  assign {" + id("PIN8") + ", " + id("PIN7") + ", " + id("PIN6") + ", " + id("PIN5") + "} = !" + id("PIN9")
                + " ? {" + id("PIN4") + ", " + id("PIN3") + ", " + id("PIN2") + ", " + id("PIN1") + "} : 4'bz;\n";
    }

    /** Starts high for HIGH time units, then low for LOW (as lw-sim; Delay.Dev "high,low", default 10,10). */
    private String clock() {
        return "  parameter HIGH = 10, LOW = 10;\n  reg state = 1'b1;\n"
                + "  always begin\n    #HIGH state = 1'b0;\n    #LOW state = 1'b1;\n  end\n"
                + "  assign " + id("Q0") + " = state;\n";
    }

    /** Switch or keyboard: drives INIT (saved level, Z = never set) until a testbench writes state. */
    private String source() {
        List<Cct.Pin> q = bus("Q");
        int w = q.size();
        return "  parameter [" + (w - 1) + ":0] INIT = " + w + "'b" + "z".repeat(w) + ";\n"
                + "  reg [" + (w - 1) + ":0] state = INIT;   // set from a testbench: dut.<instance>.state = ...\n"
                + "  assign " + cat(q) + " = state;\n";
    }

    /** Wizard RAM: writes DI to A while /WE = 0 (level-sensitive), DO = word at A. */
    private String ram() {
        List<Cct.Pin> a = bus("A"), di = bus("DI"), dout = bus("DO");
        if (a.size() > MAX_ADDRESS_BITS) return null;
        // shortcut: /CE0 and /OE are ignored, as in lw-sim; model them once a design depends on them
        return "  reg [" + (di.size() - 1) + ":0] mem [0:" + ((1 << a.size()) - 1) + "];\n"
                + "  always @* if (!" + id("/WE") + ") mem[" + cat(a) + "] = " + cat(di) + ";\n"
                + "  assign " + cat(dout) + " = mem[" + cat(a) + "];\n";
    }

    /**
     * Wizard PROM: (e(r ..)) = 8 byte header, then per output j a value mask and an unknown mask of
     * 2^n bits each (little endian, bit a = address a). Address = In(n-1)..In0, outputs in pin order.
     */
    private String prom() {
        List<Cct.Pin> in = bus("In");
        List<Cct.Pin> out = t.pins().stream().filter(Cct.Pin::isOutput).toList();
        Node r = t.node().kid('e').kid('r');
        String blob = r == null ? null : r.str();
        if (blob == null || in.size() > MAX_ADDRESS_BITS) return null;
        int words = 1 << in.size(), maskLength = Math.max(1, words / 8);
        if (blob.length() < 8 + 2L * maskLength * out.size()) return null;
        StringBuilder sb = new StringBuilder("  reg [" + (out.size() - 1) + ":0] rom [0:" + (words - 1)
                + "];\n  initial begin\n");
        for (int a = 0; a < words; a++) {
            StringBuilder bits = new StringBuilder();
            for (int j = out.size() - 1; j >= 0; j--) {
                int values = 8 + 2 * maskLength * j, unknowns = values + maskLength;
                bits.append(bit(blob, unknowns, a) ? 'x' : bit(blob, values, a) ? '1' : '0');
            }
            sb.append("    rom[").append(a).append("] = ").append(out.size()).append("'b").append(bits).append(";\n");
        }
        return sb.append("  end\n  assign ").append(cat(out.reversed()))
                .append(" = rom[").append(cat(in)).append("];\n").toString();
    }

    private static boolean bit(String blob, int maskStart, int address) {
        return (blob.charAt(maskStart + address / 8) >> (address % 8) & 1) != 0;
    }
}
