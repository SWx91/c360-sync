import com.mulesoft.modules.configuration.properties.api.EncryptionAlgorithm;
import com.mulesoft.modules.configuration.properties.api.EncryptionMode;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Base64;

/** เข้ารหัสค่าแบบเดียวกับ <secure-properties:encrypt algorithm="AES" mode="CBC"/> */
public class EncryptProperty {
  public static void main(String[] args) throws Exception {
    if (args.length != 2) {
      System.err.println("usage: EncryptProperty <key 16/24/32 ตัว> <value>");
      System.exit(2);
    }
    var enc = EncryptionAlgorithm.AES.getBuilder().using(EncryptionMode.CBC).forKey(args[0]).build();
    byte[] plain = args[1].getBytes(StandardCharsets.UTF_8);
    byte[] cipher = enc.encrypt(plain);
    if (!Arrays.equals(enc.decrypt(cipher), plain)) throw new IllegalStateException("round-trip failed");
    System.out.println("![" + Base64.getEncoder().encodeToString(cipher) + "]");
  }
}
