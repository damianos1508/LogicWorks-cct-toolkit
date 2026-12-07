package lwcct;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.TimeUnit;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;

/** Checks the Verilog export with Icarus Verilog; skipped where iverilog is not installed (-Dlwcct.iverilog=DIR). */
class IverilogTest {
    static final Path BIN = Path.of(System.getProperty("lwcct.iverilog", "C:/iverilog/bin"));

    @TempDir
    Path dir;

    static Path tool(String name) {
        Path exe = BIN.resolve(name + ".exe");
        if (!Files.exists(exe)) exe = BIN.resolve(name);
        assumeTrue(Files.exists(exe), "iverilog nicht installiert: " + BIN);
        return exe;
    }

    /** Compiles the sources, runs them if a testbench prints; returns stdout (compile errors fail the test). */
    String run(String... sources) throws Exception {
        return run(dir, sources);
    }

    static String run(Path dir, String... sources) throws Exception {
        String compile = compile(dir, sources);
        return exec(List.of(tool("vvp").toString(), dir.resolve("sim").toString())) + compile;
    }

    static String compile(Path dir, String... sources) throws Exception {
        List<String> cmd = new ArrayList<>(List.of(tool("iverilog").toString(), "-o", dir.resolve("sim").toString()));
        for (int i = 0; i < sources.length; i++) {
            Path f = dir.resolve("f" + i + ".v");
            Files.writeString(f, sources[i], StandardCharsets.UTF_8);
            cmd.add(f.toString());
        }
        return exec(cmd);
    }

    static String exec(List<String> cmd) throws Exception {
        Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
        // read in the background: a free-running clock model never ends a simulation without $finish
        var reader = java.util.concurrent.CompletableFuture.supplyAsync(() -> {
            try { return new String(p.getInputStream().readAllBytes(), StandardCharsets.UTF_8); }
            catch (IOException e) { return e.toString(); }
        });
        if (!p.waitFor(60, TimeUnit.SECONDS)) {
            p.destroyForcibly();
            throw new AssertionError("timeout: " + String.join(" ", cmd));
        }
        String out = reader.get();
        assertEquals(0, p.exitValue(), String.join(" ", cmd) + "\n" + out);
        return out;
    }

    static Stream<Path> files() throws IOException {
        return VerilogExportTest.files();
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("files")
    void everyExportCompiles(Path file) throws Exception {
        assumeTrue(Files.size(file) > 0);
        compile(dir, VerilogExport.toVerilog(Cct.read(file), "top"));
    }

    @Test
    void volladdiererAddsCorrectly() throws Exception {
        String dut = VerilogExport.toVerilog(Fixtures.load("Volladdierer.cct"), "Volladdierer");
        String tb = """
                module tb;
                  reg a, b, c; wire s, co; integer i;
                  Volladdierer u (.a(a), .b(b), .c(c), .\\c+1 (co), .sum(s));
                  initial for (i = 0; i < 8; i = i + 1) begin
                    {a, b, c} = i; #1;
                    $display("%0d%0d", co, s);
                  end
                endmodule
                """;
        assertEquals(List.of("00", "01", "01", "10", "01", "10", "10", "11"), run(dut, tb).lines().toList());
    }

    @Test
    void dffBehaviourMatchesLibraryTestVectors() throws Exception {
        // S/ R/ D CLK -> Q, rows as in TestVectors.Dev of "D Flip Flop" (low-active) and "D Flip Flop n.i. RS"
        String dut = VerilogExport.toVerilog(Fixtures.load("DFF3BitZaehler.cct"), "top")
                .replace("D_Flip_Flop_n_i__RS", "ni");
        String tb = """
                module tb;
                  reg s, r, d, clk; wire q, qn;
                  ni u (.\\S/ (s), .D(d), .CLK(clk), .\\R/ (r), .Q(q), .\\Q/ (qn));
                  initial begin
                    s=1; r=0; d=0; clk=0; #1 $display("set %0d%0d", q, qn);
                    s=0; r=1; #1 $display("reset %0d%0d", q, qn);
                    r=0; d=1; #1 clk=1; #1 $display("edge %0d", q);
                    d=0; #1 $display("hold %0d", q);
                    clk=0; #1 clk=1; #1 $display("edge %0d", q);
                    $finish(0);   // the exported top module has a free-running clock
                  end
                endmodule
                """;
        assertEquals(List.of("set 10", "reset 01", "edge 1", "hold 1", "edge 0"), run(dut, tb).lines().toList());
    }
}
