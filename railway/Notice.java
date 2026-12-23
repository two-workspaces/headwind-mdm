import com.sun.net.httpserver.HttpServer;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;

/** Shows one page on every address: what stops Headwind MDM from starting, and what to change. */
public class Notice {
    static String esc(String s) {
        return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
    }

    public static void main(String[] a) throws Exception {
        int port = Integer.parseInt(a[0]);
        Path text = Path.of(a[1]);
        HttpServer server = HttpServer.create(new InetSocketAddress(port), 0);
        server.createContext("/", exchange -> {
            String[] parts = Files.readString(text).split("\n", 2);
            String page = "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\">"
                + "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
                + "<meta http-equiv=\"refresh\" content=\"30\"><title>Headwind MDM is not running yet</title>"
                + "<style>body{font:17px/1.55 system-ui,sans-serif;max-width:40rem;margin:12vh auto;padding:0 1.25rem;"
                + "color:#17323d;background:#fff}h1{font-size:1.5rem;line-height:1.25}p{white-space:pre-line}"
                + "small{color:#4b6a76}@media(prefers-color-scheme:dark){body{background:#10191d;color:#dbe8ed}"
                + "small{color:#93acb6}}</style><h1>" + esc(parts[0]) + "</h1><p>"
                + esc(parts.length > 1 ? parts[1].trim() : "") + "</p><small>This page reloads every 30 seconds.</small></html>";
            byte[] body = page.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().set("Content-Type", "text/html; charset=utf-8");
            exchange.getResponseHeaders().set("Cache-Control", "no-store");
            boolean head = exchange.getRequestMethod().equals("HEAD");
            exchange.sendResponseHeaders(200, head ? -1 : body.length);
            if (!head) exchange.getResponseBody().write(body);
            exchange.close();
        });
        server.start();
    }
}
