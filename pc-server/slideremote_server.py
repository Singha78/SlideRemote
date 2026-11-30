#!/usr/bin/env python3
"""
SlideRemote - serveur PC.

Pilote PowerPoint (via COM) pour l'application iPhone SlideRemote.
Lancer ce script sur le PC qui projette la présentation, puis se connecter
depuis l'iPhone (même réseau Wi-Fi) avec l'adresse IP et le code PIN affichés.

Dépendance : pywin32  (pip install pywin32)
"""
import json
import os
import secrets
import socket
import sys
import tempfile
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

try:
    import pythoncom
    import pywintypes
    import win32com.client
except ImportError:
    print("Le module pywin32 est manquant. Installez-le avec :  python -m pip install pywin32")
    input("Appuyez sur Entrée pour quitter…")
    sys.exit(1)

VERSION = "1.0"
APP_ID = "SlideRemote"
DEFAULT_PORT = 8765
HERE = os.path.dirname(os.path.abspath(__file__))
CONFIG_DIR = os.path.join(os.environ.get("APPDATA") or HERE, "SlideRemote")
CONFIG_PATH = os.path.join(CONFIG_DIR, "config.json")
LEGACY_CONFIG_PATH = os.path.join(HERE, "slideremote_config.json")

# Constantes PowerPoint
PP_SHOW_RUNNING = 1
PP_SHOW_PAUSED = 2
PP_SHOW_BLACK = 3
PP_SHOW_WHITE = 4
PP_SHOW_DONE = 5
PP_PLACEHOLDER_BODY = 2

IMAGE_TTL = 120  # secondes avant de régénérer une miniature
IMAGE_CACHE = {}  # (chemin, slideID, largeur) -> (timestamp, bytes)

COM_ERRORS = (pywintypes.com_error, AttributeError)


# --------------------------------------------------------------------------
# Configuration (port + PIN persistants)
# --------------------------------------------------------------------------
def load_config():
    cfg = {}
    changed = False
    for path in (CONFIG_PATH, LEGACY_CONFIG_PATH):
        if os.path.exists(path):
            try:
                with open(path, "r", encoding="utf-8") as f:
                    cfg = json.load(f)
                changed = path != CONFIG_PATH
                break
            except (OSError, ValueError):
                cfg = {}
    if not str(cfg.get("pin", "")).isdigit():
        cfg["pin"] = f"{secrets.randbelow(10000):04d}"
        changed = True
    if not isinstance(cfg.get("port"), int):
        cfg["port"] = DEFAULT_PORT
        changed = True
    if changed:
        try:
            save_config(cfg)
        except OSError:
            pass
    return cfg


def lan_ips():
    ips = []
    try:
        # Aucun paquet n'est envoyé : sert uniquement à connaître l'interface par défaut.
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))
        ips.append(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    try:
        for ip in socket.gethostbyname_ex(socket.gethostname())[2]:
            if not ip.startswith("127.") and ip not in ips:
                ips.append(ip)
    except OSError:
        pass
    return ips


# --------------------------------------------------------------------------
# Accès PowerPoint
# --------------------------------------------------------------------------
def clean_text(text):
    if not text:
        return ""
    return str(text).replace("\r\n", "\n").replace("\r", "\n").replace("\x0b", "\n").strip()


def get_app():
    try:
        return win32com.client.GetActiveObject("PowerPoint.Application")
    except pywintypes.com_error:
        return None


def get_context(app):
    """Renvoie (présentation, vue diaporama ou None, en_diaporama)."""
    try:
        if app.SlideShowWindows.Count > 0:
            win = app.SlideShowWindows(1)
            return win.Presentation, win.View, True
    except COM_ERRORS:
        pass
    try:
        if app.Presentations.Count > 0:
            try:
                return app.ActivePresentation, None, False
            except COM_ERRORS:
                return app.Presentations(1), None, False
    except COM_ERRORS:
        pass
    return None, None, False


def normal_view(pres):
    try:
        if pres.Windows.Count > 0:
            return pres.Windows(1).View
    except COM_ERRORS:
        pass
    return None


def current_index(pres, view, in_show):
    """Renvoie (index de la diapo courante, diaporama_terminé)."""
    total = pres.Slides.Count
    if in_show:
        try:
            if view.State == PP_SHOW_DONE:
                return total, True
        except COM_ERRORS:
            pass
        try:
            return view.Slide.SlideIndex, False
        except COM_ERRORS:
            # Écran noir « Fin du diaporama »
            return total, True
    v = normal_view(pres)
    if v is not None:
        try:
            return v.Slide.SlideIndex, False
        except COM_ERRORS:
            pass
    return (1 if total else 0), False


def screen_state(view, in_show, ended):
    if not in_show:
        return "edit"
    if ended:
        return "done"
    try:
        st = view.State
    except COM_ERRORS:
        return "normal"
    return {PP_SHOW_BLACK: "black", PP_SHOW_WHITE: "white", PP_SHOW_PAUSED: "paused"}.get(st, "normal")


def slide_title(slide):
    try:
        if slide.Shapes.HasTitle:
            t = clean_text(slide.Shapes.Title.TextFrame.TextRange.Text)
            if t:
                return t.split("\n")[0][:120]
    except COM_ERRORS:
        pass
    try:
        shapes = slide.Shapes
        for i in range(1, shapes.Count + 1):
            sh = shapes.Item(i)
            try:
                if sh.HasTextFrame and sh.TextFrame.HasText:
                    t = clean_text(sh.TextFrame.TextRange.Text)
                    if t:
                        return t.split("\n")[0][:120]
            except COM_ERRORS:
                continue
    except COM_ERRORS:
        pass
    return ""


def slide_ppt_notes(slide):
    try:
        shapes = slide.NotesPage.Shapes
        for i in range(1, shapes.Count + 1):
            sh = shapes.Item(i)
            try:
                if sh.PlaceholderFormat.Type == PP_PLACEHOLDER_BODY and sh.HasTextFrame:
                    return clean_text(sh.TextFrame.TextRange.Text)
            except COM_ERRORS:
                continue
    except COM_ERRORS:
        pass
    return ""


def build_state():
    app = get_app()
    if app is None:
        return {"ok": True, "powerpoint": False, "presentation": None}
    pres, view, in_show = get_context(app)
    if pres is None:
        return {"ok": True, "powerpoint": True, "presentation": None}
    total = pres.Slides.Count
    current, ended = current_index(pres, view, in_show)
    current_id = None
    if 1 <= current <= total:
        try:
            current_id = pres.Slides(current).SlideID
        except COM_ERRORS:
            pass
    name = pres.Name
    try:
        path = pres.FullName
    except COM_ERRORS:
        path = name
    return {
        "ok": True,
        "powerpoint": True,
        "presentation": {
            "id": name,
            "name": name,
            "total": total,
            "current": current,
            "currentId": current_id,
            "inShow": in_show,
            "screen": screen_state(view, in_show, ended),
            "signature": f"{path}|{total}",
        },
    }


def build_slides():
    app = get_app()
    if app is None:
        raise RuntimeError("PowerPoint n'est pas ouvert sur le PC.")
    pres, _, _ = get_context(app)
    if pres is None:
        raise RuntimeError("Aucune présentation ouverte.")
    slides = []
    coll = pres.Slides
    for i in range(1, coll.Count + 1):
        s = coll.Item(i)
        try:
            hidden = bool(s.SlideShowTransition.Hidden)
        except COM_ERRORS:
            hidden = False
        slides.append({
            "index": i,
            "id": int(s.SlideID),
            "title": slide_title(s),
            "hidden": hidden,
            "pptNotes": slide_ppt_notes(s),
        })
    return {"ok": True, "presentation": pres.Name, "slides": slides}


def export_slide_image(slide_id, width):
    app = get_app()
    if app is None:
        raise RuntimeError("PowerPoint n'est pas ouvert.")
    pres, _, _ = get_context(app)
    if pres is None:
        raise RuntimeError("Aucune présentation ouverte.")
    width = max(120, min(int(width), 1920))
    try:
        path_key = pres.FullName
    except COM_ERRORS:
        path_key = pres.Name
    key = (path_key, slide_id, width)
    cached = IMAGE_CACHE.get(key)
    now = time.time()
    if cached and now - cached[0] < IMAGE_TTL:
        return cached[1]
    slide = pres.Slides.FindBySlideID(slide_id)
    ratio = pres.PageSetup.SlideHeight / pres.PageSetup.SlideWidth
    height = int(round(width * ratio))
    tmp = os.path.join(tempfile.gettempdir(), f"slideremote_{os.getpid()}_{slide_id}.jpg")
    slide.Export(tmp, "JPG", width, height)
    try:
        with open(tmp, "rb") as f:
            data = f.read()
    finally:
        try:
            os.remove(tmp)
        except OSError:
            pass
    if len(IMAGE_CACHE) > 400:
        IMAGE_CACHE.clear()
    IMAGE_CACHE[key] = (now, data)
    return data


def run_command(action, slide=None):
    app = get_app()
    if app is None:
        raise RuntimeError("PowerPoint n'est pas ouvert sur le PC.")

    if action == "refresh":
        IMAGE_CACHE.clear()
        return build_state()

    pres, view, in_show = get_context(app)
    if pres is None:
        raise RuntimeError("Aucune présentation ouverte.")
    total = pres.Slides.Count

    def goto_edit(index):
        v = normal_view(pres)
        if v is not None and total:
            v.GotoSlide(max(1, min(index, total)))

    if action in ("next", "prev"):
        if in_show:
            try:
                if view.State in (PP_SHOW_BLACK, PP_SHOW_WHITE):
                    view.State = PP_SHOW_RUNNING
            except COM_ERRORS:
                pass
            view.Next() if action == "next" else view.Previous()
        else:
            cur, _ = current_index(pres, None, False)
            goto_edit(cur + (1 if action == "next" else -1))

    elif action == "goto":
        if slide is None:
            raise ValueError("Numéro de diapositive manquant.")
        index = max(1, min(int(slide), total))
        if in_show:
            try:
                if view.State in (PP_SHOW_BLACK, PP_SHOW_WHITE):
                    view.State = PP_SHOW_RUNNING
            except COM_ERRORS:
                pass
            view.GotoSlide(index)
        else:
            goto_edit(index)

    elif action == "start":
        start_at = int(slide) if slide else 1
        if not in_show:
            win = pres.SlideShowSettings.Run()
            view = win.View
        if 1 < start_at <= total:
            view.GotoSlide(start_at)

    elif action == "end":
        if in_show:
            view.Exit()

    elif action in ("black", "white"):
        if not in_show:
            raise RuntimeError("Le diaporama n'est pas lancé.")
        target = PP_SHOW_BLACK if action == "black" else PP_SHOW_WHITE
        view.State = PP_SHOW_RUNNING if view.State == target else target

    else:
        raise ValueError(f"Action inconnue : {action}")

    return build_state()


# --------------------------------------------------------------------------
# Serveur HTTP
# --------------------------------------------------------------------------
def _print_event(kind, data):
    if kind == "command" and sys.stdout:
        print(f"  [{time.strftime('%H:%M:%S')}] {data['action']:<8} -> diapo {data['current']}/{data['total']}")


class Handler(BaseHTTPRequestHandler):
    server_version = f"{APP_ID}/{VERSION}"
    timeout = 10
    pin = "0000"
    # Appelé à chaque commande : event_hook("command", {...}) ; remplacé par l'interface graphique.
    event_hook = staticmethod(_print_event)
    # Dernière requête authentifiée : {"ip": ..., "time": ...}
    last_client = {"ip": None, "time": 0.0}

    def log_message(self, fmt, *args):  # journal plus discret
        pass

    def _send_json(self, obj, status=200):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _authorized(self, query):
        given = self.headers.get("X-Pin") or (query.get("pin") or [""])[0]
        return secrets.compare_digest(str(given), str(self.pin))

    def _handle(self, method):
        url = urlparse(self.path)
        query = parse_qs(url.query)
        path = url.path.rstrip("/")

        if path == "/api/info":
            return self._send_json({"app": APP_ID, "version": VERSION, "host": socket.gethostname()})

        if not path.startswith("/api/"):
            return self._send_json({"ok": False, "error": "Introuvable"}, 404)

        if not self._authorized(query):
            return self._send_json({"ok": False, "error": "Code PIN incorrect."}, 401)

        Handler.last_client = {"ip": self.client_address[0], "time": time.time()}
        try:
            if path == "/api/state" and method == "GET":
                return self._send_json(build_state())

            if path == "/api/slides" and method == "GET":
                return self._send_json(build_slides())

            if path == "/api/slide-image" and method == "GET":
                slide_id = int((query.get("id") or ["0"])[0])
                width = int((query.get("w") or ["960"])[0])
                data = export_slide_image(slide_id, width)
                self.send_response(200)
                self.send_header("Content-Type", "image/jpeg")
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(data)
                return

            if path == "/api/command" and method == "POST":
                length = int(self.headers.get("Content-Length") or 0)
                payload = json.loads(self.rfile.read(length) or b"{}") if length else {}
                action = str(payload.get("action", ""))
                state = run_command(action, payload.get("slide"))
                pres = state.get("presentation") or {}
                try:
                    Handler.event_hook("command", {
                        "action": action,
                        "current": pres.get("current", "?"),
                        "total": pres.get("total", "?"),
                        "screen": pres.get("screen"),
                        "ip": self.client_address[0],
                    })
                except Exception:
                    pass
                return self._send_json(state)

            return self._send_json({"ok": False, "error": "Introuvable"}, 404)
        except pywintypes.com_error as e:
            msg = "PowerPoint est occupé ou a refusé la commande."
            try:
                if e.excepinfo and e.excepinfo[2]:
                    msg = str(e.excepinfo[2])
            except Exception:
                pass
            return self._send_json({"ok": False, "error": msg}, 500)
        except (RuntimeError, ValueError) as e:
            return self._send_json({"ok": False, "error": str(e)}, 400)
        except Exception as e:  # noqa: BLE001
            return self._send_json({"ok": False, "error": f"Erreur serveur : {e}"}, 500)

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")


def save_config(cfg):
    os.makedirs(CONFIG_DIR, exist_ok=True)
    with open(CONFIG_PATH, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2)


class ComHTTPServer(HTTPServer):
    """Serveur HTTP qui initialise COM dans son propre thread."""
    allow_reuse_address = False

    def serve_forever(self, poll_interval=0.5):
        pythoncom.CoInitialize()
        try:
            super().serve_forever(poll_interval)
        finally:
            pythoncom.CoUninitialize()


def main():
    if hasattr(sys.stdout, "reconfigure"):
        try:
            sys.stdout.reconfigure(encoding="utf-8")
        except Exception:
            pass
    cfg = load_config()
    port = int(os.environ.get("SLIDEREMOTE_PORT", cfg["port"]))
    Handler.pin = cfg["pin"]

    try:
        httpd = ComHTTPServer(("0.0.0.0", port), Handler)
    except OSError as e:
        print(f"Impossible d'ouvrir le port {port} : {e}")
        input("Appuyez sur Entrée pour quitter…")
        sys.exit(1)

    ips = lan_ips()
    line = "=" * 58
    print(line)
    print(f"  SlideRemote {VERSION} - serveur PowerPoint prêt")
    print(line)
    if ips:
        for ip in ips:
            print(f"  Adresse IP :  {ip}")
    else:
        print("  Adresse IP :  (introuvable - vérifiez votre connexion Wi-Fi)")
    print(f"  Port       :  {port}")
    print(f"  Code PIN   :  {cfg['pin']}")
    print(line)
    print("  Sur l'iPhone : même Wi-Fi que ce PC, puis « Rechercher »")
    print("  ou saisissez l'adresse IP. Ctrl+C pour arrêter.")
    print(f"  (PIN modifiable dans {CONFIG_PATH})")
    print(line)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nArrêt du serveur.")
    finally:
        httpd.server_close()


if __name__ == "__main__":
    main()
