package lwcct;

/** Thrown when bytes are not a well-formed LogicWorks S-expression. */
public class CctFormatException extends RuntimeException {
    public CctFormatException(String message, int offset) {
        super(message + " (Byte " + offset + ")");
    }
}
