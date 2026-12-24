package lwcct;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Drawing checks that LogicWorks itself does not make: a file can simulate fine and still look wrong. */
public final class Check {
    private Check() {}

    /**
     * Pin stubs whose inner end is not the placed pin point, on all levels. LogicWorks connects through the
     * attach record, so such a wire is electrically fine but ends next to the pin (e.g. at the back of a port
     * symbol when a same-named type variant with the pin on the other side was used).
     * One line per stub: "LEVEL: #ID [NAME] TYPE Pin PIN: x,y statt x,y", LEVEL = "oben" or the subcircuit type.
     */
    public static List<String> stubsOffPin(Cct cct) {
        List<String> findings = new ArrayList<>();
        checkLevel(cct, cct.top(), "oben", findings);
        Set<String> usedNames = new HashSet<>();
        for (Cct.Type type : cct.types().values()) {
            Cct.Circuit inner = cct.circuitOf(type);
            if (inner == null) continue;
            boolean unique = !type.name().isEmpty() && usedNames.add(type.name());
            checkLevel(cct, inner, unique ? type.name() : type.name() + "[" + type.key() + "]", findings);
        }
        return findings;
    }

    private static void checkLevel(Cct cct, Cct.Circuit circuit, String level, List<String> findings) {
        for (Cct.Net net : circuit.nets()) {
            for (Cct.Attach attach : net.pins()) {
                Cct.Device device = circuit.device(attach.device());
                Cct.Type type = device == null ? null : cct.typeOf(device);
                Cct.Pin pin = type == null ? null : type.pin(attach.pin());
                if (pin == null || attach.stub() == null) continue;
                Cct.Point expected = cct.placement(device).apply(pin.x(), pin.y());
                Cct.Point drawn = attach.stub().bodyEnd();
                // 16 bit: parts at the edge wrap around
                if ((short) expected.x() == drawn.x() && (short) expected.y() == drawn.y()) continue;
                findings.add(level + ": #" + device.id() + (device.name() == null ? "" : " [" + device.name() + "]") + " "
                        + type.name() + " Pin " + pin.name() + ": " + expected.x() + "," + expected.y()
                        + " statt " + drawn.x() + "," + drawn.y());
            }
        }
    }
}
