package lwcct;

import java.io.IOException;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.util.stream.Collectors;

/** Command line: lwcct info|check|write|svg|verilog DATEI.cct [AUSGABE] */
public final class Main {
    private static final String USAGE = """
            Aufruf: java -jar lwcct.jar <befehl> DATEI.cct [AUSGABE]
              info    DATEI.cct          Typen, Bauteile, Netze und Busse anzeigen
              check   DATEI.cct          Leitungen, die nicht am Pin enden (alle Ebenen); Exit 1 bei Befund
              write   DATEI.cct NEU.cct  ueber das Objektmodell neu schreiben (bytegenau)
              svg     DATEI.cct [X.svg]  Uebersichtsbild; mit X.svg auch X.TYP.svg je Unterschaltung
              verilog DATEI.cct [X.v]    strukturelle Verilog-Netzliste
            Ohne AUSGABE schreiben svg und verilog auf die Standardausgabe.""";

    private Main() {}

    public static void main(String[] args) {
        System.exit(run(args, System.out, System.err));
    }

    static int run(String[] args, PrintStream out, PrintStream err) {
        if (args.length < 2 || args.length > 3 || !args[0].matches("info|check|write|svg|verilog")
                || (args[0].equals("write") && args.length != 3)) {
            err.println(USAGE);
            return 2;
        }
        Path in = Path.of(args[1]);
        Path target = args.length == 3 ? Path.of(args[2]) : null;
        try {
            Cct cct = Cct.read(in);
            switch (args[0]) {
                case "info" -> info(cct, in, out);
                case "check" -> {
                    java.util.List<String> bad = Check.stubsOffPin(cct);
                    bad.forEach(out::println);
                    out.println(in.getFileName() + (bad.isEmpty() ? ": ok" : ": " + bad.size() + " Leitungsenden nicht am Pin"));
                    return bad.isEmpty() ? 0 : 1;
                }
                case "write" -> {
                    if (Files.exists(target) && Files.isSameFile(in, target)) {
                        err.println("Die Eingabedatei wird nicht ueberschrieben: " + target);
                        return 1;
                    }
                    cct.write(target);
                }
                case "svg" -> {
                    emit(SvgExport.toSvg(cct, cct.top()), target, out);
                    if (target != null) svgLevels(cct, target, out);
                }
                default -> emit(VerilogExport.toVerilog(cct, in.getFileName().toString().replaceFirst("\\.[^.]*$", "")), target, out);
            }
            return 0;
        } catch (NoSuchFileException e) {   // its message is only the path
            err.println(e.getFile() + ": nicht gefunden");
            return 1;
        } catch (IOException | RuntimeException e) {
            err.println(in + ": " + (Files.isDirectory(in) ? "ist ein Ordner, keine Datei" : e.getMessage()));
            return 1;
        }
    }

    private static void emit(String text, Path target, PrintStream out) throws IOException {
        if (target == null) out.print(text);
        else Files.writeString(target, text, StandardCharsets.UTF_8);
    }

    /** One more file per subcircuit type next to X.svg: X.TYP.svg. */
    private static void svgLevels(Cct cct, Path target, PrintStream out) throws IOException {
        String base = target.getFileName().toString().replaceFirst("\\.svg$", "");
        java.util.Set<String> used = new java.util.HashSet<>();
        for (Cct.Type t : cct.types().values()) {
            Cct.Circuit c = cct.circuitOf(t);
            if (c == null) continue;
            String name = (t.name().isEmpty() ? "typ" : t.name()).replaceAll("[^A-Za-z0-9_+-]", "_");
            if (!used.add(name)) name += "_" + t.key().replace(' ', '_');
            Path f = target.resolveSibling(base + "." + name + ".svg");
            emit(SvgExport.toSvg(cct, c), f, out);
            out.println(f);
        }
    }

    private static void info(Cct cct, Path file, PrintStream out) {
        Cct.Circuit c = cct.top();
        out.printf("%s: %d Typen, %d Bauteile, %d Netze, %d Busse%n", file.getFileName(), cct.types().size(),
                c.devices().size(), c.nets().size(), c.buses().size());
        out.println("Typen");
        for (Cct.Type t : cct.types().values()) {
            String pins = t.pins().stream().map(p -> p.name() + (p.isOutput() ? "(aus)" : "")).collect(Collectors.joining(" "));
            out.printf("  [%s] %s%s: %s%n", t.key(), t.name().isEmpty() ? "(ohne Namen)" : t.name(),
                    cct.circuitOf(t) != null ? " (Unterschaltung)" : "", pins);
        }
        out.println("Bauteile");
        for (Cct.Device d : c.devices()) {
            Cct.Type t = cct.typeOf(d);
            out.printf("  #%s%s %s at (%d,%d)%s%n", d.id(), d.name() != null ? " [" + d.name() + "]" : "",
                    t == null ? "?" + d.typeKey() : t.name(), d.x(), d.y(), d.orientation().isEmpty() ? "" : " I" + d.orientation());
        }
        out.println("Netze");
        for (Cct.Net n : c.nets()) {
            String pins = n.pins().stream().map(a -> pinRef(cct, c, a)).collect(Collectors.joining(" "));
            out.printf("  N%s %s: %s%s%n", n.id(), n.name() == null ? "-" : n.name(), pins,
                    n.level() == null ? "" : "  [Pegel " + n.level() + "]");
        }
        if (!c.buses().isEmpty()) out.println("Busse");
        for (Cct.Bus b : c.buses()) {
            String sigs = b.netIds().stream().map(id -> {
                Cct.Net n = c.net(id);
                return n == null || n.name() == null ? "N" + id : n.name();
            }).collect(Collectors.joining(" "));
            out.printf("  B%s %s: %s (%d Breakouts)%n", b.id(), b.name() == null ? "-" : b.name(), sigs, b.pins().size());
        }
    }

    private static String pinRef(Cct cct, Cct.Circuit c, Cct.Attach a) {
        Cct.Device d = c.device(a.device());
        Cct.Type t = d == null ? null : cct.typeOf(d);
        String pin = t != null && a.pin() <= t.pins().size() ? t.pins().get(a.pin() - 1).name() : "p" + a.pin();
        return "#" + a.device() + (d != null && d.name() != null ? "[" + d.name() + "]" : "") + "." + pin;
    }
}
