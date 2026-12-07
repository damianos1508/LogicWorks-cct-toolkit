package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

class CctTest {

    @Test
    void typesWithPins() {
        Cct c = Fixtures.load("Halbaddierer.cct");
        assertEquals(List.of("AND-2", "Port In", "Port Out", "XOR-2"),
                c.types().values().stream().map(Cct.Type::name).sorted().toList());
        Cct.Type and = c.types().get("1 1");
        assertEquals("AND-2", and.name());
        assertEquals(List.of("INA", "INB", "OUT"), and.pins().stream().map(Cct.Pin::name).toList());
        assertEquals(List.of(0, 0, 1), and.pins().stream().map(Cct.Pin::code).toList());
        assertTrue(and.pins().get(2).isOutput());
        assertFalse(and.pins().get(0).isOutput());
        assertNull(c.circuitOf(and), "library gate has no inner circuit");
    }

    @Test
    void devicesOfTopCircuit() {
        Cct c = Fixtures.load("Halbaddierer.cct");
        List<Cct.Device> devs = c.top().devices();
        assertEquals(6, devs.size());
        Cct.Device a = devs.get(2);
        assertEquals("3", a.id());
        assertEquals("a", a.name());
        assertEquals("Port In", c.typeOf(a).name());
        assertEquals(-0x64A, a.x());
        assertEquals(-0x302, a.y());
        assertEquals("", a.orientation());
        assertEquals("A", devs.get(4).orientation());
        assertNull(devs.get(0).name());
    }

    @Test
    void netsConnectDevicePins() {
        Cct c = Fixtures.load("Halbaddierer.cct");
        Cct.Net n1 = c.top().nets().getFirst();
        assertEquals("1", n1.id());
        assertNull(n1.name());
        assertEquals(List.of("1.1", "4.1", "2.2"),
                n1.pins().stream().map(p -> p.device() + "." + p.pin()).toList());
        Cct.Attach first = n1.pins().getFirst();
        assertNotNull(first.stub(), "pin stub has absolute coordinates");
        assertFalse(n1.wires().isEmpty());
    }

    @Test
    void namedNetsLevelsAndBuses() {
        Cct c = Fixtures.load("TFF3BitZaehler.cct");
        Cct.Net r = c.top().nets().getFirst();
        assertEquals("2", r.id());
        assertEquals("r", r.name());
        assertEquals(0, r.level());
        assertEquals(1, c.top().nets().get(1).level());
        Cct.Bus bus = c.top().buses().getFirst();
        assertEquals(List.of("r", "u", "q0", "q1", "q2", "clk", "t1", "t2"),
                bus.netIds().stream().map(id -> c.top().net(id).name()).toList());
        assertEquals(17, bus.pins().size());
        assertEquals(new Cct.Segment(0x8C, -0x8C, 0x8C, 0x38E, 1), bus.wires().get(7));
    }

    @Test
    void wireSegmentsCarryJunctionFlags() {
        Cct c = Fixtures.load("TFF3BitZaehler.cct");
        Cct.Segment s = c.top().nets().stream().flatMap(n -> n.wires().stream())
                .filter(w -> (w.flags() & 3) != 0).findFirst().orElseThrow();
        assertTrue(s.x1() <= s.x2() && s.y1() <= s.y2());
    }

    @Test
    void subcircuitTypeHasInnerCircuit() {
        Cct c = Fixtures.load("Volladdierer.cct");
        Cct.Device ha = c.top().devices().getFirst();
        Cct.Type t = c.typeOf(ha);
        assertEquals("HalbAddierer", t.name());
        Cct.Circuit inner = c.circuitOf(t);
        assertNotNull(inner);
        assertEquals(List.of("a", "b", "sum", "carry"), inner.devices().stream()
                .map(Cct.Device::name).filter(n -> n != null).toList());
    }

    @Test
    void editThroughNodesAndWriteBack(@TempDir Path dir) throws Exception {
        Cct c = Fixtures.load("Halbaddierer.cct");
        c.top().devices().get(2).nameNode().setStr("x_in");
        Path out = dir.resolve("out.cct");
        c.write(out);
        Cct again = Cct.read(out);
        assertEquals("x_in", again.top().devices().get(2).name());
        assertEquals(Files.size(Fixtures.path("Halbaddierer.cct")) + 3, Files.size(out));
    }
}
