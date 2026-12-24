package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

/**
 * Library part models, checked in Icarus Verilog against rows taken from the part's own
 * TestVectors.Dev attribute in the LogicWorks libraries (Simulation Logic.clf), see docs/FORMAT.md.
 */
class PartModelsTest {
    @TempDir
    Path dir;

    /** Pin spec "NAME:code[i]" (i = inversion circle), e.g. "EN:0i", "Q:1". */
    static Cct.Type type(String name, String... pins) {
        List<Cct.Pin> l = new ArrayList<>();
        for (String p : pins) {
            String[] s = p.split(":(?=[0-9]+i?$)");
            String code = s.length > 1 ? s[1] : "0";
            int io = Integer.parseInt(code.replace("i", ""));
            l.add(new Cct.Pin(l.size() + 1, s[0], 0, 0, io, Cct.Dir.RIGHT, 0x8C, code.endsWith("i")));
        }
        return new Cct.Type("1 1", name, l, null);
    }

    static Cct.Type typeIO(String name, String in, String out) {
        List<String> pins = new ArrayList<>();
        for (String p : in.trim().split("\\s+")) pins.add(p.contains(":") ? p : p + ":0");
        for (String p : out.trim().split("\\s+")) pins.add(p + ":1");
        return type(name, pins.toArray(String[]::new));
    }

    private static final Pattern BUS = Pattern.compile("\\[(\\w*?)(\\d+)\\.\\.\\1(\\d+)\\]");

    /** Expands "[D3..D0]" to D3 D2 D1 D0; returns the pin names of one column. */
    static List<String> column(String col) {
        Matcher m = BUS.matcher(col);
        if (!m.matches()) return List.of(col);
        List<String> l = new ArrayList<>();
        int hi = Integer.parseInt(m.group(2)), lo = Integer.parseInt(m.group(3));
        for (int i = hi; i >= lo; i--) l.add(m.group(1) + i);
        return l;
    }

    /** Bits of one table value for a column of the given width: hex for buses, 0 1 x z ^ for single pins. */
    static String bits(String v, int width) {
        if (width == 1) return v.toLowerCase();
        if (v.equalsIgnoreCase("x") || v.equalsIgnoreCase("z")) return v.toLowerCase().repeat(width);
        String b = Long.toBinaryString(Long.parseLong(v, 16));
        return "0".repeat(Math.max(0, width - b.length())) + b;
    }

    /**
     * Runs the vector table "inputs : outputs" on the model of t. '^' = rising edge (0, then 1),
     * '-' = don't care. Returns "" or the failing rows.
     */
    String check(Cct.Type t, String params, String header, String... rows) throws Exception {
        String body = PartModels.body(t);
        assertNotNull(body, "kein Modell fuer " + t.name());
        String[] hs = header.split(":");
        List<String> ins = hs[0].isBlank() ? List.of() : List.of(hs[0].trim().split("\\s+"));
        List<String> outs = List.of(hs[1].trim().split("\\s+"));
        Map<String, String> sig = new LinkedHashMap<>();   // pin name -> testbench signal
        StringBuilder mod = new StringBuilder("module dut (");
        List<String> ports = new ArrayList<>(), decls = new ArrayList<>(), conns = new ArrayList<>();
        for (Cct.Pin p : t.pins()) {
            String id = VerilogExport.id(p.name());
            ports.add(id);
            decls.add((p.isOutput() ? "output " : "input ") + id + ";");
            sig.put(p.name(), "s" + p.number());
            conns.add("." + id + "(s" + p.number() + ")");
        }
        mod.append(String.join(", ", ports)).append(");\n");
        decls.forEach(d -> mod.append("  ").append(d).append('\n'));
        mod.append(body).append("endmodule\n");

        StringBuilder tb = new StringBuilder("module tb;\n");
        for (Cct.Pin p : t.pins())
            tb.append(p.isOutput() ? "  wire " : "  reg ").append(sig.get(p.name())).append(";\n");
        tb.append("  dut ").append(params).append(" u (").append(String.join(", ", conns)).append(");\n  initial begin\n");
        for (int r = 0; r < rows.length; r++) {
            String[] rs = rows[r].split(":");
            String[] iv = rs[0].trim().split("\\s+"), ov = rs[1].trim().split("\\s+");
            List<String> edges = new ArrayList<>();
            for (int c = 0; c < ins.size(); c++) {
                List<String> pins = column(ins.get(c));
                String b = bits(iv[c], pins.size());
                for (int k = 0; k < pins.size(); k++) {
                    String s = sig.get(pins.get(k));
                    assertNotNull(s, "Pin fehlt: " + pins.get(k));
                    if (b.charAt(k) == '^') {
                        tb.append("    ").append(s).append(" = 0;\n");
                        edges.add(s);
                    } else tb.append("    ").append(s).append(" = 1'b").append(b.charAt(k)).append(";\n");
                }
            }
            tb.append("    #1;\n");
            for (String s : edges) tb.append("    ").append(s).append(" = 1;\n");
            tb.append("    #1;\n");
            for (int c = 0; c < outs.size(); c++) {
                if (ov[c].equals("-")) continue;
                List<String> pins = column(outs.get(c));
                String b = bits(ov[c], pins.size()), got = String.join(", ", pins.stream().map(sig::get).toList());
                tb.append("    if ({").append(got).append("} !== ").append(pins.size()).append("'b").append(b)
                        .append(") $display(\"row ").append(r + 1).append(" ").append(outs.get(c)).append(": %b, soll ")
                        .append(b).append("\", {").append(got).append("});\n");
            }
        }
        tb.append("  end\nendmodule\n");
        return IverilogTest.run(dir, mod.toString(), tb.toString());
    }

    @Test
    void displaysNeedNoBehaviour() {
        assertTrue(PartModels.body(type("Hex Display", "D0", "D1", "D2", "D3")).contains("display"));
        assertNull(PartModels.body(type("Frobnicator", "A")));
    }

    @Test
    void dffEnable() throws Exception {
        // D Flip Flop En wo/SQ/: $I EN $I R/ $I D $I CLK $E Q
        assertEquals("", check(typeIO("D Flip Flop En wo/SQ/", "D CLK EN R/:0i", "Q"), "",
                "EN R/ D CLK : Q", "0 0 0 0 : 0", "0 1 1 0 : 0", "1 1 1 ^ : 1", "1 1 0 1 : 1",
                "0 1 0 ^ : 1", "1 1 0 ^ : 0", "1 0 1 1 : 0"));
    }

    @Test
    void tFlipFlop() throws Exception {
        // T Flip Flop: $I T $I R/ $I C $E Q, .C = clock pulse
        assertEquals("", check(typeIO("T Flip Flop", "T C R/:0i", "Q"), "",
                "T R/ C : Q", "0 0 0 : 0", "0 1 ^ : 0", "1 1 ^ : 1", "1 1 ^ : 0", "1 1 ^ : 1", "0 1 ^ : 1", "0 0 0 : 0"));
    }

    @Test
    void jkFlipFlopNonInverted() throws Exception {
        // JK Flip Flop n.i. RS: $I S $I R $I K $I J $I C $E Q/ $E Q
        assertEquals("", check(typeIO("JK Flip Flop n.i. RS", "S J C K R", "Q Q/"), "",
                "S R K J C : Q/ Q", "1 1 1 1 1 : 1 1", "1 0 1 1 1 : 0 1", "0 1 1 1 1 : 1 0", "1 0 1 1 1 : 0 1",
                "0 0 1 1 ^ : 1 0", "0 0 1 1 ^ : 0 1", "0 0 1 0 ^ : 1 0", "0 0 0 1 ^ : 0 1", "0 0 0 0 ^ : 0 1",
                "0 0 1 0 ^ : 1 0"));
    }

    @Test
    void registers() throws Exception {
        // Reg-4: $I [D3..D0] $I CLR $I CLK $E [Q3..Q0]
        String reg = "D0 D1 D2 D3 CLK CLR";
        assertEquals("", check(typeIO("Reg-4", reg, "Q0 Q1 Q2 Q3"), "",
                "[D3..D0] CLR CLK : [Q3..Q0]",
                "x 1 0 : 0", "5 0 0 : 0", "5 0 ^ : 5", "A 0 1 : 5", "A 0 ^ : A", "A 1 1 : 0"));
        assertEquals("", check(typeIO("Reg-4 inv CLR", "D0 D1 D2 D3 CLK CLR:0i", "Q0 Q1 Q2 Q3"), "", "[D3..D0] CLR CLK : [Q3..Q0]",
                "x 0 0 : 0", "5 1 0 : 0", "5 1 ^ : 5", "A 1 ^ : A", "A 0 1 : 0"));
        assertEquals("", check(typeIO("Reg-4 wo/CLR", "D0 D1 D2 D3 CLK", "Q0 Q1 Q2 Q3"), "", "[D3..D0] CLK : [Q3..Q0]",
                "5 ^ : 5", "A 1 : 5", "A ^ : A"));
    }

    @Test
    void counter() throws Exception {
        // Counter-4: $I UP $I LD $I EN $I [D3..D0] $I CLR $I CLK $E [Q3..Q0] $E CO
        Cct.Type t = typeIO("Counter-4", "D0 D1 D2 D3 CLK LD:0i CLR UP EN:0i", "Q0 Q1 Q2 Q3 CO");
        assertEquals("", check(t, "", "UP LD EN [D3..D0] CLR CLK : [Q3..Q0] CO",
                "1 1 1 0 1 0 : 0 1", "1 0 1 5 0 0 : 0 1", "1 0 1 5 0 ^ : 5 1", "1 0 1 A 0 ^ : A 1",
                "1 1 0 x 0 ^ : B 1", "1 1 0 x 0 ^ : C 1", "1 1 0 x 0 ^ : D 1", "1 1 0 x 0 ^ : E 1", "1 1 0 x 0 ^ : F 0",
                "1 1 0 x 0 ^ : 0 1", "1 1 1 x 0 ^ : 0 1", "0 1 1 x 0 ^ : 0 0", "0 1 0 x 0 ^ : F 1", "0 1 0 x 0 ^ : E 1",
                "0 0 0 x 0 ^ : x x", "0 0 0 x 1 1 : 0 0"));
    }

    @Test
    void shiftRegister() throws Exception {
        // Shift Reg-8: $I LD $I [D7..0] $I SI $I CLK $E [Q7..Q0]
        Cct.Type t = typeIO("Shift Reg-8", "D0 D1 D2 D3 D4 D5 D6 D7 CLK LD:0i SI", "Q0 Q1 Q2 Q3 Q4 Q5 Q6 Q7");
        assertEquals("", check(t, "", "LD [D7..D0] SI CLK : [Q7..Q0]",
                "0 55 0 ^ : 55", "0 AA 0 0 : 55", "0 AA 0 ^ : AA", "0 0 0 ^ : 0", "1 0 1 ^ : 1", "1 0 1 ^ : 3",
                "1 0 1 ^ : 7", "1 0 0 ^ : E"));
    }

    @Test
    void multiplexersDecoderAndTristate() throws Exception {
        // Mux-4: $I [S1..S0] $I EN $I [D3..D0] $E Q - disabled gives 1
        assertEquals("", check(typeIO("Mux-4", "D0 D1 D2 D3 S0 S1 EN:0i", "Q"), "", "[S1..S0] EN [D3..D0] : Q",
                "0 0 0 : 0", "0 1 0 : 1", "3 1 F : 1", "0 0 1 : 1", "0 0 E : 0", "1 0 2 : 1", "1 0 D : 0",
                "2 0 4 : 1", "2 0 B : 0", "3 0 8 : 1", "3 0 7 : 0"));
        assertEquals("", check(typeIO("Mux-4 wo/EN", "D0 D1 D2 D3 S0 S1", "Q"), "", "[S1..S0] [D3..D0] : Q",
                "0 1 : 1", "0 E : 0", "1 2 : 1", "3 8 : 1", "3 7 : 0", "x 0 : x"));
        // Mux-4x2 T.S.: disabled gives Z
        Cct.Type mx = type("Mux-4x2 T.S.", "1D0", "2D0", "1D1", "2D1", "1D2", "2D2", "1D3", "2D3", "S0", "S1", "EN:0i",
                "1Q:2", "2Q:2");
        assertEquals("", check(mx, "", "[S1..S0] EN [1D3..1D0] [2D3..2D0] : 1Q 2Q",
                "0 0 0 0 : 0 0", "0 1 F F : z z", "0 0 1 1 : 1 1", "1 0 2 D : 1 0", "3 0 8 7 : 1 0"));
        // Decoder-4: $I S1 $I S0 $I EN/ $E Q3 $E Q2 $E Q1 $E Q0
        assertEquals("", check(typeIO("Decoder-4", "S0 S1 EN/", "Q0 Q1 Q2 Q3"), "", "S1 S0 EN/ : Q3 Q2 Q1 Q0",
                "x x 1 : 1 1 1 1", "1 1 0 : 0 1 1 1", "1 0 0 : 1 0 1 1", "0 1 0 : 1 1 0 1", "0 0 0 : 1 1 1 0"));
        // Buffer-4 T.S.: $I OE/ $I [D3..D0] $E [Q3..Q0]; Buffer-8 T.S. calls it EN (with inversion circle)
        assertEquals("", check(typeIO("Buffer-4 T.S.", "D0 D1 D2 D3 OE/", "Q0 Q1 Q2 Q3"), "", "OE/ [D3..D0] : [Q3..Q0]",
                "1 0 : z", "0 0 : 0", "0 A : A", "x 5 : x"));
        Cct.Type buffer = type("TSBUF4", "PIN1", "PIN2", "PIN3", "PIN4", "PIN5:1", "PIN6:1", "PIN7:1", "PIN8:1", "PIN9");
        assertEquals("", check(buffer, "", "PIN9 PIN1 PIN2 PIN3 PIN4 : PIN5 PIN6 PIN7 PIN8",
                "1 1 0 1 0 : z z z z", "0 1 0 1 1 : 1 0 1 1"));
    }

    @Test
    void sourcesStartWithTheirSavedLevel() throws Exception {
        assertEquals("", check(type("Binary Switch", "Q0:3"), "#(.INIT(1'b1))", " : Q0", " : 1"));
        assertEquals("", check(type("Binary Switch", "Q0:3"), "", " : Q0", " : z"));
        assertEquals("", check(type("Hex Keyboard wo/STB", "Q0:3", "Q1:3", "Q2:3", "Q3:3"), "#(.INIT(4'b1010))",
                " : [Q3..Q0]", " : A"));
    }

    @Test
    void wizardPromHoldsTheHexFileItWasBuiltFrom() throws Exception {
        Cct c = Fixtures.load("MultPromTest.cct");
        Cct.Type prom = c.types().values().stream().filter(t -> t.name().equals("Mult_Prom")).findFirst().orElseThrow();
        String[] hex = java.nio.file.Files.readString(Fixtures.path("MULT_PROM.hex")).trim().split("\\s+");
        String[] rows = new String[hex.length];
        for (int a = 0; a < hex.length; a++) rows[a] = Integer.toHexString(a) + " : " + hex[a];
        assertEquals("", check(prom, "", "[In3..In0] : [Out3..Out0]", rows));
    }

    @Test
    void ramWritesWhileWeIsLow() throws Exception {
        Cct.Type ram = type("Reg8x4", "A0", "A1", "DI0", "DI1", "/WE:0i", "DO0:1", "DO1:1");
        assertEquals("", check(ram, "", "[A1..A0] [DI1..DI0] /WE : [DO1..DO0]",
                "0 2 0 : 2", "1 1 0 : 1", "0 3 1 : 2", "1 0 1 : 1"));
    }
}
