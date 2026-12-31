"""Allowlisted static web routes for the existing Šalina Live HTTP handler."""
from pathlib import Path
from urllib.parse import urlsplit

WEB = Path(__file__).resolve().parent / "salina_web_files"
ROUTES = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/web": ("index.html", "text/html; charset=utf-8"),
    "/web/": ("index.html", "text/html; charset=utf-8"),
    "/salina-web/style.css": ("style.css", "text/css; charset=utf-8"),
    "/salina-web/app.js": ("app.js", "text/javascript; charset=utf-8"),
    "/salina-web/logo.png": ("logo.png", "image/png"),
    "/favicon.ico": ("logo.png", "image/png"),
    "/manifest.webmanifest": ("manifest.webmanifest", "application/manifest+json; charset=utf-8"),
    "/sw.js": ("sw.js", "text/javascript; charset=utf-8"),
    "/salina-web/pwa.js": ("pwa.js", "text/javascript; charset=utf-8"),
    "/salina-web/icon-192.png": ("icon-192.png", "image/png"),
    "/salina-web/icon-512.png": ("icon-512.png", "image/png"),
    "/salina-web/icon-maskable-512.png": ("icon-maskable-512.png", "image/png"),
    "/salina-web/apple-touch-icon.png": ("apple-touch-icon.png", "image/png"),
}

def serve_web(handler):
    """Return False for all preexisting API endpoints, True for web requests."""
    try:
        path = urlsplit(handler.path).path
    except ValueError:
        return False
    route = ROUTES.get(path)
    if route is None:
        return False
    name, mime = route
    try:
        body = (WEB / name).read_bytes()
    except OSError:
        handler.send_error(503, "Web files unavailable")
        return True
    handler.send_response(200)
    handler.send_header("Content-Type", mime)
    handler.send_header("Content-Length", str(len(body)))
    if name == "sw.js":
        handler.send_header("Cache-Control", "no-store")
        handler.send_header("Service-Worker-Allowed", "/")
    else:
        handler.send_header("Cache-Control", "public, max-age=3600" if mime == "image/png" else "no-cache")
    handler.send_header("X-Content-Type-Options", "nosniff")
    handler.send_header("Referrer-Policy", "no-referrer")
    handler.send_header("Permissions-Policy", "geolocation=(self)")
    handler.send_header("Content-Security-Policy", "default-src 'self'; script-src 'self'; worker-src 'self'; manifest-src 'self'; style-src 'self'; img-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'")
    handler.end_headers()
    try:
        handler.wfile.write(body)
    except (BrokenPipeError, ConnectionResetError):
        pass
    return True
