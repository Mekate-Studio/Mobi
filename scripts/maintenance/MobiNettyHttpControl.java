import java.nio.charset.StandardCharsets;
import io.netty.buffer.Unpooled;
import io.netty.channel.embedded.EmbeddedChannel;
import io.netty.handler.codec.http.DefaultFullHttpRequest;
import io.netty.handler.codec.http.HttpClientCodec;
import io.netty.handler.codec.http.HttpMethod;
import io.netty.handler.codec.http.HttpResponse;
import io.netty.handler.codec.http.HttpVersion;
import io.netty.util.ReferenceCountUtil;

/** Exercises ordinary HTTP client decoding without opening a socket. */
public final class MobiNettyHttpControl {
    public static void main(String[] args) {
        EmbeddedChannel channel = new EmbeddedChannel(new HttpClientCodec());
        try {
            channel.writeOutbound(new DefaultFullHttpRequest(HttpVersion.HTTP_1_1, HttpMethod.GET, "/"));
            channel.writeInbound(Unpooled.copiedBuffer("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n", StandardCharsets.US_ASCII));
            Object decoded = channel.readInbound();
            try {
                if (!(decoded instanceof HttpResponse response) || response.status().code() != 200) {
                    throw new IllegalStateException("ordinary HTTP response was not decoded");
                }
            } finally {
                ReferenceCountUtil.release(decoded);
            }
            System.out.println("mobi-netty-control:HTTP/1.1 200");
        } finally {
            channel.finishAndReleaseAll();
        }
    }
}
