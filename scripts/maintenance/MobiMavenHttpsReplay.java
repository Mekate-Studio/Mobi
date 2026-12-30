import java.io.IOException;
import java.net.ProxySelector;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.time.Duration;
import java.util.HexFormat;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Executor;
import java.util.concurrent.Flow;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLParameters;
import kotlin.coroutines.EmptyCoroutineContext;
import kotlinx.coroutines.BuildersKt;
import org.jetbrains.amper.dependency.resolution.Cache;
import org.jetbrains.amper.dependency.resolution.DependencyFileImpl;
import org.jetbrains.amper.dependency.resolution.HttpClientProvider;
import org.jetbrains.amper.dependency.resolution.MavenDependencyImpl;
import org.jetbrains.amper.dependency.resolution.MavenLocalRepository;
import org.jetbrains.amper.dependency.resolution.MavenRepository;
import org.jetbrains.amper.dependency.resolution.Context;
import org.jetbrains.amper.dependency.resolution.ResolutionPlatform;
import org.jetbrains.amper.dependency.resolution.diagnostics.CollectingDiagnosticReporter;

/** Runs the retained Toolchain resolver in an isolated Maven repository for one pinned JAR. */
public final class MobiMavenHttpsReplay {
    private static final String REPOSITORY = "https://maven-central.storage-download.googleapis.com/maven2";
    private static final String ARTIFACT = "org/jspecify/jspecify/1.0.0/jspecify-1.0.0.jar";
    private static final int SIZE = 3819;
    private static final URI URI_PIN = URI.create(REPOSITORY + "/" + ARTIFACT);

    public static void main(String[] args) throws Exception {
        if (args.length != 2 || !args[1].matches("[0-9a-f]{128}")) throw new IllegalArgumentException("expected cache and pinned SHA-512");
        Path work = Path.of(args[0]).toRealPath();
        Path hosts = Path.of(System.getProperty("jdk.net.hosts.file", "")).toRealPath();
        if (!hosts.equals(work.resolve("maven-hosts")) || !Files.isRegularFile(hosts) || Files.size(hosts) > 4096) {
            throw new IllegalStateException("expected the owned Maven host map");
        }
        System.out.println("routing\t" + HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(hosts))));
        Path repositoryRoot = Files.createDirectory(work.resolve("repository"));
        Path localRoot = Files.createDirectory(work.resolve("empty-maven-local"));
        Path target = repositoryRoot.resolve(ARTIFACT);
        Files.createDirectories(target.getParent());
        Files.writeString(Path.of(target + ".sha512"), args[1]);
        if (Files.exists(target)) throw new IllegalStateException("Maven cache is already populated");
        var repository = new MavenRepository(REPOSITORY, null, null);
        var provider = HttpClientProvider.INSTANCE;
        try (var stock = provider.getHttpClient(); var cache = new Cache()) {
            // Preserve the actual Toolchain client's protocol preference, TLS context and timeout.
            // Use one direct request, with no redirects or proxy, in this bounded replay.
            try (var client = HttpClient.newBuilder().version(stock.version()).sslContext(stock.sslContext())
                .sslParameters(stock.sslParameters()).connectTimeout(stock.connectTimeout().orElseThrow())
                .followRedirects(HttpClient.Redirect.NEVER).proxy(HttpClient.Builder.NO_PROXY).build()) {
                var guarded = new SingleRequestClient(client);
                provider.setClient(guarded);
                try {
                    var context = new Context(cache, settings -> {
                        settings.setRepositories(List.of(repository));
                        settings.setPlatforms(Set.of(ResolutionPlatform.JVM));
                        settings.setVerifyChecksumsLocally(true);
                        settings.setCache(builder -> {
                            builder.setAmperCache$org_jetbrains_amper_dependency_resolution(work);
                            builder.setLocalRepository(new MavenLocalRepository(repositoryRoot));
                            builder.setMavenLocalRepository(new MavenLocalRepository(localRoot));
                            builder.setReadOnlyExternalRepositories(List.of());
                            return kotlin.Unit.INSTANCE;
                        });
                        return kotlin.Unit.INSTANCE;
                    });
                    var dep = new MavenDependencyImpl(context.getSettings(), "org.jspecify", "jspecify", "1.0.0", false);
                    var file = new DependencyFileImpl(dep, "jspecify-1.0.0", "jar", false, false, false, context.getSettings().getFileCache());
                    var report = new CollectingDiagnosticReporter();
                    boolean downloaded = BuildersKt.<Boolean>runBlocking(EmptyCoroutineContext.INSTANCE,
                        (scope, continuation) -> file.download$org_jetbrains_amper_dependency_resolution(context, report, continuation));
                    if (!downloaded || guarded.requests.get() != 1 || !file.getPath().equals(target) || Files.size(target) != SIZE) {
                        throw new IllegalStateException("Toolchain did not store the pinned artifact after one request: " + report.getMessages());
                    }
                    System.out.println("cached\t" + ARTIFACT);
                } finally {
                    provider.setClient(null);
                }
            }
        }
    }

    private static final class SingleRequestClient extends HttpClient {
        private final HttpClient delegate;
        private final AtomicInteger requests = new AtomicInteger();

        SingleRequestClient(HttpClient delegate) { this.delegate = delegate; }

        @Override public <T> CompletableFuture<HttpResponse<T>> sendAsync(HttpRequest request, HttpResponse.BodyHandler<T> body) {
            if (!request.uri().equals(URI_PIN) || !request.method().equals("GET") || request.bodyPublisher().isPresent()
                || request.headers().firstValue("Authorization").isPresent() || requests.incrementAndGet() != 1) {
                return CompletableFuture.failedFuture(new IllegalStateException("unexpected Maven transport request: " + request.method() + " " + request.uri()));
            }
            System.out.println("request\tGET\t" + request.uri());
            return delegate.sendAsync(request, info -> {
                if (info.statusCode() != 200 || !info.headers().allValues("content-length").equals(List.of(Integer.toString(SIZE)))
                    || !info.headers().allValues("content-encoding").isEmpty()) {
                    throw new IllegalStateException("unexpected Maven archive status, size or content encoding");
                }
                return new BoundedSubscriber<>(body.apply(info));
            }).thenApply(response -> {
                var session = response.sslSession().orElseThrow();
                if (!response.uri().equals(URI_PIN) || response.previousResponse().isPresent() || !session.getPeerHost().equals(URI_PIN.getHost())
                    || !Set.of("TLSv1.3", "TLSv1.2").contains(session.getProtocol())) {
                    throw new IllegalStateException("unexpected HTTPS session");
                }
                System.out.printf("response\t%d\t%s\t%s\t%s\t%s%n", response.statusCode(), response.version(),
                    session.getProtocol(), session.getCipherSuite(), session.getPeerHost());
                return response;
            });
        }

        @Override public <T> CompletableFuture<HttpResponse<T>> sendAsync(HttpRequest request, HttpResponse.BodyHandler<T> body,
                                                                           HttpResponse.PushPromiseHandler<T> push) {
            if (push != null) return CompletableFuture.failedFuture(new IllegalStateException("server push is outside the replay"));
            return sendAsync(request, body);
        }

        @Override public <T> HttpResponse<T> send(HttpRequest request, HttpResponse.BodyHandler<T> body) throws IOException {
            throw new IOException("unexpected synchronous Maven request");
        }

        @Override public Optional<java.net.CookieHandler> cookieHandler() { return delegate.cookieHandler(); }
        @Override public Optional<Duration> connectTimeout() { return delegate.connectTimeout(); }
        @Override public Redirect followRedirects() { return delegate.followRedirects(); }
        @Override public Optional<ProxySelector> proxy() { return delegate.proxy(); }
        @Override public SSLContext sslContext() { return delegate.sslContext(); }
        @Override public SSLParameters sslParameters() { return delegate.sslParameters(); }
        @Override public Optional<java.net.Authenticator> authenticator() { return delegate.authenticator(); }
        @Override public Version version() { return delegate.version(); }
        @Override public Optional<Executor> executor() { return delegate.executor(); }
    }

    private static final class BoundedSubscriber<T> implements HttpResponse.BodySubscriber<T> {
        private final HttpResponse.BodySubscriber<T> delegate;
        private Flow.Subscription subscription;
        private long bytes;
        private boolean exceeded;

        BoundedSubscriber(HttpResponse.BodySubscriber<T> delegate) { this.delegate = delegate; }
        @Override public java.util.concurrent.CompletionStage<T> getBody() { return delegate.getBody(); }
        @Override public void onSubscribe(Flow.Subscription value) { subscription = value; delegate.onSubscribe(value); }
        @Override public void onNext(List<ByteBuffer> buffers) {
            if (exceeded) return;
            for (ByteBuffer buffer : buffers) bytes += buffer.remaining();
            if (bytes > SIZE) {
                exceeded = true;
                subscription.cancel();
                delegate.onError(new IOException("Maven archive exceeded its byte limit"));
                return;
            }
            delegate.onNext(buffers);
        }
        @Override public void onError(Throwable error) { if (!exceeded) delegate.onError(error); }
        @Override public void onComplete() {
            if (!exceeded && bytes == SIZE) delegate.onComplete();
            else if (!exceeded) delegate.onError(new IOException("Maven archive was truncated"));
        }
    }
}
