package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;

class VerilogExportTest {

    @Test
    void gatesAndPortsBecomePrimitivesAndAssigns() {
        String v = VerilogExport.toVerilog(Fixtures.load("Halbaddierer.cct"), "Halbaddierer");
        assertTrue(v.startsWith("// "), "header comment");
        assertTrue(v.contains("""
                module Halbaddierer (a, b, sum, carry);
                  input a;
                  input b;
                  output sum;
                  output carry;
                  wire n1, n2, n3, n4;
                  and d1 (n3, n1, n2);
                  xor d2 (n4, n2, n1);
                  assign n2 = a;
                  assign n1 = b;
                  assign sum = n4;
                  assign carry = n3;
                endmodule
                """), v);
    }

    @Test
    void subcircuitTypeBecomesModuleInstantiatedByPinName() {
        String v = VerilogExport.toVerilog(Fixtures.load("Volladdierer.cct"), "Volladdierer");
        assertEquals(1, count(v, "module HalbAddierer "));
        assertTrue(v.contains("module HalbAddierer (a, b, sum, carry);"), v);
        assertTrue(v.contains("module Volladdierer (a, b, c, \\c+1 , sum);"), v);
        assertTrue(v.contains("HalbAddierer d1 (.a(n3), .b(n4), .sum(n1), .carry(n2));"), v);
        assertTrue(v.contains("assign \\c+1  = n8;"), v);
        assertTrue(v.indexOf("module HalbAddierer") < v.indexOf("module Volladdierer"), "callee first");
    }

    @Test
    void libraryPartsBecomeEmptyModulesSuppliesConstantsBreakoutsVanish() {
        String v = VerilogExport.toVerilog(Fixtures.load("TFF3BitZaehler.cct"), "TFF3BitZaehler");
        assertTrue(v.contains("module T_Flip_Flop (T, C, \\R/ , Q);"), v);
        assertTrue(v.contains("T_Flip_Flop d15 (.T(\\+5V ), .C(clk), .\\R/ (r), .Q(q0));"), v);
        assertTrue(v.contains("assign \\+5V  = 1'b1;"), v);
        assertTrue(v.contains("and d1A (nB, ~q0, ~u);"), "inverted inputs: " + v);
        assertFalse(v.contains("Breakout"), v);
        assertTrue(v.contains("module TFF3BitZaehler ();"), "top without ports");
    }

    @Test
    void oddNamesAndKeywordsAreEscaped() {
        assertEquals("\\and ", VerilogExport.id("and"));
        assertEquals("\\R/ ", VerilogExport.id("R/"));
        assertEquals("q0", VerilogExport.id("q0"));
        assertEquals("\\a_b ", VerilogExport.id("a b"));
    }

    @Test
    void namesInCommentsCannotStartANewLine() {
        assertEquals("// x\n", VerilogExport.comment("x"));
        assertEquals("// AND-2 $finish; endmodule\n", VerilogExport.comment("AND-2\n$finish;\r\nendmodule"));
    }

    static java.util.stream.Stream<Path> files() throws IOException {
        return RoundTripTest.files().filter(p -> p.toString().toLowerCase().endsWith(".cct"));
    }

    /** Smoke test over all circuits: exports and module/endmodule stay balanced, every instance has a module. */
    @ParameterizedTest(name = "{0}")
    @MethodSource("files")
    void exportsEveryCircuit(Path file) throws IOException {
        if (Files.size(file) == 0) return;
        String v = VerilogExport.toVerilog(Cct.read(file), "top");
        assertEquals(count(v, "\nmodule "), count(v, "\nendmodule"));
        Matcher w = Pattern.compile("\n  wire (.*);\n").matcher(v);
        while (w.find()) {   // no net declared twice in a module
            String[] names = w.group(1).split(", ");
            assertEquals(names.length, new java.util.HashSet<>(java.util.Arrays.asList(names)).size(), "doppelte wire-Namen");
        }
        Matcher m = Pattern.compile("\n  (\\S+) d\\w+ \\(").matcher(v);
        while (m.find()) {
            String mod = m.group(1);
            if (mod.matches("and|nand|or|nor|xor|xnor|not|buf|tran")) continue;
            assertTrue(v.contains("\nmodule " + mod + " ("), "Modul fehlt: " + mod);
        }
    }

    static Cct.Type type(String name, String... pins) {
        java.util.List<Cct.Pin> l = new java.util.ArrayList<>();
        for (String p : pins) l.add(new Cct.Pin(l.size() + 1, p, 0, 0, p.startsWith("Q") ? 1 : 0, Cct.Dir.RIGHT, 0x8C, false));
        return new Cct.Type("7 1", name, l, null);
    }

    @Test
    void dffWithLowActiveResetFromLibraryTestVectors() {
        assertEquals("""
                  reg state;
                  always @(posedge CLK or negedge \\R/ )
                    if (!\\R/ ) state <= 1'b0;
                    else state <= D;
                  assign Q = state;
                """, PartModels.body(type("D Flip Flop wo/SQ/", "D", "CLK", "R/", "Q")));
    }

    @Test
    void dffWithSetResetEnableAndInvertedOutput() {
        assertEquals("""
                  reg state;
                  always @(posedge CLK or negedge \\R/  or negedge \\S/ )
                    if (!\\R/ ) state <= 1'b0;
                    else if (!\\S/ ) state <= 1'b1;
                    else if (EN) state <= D;
                  assign Q = state;
                  assign \\Q/  = ~state;
                """, PartModels.body(type("D Flip Flop", "S/", "D", "CLK", "EN", "R/", "Q", "Q/")));
        assertTrue(PartModels.body(type("D Flip Flop wo/RSQ/", "D", "CLK", "Q"))
                .contains("always @(posedge CLK)\n    state <= D;"));
    }

    @Test
    void nonInvertedRsVariantHasActiveHighSetReset() {
        // LogicWorks' own test vectors for "D Flip Flop n.i. RS": S/=1 R/=0 -> Q=1, despite the pin names
        String v = VerilogExport.toVerilog(Fixtures.load("DFF3BitZaehler.cct"), "DFF3BitZaehler");
        assertTrue(v.contains("always @(posedge CLK or posedge \\R/  or posedge \\S/ )\n    if (\\R/ ) state <= 1'b0;"), v);
        assertFalse(v.contains("behaviour not modelled\nmodule D_Flip_Flop"), v);
    }

    static int count(String s, String part) {
        return s.split(Pattern.quote(part), -1).length - 1;
    }
}
