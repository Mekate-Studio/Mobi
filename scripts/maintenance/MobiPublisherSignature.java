import java.nio.file.Files;
import java.nio.file.Path;
import java.io.InputStream;
import java.util.HexFormat;
import org.bouncycastle.bcpg.HashAlgorithmTags;
import org.bouncycastle.bcpg.sig.IssuerFingerprint;
import org.bouncycastle.openpgp.PGPPublicKey;
import org.bouncycastle.openpgp.PGPPublicKeyRingCollection;
import org.bouncycastle.openpgp.PGPSignature;
import org.bouncycastle.openpgp.PGPSignatureList;
import org.bouncycastle.openpgp.PGPUtil;
import org.bouncycastle.openpgp.jcajce.JcaPGPObjectFactory;
import org.bouncycastle.openpgp.operator.jcajce.JcaKeyFingerprintCalculator;
import org.bouncycastle.openpgp.operator.jcajce.JcaPGPContentVerifierBuilderProvider;
import org.bouncycastle.jce.provider.BouncyCastleProvider;

class MobiPublisherSignature {
    public static void main(String[] args) throws Exception {
        if (args.length != 1 && args.length != 4) {
            throw new IllegalArgumentException("Expected signature or signature, public key, artifact and pinned fingerprint");
        }
        try (InputStream input = PGPUtil.getDecoderStream(Files.newInputStream(Path.of(args[0])))) {
            JcaPGPObjectFactory objects = new JcaPGPObjectFactory(input);
            Object first = objects.nextObject();
            if (!(first instanceof PGPSignatureList signatures) || signatures.size() != 1 || objects.nextObject() != null) {
                throw new IllegalArgumentException("Expected one detached signature");
            }
            PGPSignature signature = signatures.get(0);
            IssuerFingerprint issuer = signature.getHashedSubPackets().getIssuerFingerprint();
            String fingerprint = issuer == null ? "" : HexFormat.of().withUpperCase().formatHex(issuer.getFingerprint());
            System.out.printf("%016X %d %s %s%n", signature.getKeyID(), signature.getHashAlgorithm(), fingerprint,
                signature.getCreationTime().toInstant());
            if (args.length == 1) {
                return;
            }
            if (!fingerprint.equals(args[3]) || signature.getSignatureType() != PGPSignature.BINARY_DOCUMENT
                || (signature.getHashAlgorithm() != HashAlgorithmTags.SHA256
                    && signature.getHashAlgorithm() != HashAlgorithmTags.SHA384
                    && signature.getHashAlgorithm() != HashAlgorithmTags.SHA512)) {
                throw new IllegalArgumentException("Expected a strong binary signature with the pinned issuer fingerprint");
            }
            try (InputStream keyInput = PGPUtil.getDecoderStream(Files.newInputStream(Path.of(args[1])));
                 InputStream artifact = Files.newInputStream(Path.of(args[2]))) {
                PGPPublicKeyRingCollection keys = new PGPPublicKeyRingCollection(keyInput, new JcaKeyFingerprintCalculator());
                PGPPublicKey key = keys.getPublicKey(signature.getKeyID());
                if (key == null || !HexFormat.of().withUpperCase().formatHex(key.getFingerprint()).equals(fingerprint)) {
                    throw new IllegalArgumentException("Public key fingerprint does not match the official signature");
                }
                signature.init(new JcaPGPContentVerifierBuilderProvider().setProvider(new BouncyCastleProvider()), key);
                byte[] chunk = new byte[65536];
                int count;
                while ((count = artifact.read(chunk)) != -1) {
                    signature.update(chunk, 0, count);
                }
                if (!signature.verify()) {
                    throw new IllegalArgumentException("Publisher signature verification failed");
                }
                System.out.println("verified");
            }
        }
    }
}
