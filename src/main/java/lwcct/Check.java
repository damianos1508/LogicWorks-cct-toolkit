package lwcct;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Drawing checks that LogicWorks itself does not make: a file can simulate fine and still look wrong. */
public final class Check {
    private Check() {}

    /**
     * Pin stubs whose inner end is not the placed pin point, on all levels. LogicWorks connects through the
     * attach record, so such a wire is electrically fine but ends next to the pin (e.g. at the back of a port
     * symbol when a same-named type variant with the pin on the other side was used).
     * One line per stub: "LEVEL: #ID [NAME] TYPE Pin PIN: x,y statt x,y", LEVEL = "oben" or the subcircuit type.
     */
    public static List<String> stubsOffPin(Cct c) {
        Map<String, Cct.Circuit> levels = new LinkedHashMap<>();
        levels.put("oben", c.top());
        for (Cct.Type t : c.types().values()) {
            Cct.Circuit inner = c.circuitOf(t);
            if (inner != null) levels.put(t.name().isEmpty() ? "[" + t.key() + "]" : t.name(), inner);
        }
        List<String> bad = new ArrayList<>();
        levels.forEach((level, ci) -> {
            for (Cct.Net n : ci.nets())
                for (Cct.Attach a : n.pins()) {
                    Cct.Device d = ci.device(a.device());
                    Cct.Type t = d == null ? null : c.typeOf(d);
                    if (t == null || a.stub() == null || a.pin() > t.pins().size()) continue;
                    Cct.Segment s = a.stub();
                    boolean second = (s.flags() & 0x10) != 0;
                    Cct.Pin p = t.pins().get(a.pin() - 1);
                    int[] m = c.placement(d);
                    int x = m[0] * p.x() + m[2] * p.y() + m[4], y = m[1] * p.x() + m[3] * p.y() + m[5];
                    int bx = second ? s.x2() : s.x1(), by = second ? s.y2() : s.y1();
                    if ((short) x != bx || (short) y != by)   // 16 bit: parts at the edge wrap around
                        bad.add(level + ": #" + d.id() + (d.name() == null ? "" : " [" + d.name() + "]") + " " + t.name()
                                + " Pin " + p.name() + ": " + x + "," + y + " statt " + bx + "," + by);
                }
        });
        return bad;
    }
}
