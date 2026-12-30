import java.security.MessageDigest;
import java.security.Provider;
import java.util.Arrays;

/** Harmless digest control for the Bouncy Castle observer. */
public final class MobiBouncyRuntimeObserver {
    private static final String PROVIDER = "org.bouncycastle.jce.provider.BouncyCastleProvider";

    public static void main(String[] args) throws Exception {
        Provider provider = (Provider) Class.forName(PROVIDER).getConstructor().newInstance();
        byte[] value = { 1, 2, 3 };
        if (!Arrays.equals(MessageDigest.getInstance("SHA-256", provider).digest(value), MessageDigest.getInstance("SHA-256").digest(value))) {
            throw new IllegalStateException("provider digest control failed");
        }
        System.out.println("mobi-bouncy-control:" + provider.getName());
    }
}
