"""
SlideRemote - application Windows.

Fenêtre qui démarre le serveur, affiche l'adresse, le code PIN, un QR code
de connexion rapide et l'état de PowerPoint en direct.
"""
import os
import queue
import secrets
import sys
import threading
import time
from tkinter import messagebox

import customtkinter as ctk
import pythoncom
import qrcode
from PIL import Image, ImageDraw

import slideremote_server as srv

# ---------------------------------------------------------------- Couleurs
BG = "#0E1014"
CARD = "#171A20"
CARD_2 = "#1E222A"
BORDER = "#262B34"
TEXT = "#F3F4F6"
MUTED = "#8B93A1"
ACCENT = "#F97316"
ACCENT_HOVER = "#EA580C"
GREEN = "#22C55E"
RED = "#EF4444"
BLUE = "#60A5FA"
YELLOW = "#FACC15"

FONT = "Segoe UI"
FONT_BOLD = "Segoe UI Semibold"
MONO = "Cascadia Mono"

ACTION_LABELS = {
    "next": "Diapo suivante",
    "prev": "Diapo précédente",
    "goto": "Aller à la diapo",
    "start": "Diaporama lancé",
    "end": "Diaporama terminé",
    "black": "Écran noir / rallumé",
    "white": "Écran blanc / rallumé",
    "refresh": "Diapos actualisées",
}

MODE_LABELS = {
    "edit": ("Mode édition", BLUE),
    "normal": ("Diaporama en cours", GREEN),
    "paused": ("Diaporama en pause", YELLOW),
    "black": ("Écran noir", YELLOW),
    "white": ("Écran blanc", YELLOW),
    "done": ("Fin du diaporama", MUTED),
}


def resource(name):
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(base, name)


def make_qr(data, size=210):
    qr = qrcode.QRCode(border=2, box_size=10, error_correction=qrcode.constants.ERROR_CORRECT_M)
    qr.add_data(data)
    qr.make(fit=True)
    img = qr.make_image(fill_color="#0E1014", back_color="white").convert("RGB")
    img = img.resize((size, size), Image.NEAREST)
    # coins arrondis
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size - 1, size - 1), radius=18, fill=255)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    return out


class Card(ctk.CTkFrame):
    def __init__(self, master, title=None, **kw):
        super().__init__(master, fg_color=CARD, corner_radius=16, border_width=1, border_color=BORDER, **kw)
        if title:
            ctk.CTkLabel(self, text=title.upper(), text_color=MUTED,
                         font=ctk.CTkFont(FONT_BOLD, 11)).pack(anchor="w", padx=20, pady=(14, 0))


class App(ctk.CTk):
    def __init__(self):
        super().__init__()
        ctk.set_appearance_mode("dark")
        # Ne pas appeler withdraw() ici : customtkinter ne réaffiche alors jamais la fenêtre.
        self.title("SlideRemote")
        self.configure(fg_color=BG)
        self._place_window(920, 850)
        self.minsize(820, 640)
        try:
            self.iconbitmap(resource("slideremote.ico"))
        except Exception:
            pass

        self.cfg = srv.load_config()
        self.port = int(self.cfg["port"])
        srv.Handler.pin = self.cfg["pin"]
        self.events = queue.Queue()
        srv.Handler.event_hook = staticmethod(lambda kind, data: self.events.put((kind, data)))

        try:
            self.httpd = srv.ComHTTPServer(("0.0.0.0", self.port), srv.Handler)
        except OSError:
            messagebox.showerror(
                "SlideRemote",
                f"Le port {self.port} est déjà utilisé.\n\n"
                "SlideRemote est probablement déjà ouvert (regardez dans la barre des tâches).")
            self.destroy()
            sys.exit(1)

        self.stopping = False
        self.ppt_state = None
        self.phone_present = False
        self.last_pres_name = None
        self.ips = srv.lan_ips() or ["Aucun réseau"]
        self.selected_ip = ctk.StringVar(value=self.ips[0])

        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()
        threading.Thread(target=self._monitor_powerpoint, daemon=True).start()

        self._build_ui()
        self._refresh_connection_info()
        self.log("Serveur démarré sur le port %d" % self.port)
        self.protocol("WM_DELETE_WINDOW", self._on_close)
        self.after(300, self._tick)

    def _place_window(self, width, height):
        """Centre la fenêtre dans la zone de travail (hors barre des tâches)."""
        try:
            import ctypes
            from ctypes import wintypes
            rect = wintypes.RECT()
            ctypes.windll.user32.SystemParametersInfoW(0x0030, 0, ctypes.byref(rect), 0)  # SPI_GETWORKAREA
            scale = ctk.ScalingTracker.get_window_scaling(self)
            avail_w = (rect.right - rect.left) / scale
            avail_h = (rect.bottom - rect.top) / scale
            width = int(min(width, avail_w - 40))
            height = int(min(height, avail_h - 60))
            x = rect.left + int((rect.right - rect.left - width * scale) / 2)
            y = rect.top + int((rect.bottom - rect.top - height * scale - 30 * scale) / 2)
            self.geometry(f"{width}x{height}+{max(x, rect.left)}+{max(y, rect.top)}")
        except Exception:
            self.geometry(f"{width}x{height}")

    # ------------------------------------------------------------- Interface
    def _build_ui(self):
        root = ctk.CTkFrame(self, fg_color="transparent")
        root.pack(fill="both", expand=True, padx=24, pady=18)
        root.grid_columnconfigure(0, weight=3)
        root.grid_columnconfigure(1, weight=2)
        root.grid_rowconfigure(3, weight=1)

        # En-tête
        header = ctk.CTkFrame(root, fg_color="transparent")
        header.grid(row=0, column=0, columnspan=2, sticky="ew", pady=(0, 14))
        try:
            logo = Image.open(resource("slideremote_logo.png"))
            self.logo_img = ctk.CTkImage(logo, logo, size=(52, 52))
            ctk.CTkLabel(header, text="", image=self.logo_img).pack(side="left", padx=(0, 14))
        except Exception:
            pass
        titles = ctk.CTkFrame(header, fg_color="transparent")
        titles.pack(side="left")
        ctk.CTkLabel(titles, text="SlideRemote", text_color=TEXT,
                     font=ctk.CTkFont(FONT_BOLD, 26)).pack(anchor="w")
        ctk.CTkLabel(titles, text="Télécommande PowerPoint pour iPhone", text_color=MUTED,
                     font=ctk.CTkFont(FONT, 13)).pack(anchor="w")
        self.server_pill = ctk.CTkLabel(header, text="●  Serveur actif", text_color=GREEN,
                                        fg_color=CARD_2, corner_radius=14, height=30,
                                        font=ctk.CTkFont(FONT_BOLD, 12))
        self.server_pill.pack(side="right", ipadx=12)

        # Carte connexion
        conn = Card(root, "Connexion iPhone")
        conn.grid(row=1, column=0, sticky="nsew", padx=(0, 10), pady=(0, 14))

        ctk.CTkLabel(conn, text="Adresse IP du PC", text_color=MUTED,
                     font=ctk.CTkFont(FONT, 12)).pack(anchor="w", padx=20, pady=(6, 0))
        if len(self.ips) > 1:
            ctk.CTkOptionMenu(conn, values=self.ips, variable=self.selected_ip,
                              command=lambda _: self._refresh_connection_info(),
                              fg_color=CARD_2, button_color=CARD_2, button_hover_color=BORDER,
                              dropdown_fg_color=CARD_2, text_color=TEXT, width=260, height=44,
                              font=ctk.CTkFont(FONT_BOLD, 24),
                              dropdown_font=ctk.CTkFont(FONT, 14)).pack(anchor="w", padx=14, pady=(2, 0))
        else:
            ctk.CTkLabel(conn, textvariable=self.selected_ip, text_color=TEXT,
                         font=ctk.CTkFont(FONT_BOLD, 30)).pack(anchor="w", padx=20)

        row = ctk.CTkFrame(conn, fg_color="transparent")
        row.pack(fill="x", padx=20, pady=(14, 0))
        port_box = ctk.CTkFrame(row, fg_color="transparent")
        port_box.pack(side="left", padx=(0, 40))
        ctk.CTkLabel(port_box, text="Port", text_color=MUTED, font=ctk.CTkFont(FONT, 12)).pack(anchor="w")
        ctk.CTkLabel(port_box, text=str(self.port), text_color=TEXT,
                     font=ctk.CTkFont(FONT_BOLD, 24)).pack(anchor="w")
        pin_box = ctk.CTkFrame(row, fg_color="transparent")
        pin_box.pack(side="left")
        ctk.CTkLabel(pin_box, text="Code PIN", text_color=MUTED, font=ctk.CTkFont(FONT, 12)).pack(anchor="w")
        self.pin_label = ctk.CTkLabel(pin_box, text="", text_color=ACCENT, font=ctk.CTkFont(MONO, 28, "bold"))
        self.pin_label.pack(anchor="w")

        buttons = ctk.CTkFrame(conn, fg_color="transparent")
        buttons.pack(fill="x", padx=20, pady=(16, 0))
        ctk.CTkButton(buttons, text="Copier l'adresse", command=self._copy_address,
                      fg_color=CARD_2, hover_color=BORDER, text_color=TEXT, corner_radius=10,
                      height=36, font=ctk.CTkFont(FONT_BOLD, 13)).pack(side="left", padx=(0, 10))
        ctk.CTkButton(buttons, text="Nouveau code PIN", command=self._new_pin,
                      fg_color=CARD_2, hover_color=BORDER, text_color=TEXT, corner_radius=10,
                      height=36, font=ctk.CTkFont(FONT_BOLD, 13)).pack(side="left")

        ctk.CTkLabel(conn, text="1.  iPhone et PC sur le même Wi-Fi\n"
                                "2.  Scannez le QR code, ou « Rechercher » dans l'app\n"
                                "3.  Saisissez le code PIN si demandé",
                     text_color=MUTED, justify="left", anchor="w",
                     font=ctk.CTkFont(FONT, 12)).pack(anchor="w", padx=20, pady=(12, 16))

        # Carte QR code
        qr_card = Card(root, "Connexion rapide")
        qr_card.grid(row=1, column=1, sticky="nsew", padx=(10, 0), pady=(0, 14))
        self.qr_label = ctk.CTkLabel(qr_card, text="")
        self.qr_label.pack(pady=(10, 6))
        ctk.CTkLabel(qr_card, text="Scannez avec l'appareil photo\nde l'iPhone pour vous connecter",
                     text_color=MUTED, font=ctk.CTkFont(FONT, 12), justify="center").pack(pady=(0, 16))

        # Carte PowerPoint
        ppt = Card(root, "PowerPoint")
        ppt.grid(row=2, column=0, columnspan=2, sticky="ew", pady=(0, 14))
        ppt_row = ctk.CTkFrame(ppt, fg_color="transparent")
        ppt_row.pack(fill="x", padx=20, pady=(2, 0))
        ppt_row.grid_columnconfigure(0, weight=1)

        left = ctk.CTkFrame(ppt_row, fg_color="transparent")
        left.grid(row=0, column=0, sticky="w")
        self.pres_label = ctk.CTkLabel(left, text="…", text_color=TEXT, anchor="w",
                                       font=ctk.CTkFont(FONT_BOLD, 18))
        self.pres_label.pack(anchor="w")
        self.mode_label = ctk.CTkLabel(left, text="", text_color=MUTED, fg_color=CARD_2, corner_radius=10,
                                       height=26, font=ctk.CTkFont(FONT_BOLD, 12))
        self.mode_label.pack(anchor="w", pady=(6, 0), ipadx=10)

        mid = ctk.CTkFrame(ppt_row, fg_color="transparent")
        mid.grid(row=0, column=1, padx=30)
        ctk.CTkLabel(mid, text="Diapositive", text_color=MUTED, font=ctk.CTkFont(FONT, 12)).pack()
        self.slide_label = ctk.CTkLabel(mid, text="– / –", text_color=TEXT, font=ctk.CTkFont(FONT_BOLD, 34))
        self.slide_label.pack()

        right = ctk.CTkFrame(ppt_row, fg_color=CARD_2, corner_radius=12)
        right.grid(row=0, column=2, sticky="e")
        self.phone_dot = ctk.CTkLabel(right, text="●", text_color=MUTED, font=ctk.CTkFont(FONT, 18))
        self.phone_dot.pack(side="left", padx=(14, 6), pady=10, anchor="n")
        phone_txt = ctk.CTkFrame(right, fg_color="transparent")
        phone_txt.pack(side="left", padx=(0, 16), pady=8)
        self.phone_label = ctk.CTkLabel(phone_txt, text="En attente de l'iPhone", text_color=TEXT,
                                        font=ctk.CTkFont(FONT_BOLD, 13), anchor="w")
        self.phone_label.pack(anchor="w")
        self.phone_sub = ctk.CTkLabel(phone_txt, text="Ouvrez l'app et connectez-vous", text_color=MUTED,
                                      font=ctk.CTkFont(FONT, 11), anchor="w")
        self.phone_sub.pack(anchor="w")

        self.progress = ctk.CTkProgressBar(ppt, progress_color=ACCENT, fg_color=CARD_2, height=6, corner_radius=3)
        self.progress.pack(fill="x", padx=20, pady=(10, 14))
        self.progress.set(0)

        # Carte activité
        act = Card(root, "Activité")
        act.grid(row=3, column=0, columnspan=2, sticky="nsew")
        self.log_box = ctk.CTkTextbox(act, fg_color="transparent", text_color="#C9CED6", height=110,
                                      font=ctk.CTkFont(MONO, 12), activate_scrollbars=True, wrap="none")
        self.log_box.pack(fill="both", expand=True, padx=14, pady=(6, 12))
        self.log_box.configure(state="disabled")

        # Pied de page
        ctk.CTkLabel(root, text=f"Laissez cette fenêtre ouverte pendant la présentation  ·  v{srv.VERSION}",
                     text_color=MUTED, font=ctk.CTkFont(FONT, 11)).grid(row=4, column=0, columnspan=2,
                                                                       sticky="w", pady=(10, 0))

    # --------------------------------------------------------------- Actions
    def _refresh_connection_info(self):
        pin = self.cfg["pin"]
        self.pin_label.configure(text=" ".join(pin))
        ip = self.selected_ip.get()
        url = f"slideremote://connect?host={ip}&port={self.port}&pin={pin}"
        qr = make_qr(url, 176)
        self.qr_img = ctk.CTkImage(qr, qr, size=(176, 176))
        self.qr_label.configure(image=self.qr_img)

    def _copy_address(self):
        self.clipboard_clear()
        self.clipboard_append(self.selected_ip.get())
        self.log("Adresse copiée dans le presse-papiers")

    def _new_pin(self):
        if not messagebox.askyesno("Nouveau code PIN",
                                   "Générer un nouveau code PIN ?\nL'iPhone devra se reconnecter avec ce nouveau code."):
            return
        self.cfg["pin"] = f"{secrets.randbelow(10000):04d}"
        srv.Handler.pin = self.cfg["pin"]
        try:
            srv.save_config(self.cfg)
        except OSError:
            pass
        self._refresh_connection_info()
        self.log(f"Nouveau code PIN : {self.cfg['pin']}")

    def log(self, text):
        line = f"{time.strftime('%H:%M:%S')}   {text}\n"
        self.log_box.configure(state="normal")
        self.log_box.insert("1.0", line)
        if int(self.log_box.index("end-1c").split(".")[0]) > 200:
            self.log_box.delete("200.0", "end")
        self.log_box.configure(state="disabled")

    # ------------------------------------------------------ Mises à jour
    def _monitor_powerpoint(self):
        pythoncom.CoInitialize()
        try:
            while not self.stopping:
                try:
                    self.ppt_state = srv.build_state()
                except Exception:
                    self.ppt_state = {"ok": False, "powerpoint": True, "presentation": None, "busy": True}
                time.sleep(1.0)
        finally:
            pythoncom.CoUninitialize()

    def _tick(self):
        # Événements du serveur
        while True:
            try:
                kind, data = self.events.get_nowait()
            except queue.Empty:
                break
            if kind == "command":
                label = ACTION_LABELS.get(data["action"], data["action"])
                self.log(f"{label:<24} →  {data['current']} / {data['total']}")

        # iPhone
        client = srv.Handler.last_client
        present = client["ip"] is not None and time.time() - client["time"] < 4
        if present != self.phone_present:
            self.phone_present = present
            self.log(f"iPhone connecté ({client['ip']})" if present else "iPhone déconnecté")
        if present:
            self.phone_dot.configure(text_color=GREEN)
            self.phone_label.configure(text="iPhone connecté")
            self.phone_sub.configure(text=client["ip"])
        else:
            self.phone_dot.configure(text_color=MUTED)
            self.phone_label.configure(text="En attente de l'iPhone")
            self.phone_sub.configure(text="Ouvrez l'app et connectez-vous")

        # PowerPoint
        st = self.ppt_state
        if st is not None:
            pres = st.get("presentation")
            if not st.get("powerpoint"):
                self.pres_label.configure(text="PowerPoint n'est pas ouvert")
                self.mode_label.configure(text="En attente", text_color=MUTED)
                self.slide_label.configure(text="– / –")
                self.progress.set(0)
            elif st.get("busy"):
                self.mode_label.configure(text="PowerPoint occupé…", text_color=YELLOW)
            elif pres is None:
                self.pres_label.configure(text="Aucune présentation ouverte")
                self.mode_label.configure(text="Ouvrez un fichier", text_color=MUTED)
                self.slide_label.configure(text="– / –")
                self.progress.set(0)
            else:
                name = pres["name"]
                if name != self.last_pres_name:
                    self.last_pres_name = name
                    self.log(f"Présentation : {name}")
                shown = name if len(name) <= 48 else name[:45] + "…"
                self.pres_label.configure(text=shown)
                text, color = MODE_LABELS.get(pres["screen"], ("", MUTED))
                self.mode_label.configure(text=text, text_color=color)
                self.slide_label.configure(text=f"{pres['current']} / {pres['total']}")
                self.progress.set(pres["current"] / pres["total"] if pres["total"] else 0)

        self.after(400, self._tick)

    def _on_close(self):
        self.stopping = True
        threading.Thread(target=self.httpd.shutdown, daemon=True).start()
        self.after(150, self.destroy)


def focus_existing_instance():
    """Si SlideRemote est déjà ouvert, ramène sa fenêtre au premier plan."""
    try:
        import win32con
        import win32gui
        hwnd = win32gui.FindWindow("TkTopLevel", "SlideRemote")
        if not hwnd:
            return False
        win32gui.ShowWindow(hwnd, win32con.SW_SHOW)
        win32gui.ShowWindow(hwnd, win32con.SW_RESTORE)
        try:
            win32gui.SetForegroundWindow(hwnd)
        except Exception:
            pass
        return True
    except Exception:
        return False


def port_in_use(port):
    import socket
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.settimeout(0.5)
        return s.connect_ex(("127.0.0.1", port)) == 0


def main():
    try:
        # Netteté sur les écrans haute résolution
        import ctypes
        ctypes.windll.shcore.SetProcessDpiAwareness(2)
    except Exception:
        pass
    if port_in_use(int(srv.load_config()["port"])) and focus_existing_instance():
        return
    app = App()
    app.mainloop()


if __name__ == "__main__":
    main()
