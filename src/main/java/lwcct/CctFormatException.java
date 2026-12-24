package lwcct;

/** Thrown when bytes are not a well-formed LogicWorks circuit file. */
public class CctFormatException extends RuntimeException {
    public CctFormatException(String message) {
        super(message);
    }

    public CctFormatException(String message, int offset) {
        super(message + " (Byte " + offset + ")");
    }
}
