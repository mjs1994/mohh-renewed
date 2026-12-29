"""The launcher's window: choose both discs and a folder, see what it will take, build, play."""
import base64, io, json, os, queue, re, shutil, subprocess, sys, threading, time, webbrowser
from pathlib import Path
try:
    import tkinter as tk
    from tkinter import filedialog, messagebox
except ImportError: sys.exit("The window needs Tk (Linux: sudo apt install python3-tk). Or use installer/build.py, which works without a window.")

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build, finished, recipe, update, workspace
from iso import DiscError

NAMES = {"windows": "Windows", "linux": "Linux", "macos": "Mac", "ios": "iPhone / iPad", "android": "Android", "vita": "PS Vita", "switch": "Switch", "server": "Dedicated server"}
TARGETS = [name for name in recipe.TARGETS if name != "ios" or sys.platform == "darwin"]   # Apple's tools exist only there
# GB, rounded up from measured runs: unpacking the discs and building, then each finished game
WORKING, EACH = 12, {"windows": 0.9, "linux": 1.2, "macos": 1.2, "ios": 2.5, "android": 1.2, "vita": 0.4, "switch": 1.2, "server": 0.8}
UNPACKED_TOOLS = 0.4
BREW = ["ffmpeg", "libogg", "libvorbis", "mpg123"]
AFTER = {"ios": "iPhone / iPad: the .ipa has no signature yet. Install it with Sideloadly or AltStore and your Apple ID, or open the xcode folder in Xcode, choose your team under Signing and press Run.",
         "android": "Android: copy the .apk to the phone or tablet and open it there. Allow installing from that app when asked.",
         "vita": "PS Vita: copy the .vpk to the Vita and install it with VitaShell.",
         "switch": "Switch: copy the .nro and the .pck together into a folder under /switch on the SD card.",
         "server": "Dedicated server: see docs/DEDICATED_SERVER.md."}
# Black, bone white, the red rule of the title and the brass of the medals.
BACK, PANEL, LINE, TEXT, MUTED = "#0c0c0b", "#171714", "#3a362a", "#ece7d8", "#97917f"
RED, BRASS, GREEN, BAD = "#a4201c", "#bfa15a", "#9dbb6c", "#e8836a"
FONT = "Segoe UI" if sys.platform == "win32" else "Helvetica"
CINZEL = Path(__file__).resolve().parent / "own/Cinzel.ttf" # SIL Open Font License, own/CINZEL_OFL.txt
drawn = {}


def art(text, size, colour, back, tight=False):
    """A heading set in Cinzel, as a picture: it looks the same on every system without installing the font."""
    key = (text, size, colour, back, tight)
    if key not in drawn:
        try:
            from PIL import Image, ImageDraw, ImageFont
            font = ImageFont.truetype(str(CINZEL), size)
            try: font.set_variation_by_name("Bold")
            except (OSError, ValueError): pass
            left, _, right, _ = font.getbbox(text)
            ascent, descent = font.getmetrics()
            top, bottom = (font.getbbox("H")[1], font.getbbox("H")[3]) if tight else (0, ascent + descent)   # tight: the capitals alone
            picture = Image.new("RGB", (right - left + 4, bottom - top), back)
            ImageDraw.Draw(picture).text((2 - left, -top), text, font=font, fill=colour)
            data = io.BytesIO(); picture.save(data, "PNG")
            drawn[key] = tk.PhotoImage(data=base64.b64encode(data.getvalue()))
        except (ImportError, OSError): drawn[key] = None
    return drawn[key]


def heading(parent, text, size=15, colour=BRASS):
    picture = art(text, size, colour, parent["bg"])
    if picture: return tk.Label(parent, image=picture, bg=parent["bg"], bd=0)
    return label(parent, text, colour, size * 2 // 3, True)


def changelog():
    """CHANGELOG.md as (kind, text): a version's heading, or one change."""
    try: lines = (Path(__file__).with_name("CHANGELOG.md")).read_text(encoding="utf8").splitlines()
    except OSError: return []
    return [("version", "Version " + line[3:]) if line.startswith("## ") else ("item", "•  " + line[2:]) for line in lines if line.startswith(("## ", "- "))]


def version():
    found = re.search(r'config/version="([^"]+)"', (build.ROOT / "project.godot").read_text(encoding="utf8"))
    return found[1] if found else ""


def default_folder():
    """Where the launcher was started from."""
    given = os.environ.get("HEROES_FOLDER")
    if given and "AppTranslocation" not in given: return Path(given)
    if build.ROOT.name == "app": return build.ROOT.parent
    return Path.home()


def brew():
    return next((p for p in ("/opt/homebrew/bin/brew", "/usr/local/bin/brew") if Path(p).is_file()), None)


def settings_file():
    """What was chosen last time, so that building again needs no choosing."""
    if given := os.environ.get("HEROES_SETTINGS"): return Path(given)
    if os.environ.get("RECOMPLAUNCHER") == "1": return build.ROOT.parent / "settings.json"   # nothing outside its folder
    return build.HOME / "HeroesRenewedSettings.json"


def mac_needs():
    """What a Mac lacks for building: [(what, command or None)]."""
    if sys.platform != "darwin": return []
    needs = []
    if subprocess.run(["arch", "-x86_64", "/usr/bin/true"], capture_output=True).returncode:
        needs.append(("Rosetta, from Apple (installing it accepts Apple's licence)", ["softwareupdate", "--install-rosetta", "--agree-to-license"]))
    absent = [name for name in BREW if not Path("/opt/homebrew/opt", name).exists()]
    if absent: needs.append((f"The sound libraries {', '.join(absent)}, from Homebrew", [brew(), "install", *absent] if brew() else None))
    return needs


def label(parent, text="", colour=TEXT, size=10, bold=False, **more):
    return tk.Label(parent, text=text, fg=colour, bg=parent["bg"], font=(FONT, size, "bold" if bold else "normal"), justify="left", anchor="w", **more)


class Button(tk.Label):
    """A flat button. (The system's own buttons keep their colours on a Mac.) The large ones are lettered in Cinzel."""
    def __init__(self, parent, text, command, main=False, size=10, large=False):
        self.command, self.on, self.main, self.large, self.words = command, True, main, large, text
        super().__init__(parent, font=(FONT, size, "bold"), padx=20 if large else 12, pady=8 if large else 5, cursor="hand2", takefocus=True, bd=0)
        self.paint()
        for event in ("<Button-1>", "<Return>", "<space>"): self.bind(event, lambda _: self.command() if self.on else None)
        self.bind("<FocusIn>", lambda _: self.paint(True)); self.bind("<FocusOut>", lambda _: self.paint())

    def paint(self, focus=False):
        if not self.on: fill, ink = PANEL, MUTED
        else: fill, ink = (RED, TEXT) if self.main else (LINE, TEXT)
        picture = art(self.words.upper(), 17, ink, fill) if self.large else None
        self.config(image=picture or "", text=self.words, bg=fill, fg=ink, highlightthickness=1,
                    highlightbackground=BRASS if focus else LINE, highlightcolor=BRASS)

    def rename(self, text):
        self.words = text; self.paint()

    def enable(self, on):
        self.on = bool(on); self.config(cursor="hand2" if on else "arrow"); self.paint()


def tick(parent, text, variable, command):
    return tk.Checkbutton(parent, text=text, variable=variable, command=command, bg=parent["bg"], fg=TEXT, selectcolor=BACK, activebackground=parent["bg"],
                          activeforeground=BRASS, disabledforeground=MUTED, font=(FONT, 10), anchor="w", highlightthickness=0, bd=0)


class Window(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("Medal of Honor: Heroes Renewed - launcher")
        self.configure(bg=BACK); self.minsize(1040, 680)
        self.ready_to_save, self.saved = False, None
        self.news, self.running, self.job, self.mark_now = queue.Queue(), None, None, finished.fingerprint()
        self.shares, self.item, self.plan, self.spent = [0, 0], None, 0, 0
        own = Path(__file__).resolve().parent / "own"
        try:
            if sys.platform == "win32": self.iconbitmap(default=str(own / "launcher.ico"))
            else:
                self.icon = tk.PhotoImage(file=str(own / "launcher.png")); self.iconphoto(True, self.icon)
        except tk.TclError: pass

        head = tk.Frame(self, bg=BACK, pady=12); head.pack(fill="x")
        title = tk.Frame(head, bg=BACK); title.pack()
        for text, colour in (("MEDAL OF HONOR:", TEXT), ("HEROES RENEWED", BRASS)):
            picture = art(text, 30, colour, BACK, True)
            (tk.Label(title, image=picture, bg=BACK, bd=0) if picture else label(title, text, colour, 20, True)).pack(side="left", padx=6)
        title.update_idletasks()
        tk.Frame(head, bg=RED, height=2, width=title.winfo_reqwidth() - 12).pack(pady=(5, 4))
        label(head, f"Launcher{' · version ' + version() if version() else ''}", MUTED, 8).pack()
        bar = tk.Frame(self, bg=BACK); bar.pack(pady=(0, 2))
        tk.Frame(self, bg=LINE, height=1).pack(fill="x")

        # Below the pages, whichever is open: what is happening, and the two things one can do.
        foot = tk.Frame(self, bg=PANEL, padx=20, pady=10); foot.pack(side="bottom", fill="x")
        tk.Frame(self, bg=RED, height=2).pack(side="bottom", fill="x")
        actions = tk.Frame(foot, bg=PANEL); actions.pack(side="right", padx=(20, 0))
        self.button = Button(actions, "Build", self.act, True, large=True); self.button.config(width=150); self.button.pack()
        words = tk.Frame(foot, bg=PANEL); words.pack(side="left", fill="x", expand=True)
        self.state_text = label(words, "", MUTED, 9, wraplength=760); self.state_text.pack(anchor="w")
        self.meters = tk.Frame(words, bg=PANEL); self.meters.columnconfigure(1, weight=1)
        self.rows = []
        for row in range(2):
            name = label(self.meters, "", MUTED, 8, width=42); name.grid(row=row, column=0, sticky="w")
            gauge = tk.Canvas(self.meters, height=6, bg=LINE, highlightthickness=0); gauge.grid(row=row, column=1, sticky="ew", padx=8)
            percent = label(self.meters, "", MUTED, 8, width=5); percent.grid(row=row, column=2, sticky="e")
            gauge.bind("<Configure>", lambda _: self.draw())   # it changes width when the button or the text does
            self.rows.append((name, gauge, percent))

        stack = tk.Frame(self, bg=BACK, padx=20, pady=12); stack.pack(fill="both", expand=True)
        stack.rowconfigure(0, weight=1); stack.columnconfigure(0, weight=1)
        self.pages, self.tabs = {}, {}
        for name in ("Game", "Manage", "Log", "Changelog"):
            self.pages[name] = tk.Frame(stack, bg=BACK); self.pages[name].grid(row=0, column=0, sticky="nsew")
            tab = tk.Frame(bar, bg=BACK, cursor="hand2", takefocus=True); tab.pack(side="left", padx=22)
            words = tk.Label(tab, bg=BACK, bd=0, font=(FONT, 11, "bold")); words.pack(pady=(4, 2))
            line = tk.Frame(tab, bg=BACK, height=3); line.pack(fill="x")
            for widget in (tab, words):
                for event in ("<Button-1>", "<Return>", "<space>"): widget.bind(event, lambda _, n=name: self.page(n))
            self.tabs[name] = (words, line)

        self.images, self.disc_states = [], []
        game = self.pages["Game"]
        game.columnconfigure(0, weight=3); game.columnconfigure(1, weight=2)
        left, right = tk.Frame(game, bg=BACK), tk.Frame(game, bg=BACK)
        left.grid(row=0, column=0, sticky="new", padx=(0, 12)); right.grid(row=0, column=1, sticky="new")
        discs = self.section(left, "Your discs")
        for row, (disc, info) in enumerate(workspace.GAMES.items()):
            label(discs, info[0], TEXT, 10, True).grid(row=row * 2, column=0, sticky="w")
            state = label(discs, "", MUTED, 9); state.grid(row=row * 2, column=1, sticky="e"); self.disc_states.append(state)
            value = self.entry(discs, "", row * 2 + 1, 2)
            Button(discs, "Choose a disc...", lambda v=value: self.choose(v), size=9).grid(row=row * 2 + 1, column=2, padx=(8, 0), pady=(2, 8), sticky="ew")
            self.images.append(value)
        label(discs, "Build Location", TEXT, 10, True).grid(row=4, column=0, sticky="w")
        self.place = self.entry(discs, str(default_folder()), 5, 2)
        Button(discs, "Choose a folder...", lambda: self.choose_place(self.place), size=9).grid(row=5, column=2, padx=(8, 0), pady=2, sticky="ew")
        discs.columnconfigure(1, weight=1)

        ticks = self.section(left, "Build for")
        self.targets = {name: tk.BooleanVar(value=name == finished.OWN) for name in TARGETS}
        self.android = build.android_problem()
        for i, (name, value) in enumerate(self.targets.items()):
            box = tick(ticks, NAMES[name], value, self.check); box.grid(row=i // 4, column=i % 4, sticky="w", padx=(0, 18))
            if name == "android" and self.android: box.config(state="disabled"); value.set(False)
        if "android" in self.targets and self.android: label(ticks, self.android, MUTED, 8, wraplength=540).grid(row=3, column=0, columnspan=4, sticky="w")

        ready = self.section(right, "Ready to play")
        self.marks = []
        for row, text in enumerate(("Your discs", "Download the tools", "Unpack the discs and make the game", "Build for your systems")):
            sign = label(ready, "○", MUTED, 12, True, width=2); sign.grid(row=row * 2, column=0, sticky="nw")
            label(ready, text, TEXT, 10, wraplength=280).grid(row=row * 2, column=1, sticky="w")
            note = label(ready, "", MUTED, 8); note.grid(row=row * 2 + 1, column=1, sticky="w", pady=(0, 8)); self.marks.append((sign, note))
        ready.columnconfigure(1, weight=1)

        manage = self.pages["Manage"]
        box = self.section(manage, "What this will take")
        self.cost = label(box, "", TEXT, 10, wraplength=900); self.cost.pack(anchor="w")
        self.keep = tk.BooleanVar(value=False)
        tick(box, "Keep the working files afterwards (building again is faster)", self.keep, self.check).pack(anchor="w", pady=(8, 0))
        box = self.section(manage, "Files")
        row = tk.Frame(box, bg=PANEL); row.pack(fill="x")
        self.files = Button(row, "Show the game files", lambda: finished.show(self.save() / finished.GAMES)); self.files.pack(side="left")
        self.clean = Button(row, "Remove what the launcher added...", self.remove); self.clean.pack(side="left", padx=10)
        label(box, "It holds no files of the original games. Please do not share the finished game: it contains the original's files. Share this launcher instead.", MUTED, 9, wraplength=900).pack(anchor="w", pady=(10, 0))
        self.mac = self.section(manage, "This Mac needs first")

        self.log = tk.Text(self.pages["Log"], bg=PANEL, fg=TEXT, insertbackground=TEXT, state="disabled", wrap="word", bd=0, padx=10, pady=8, font=("Consolas" if sys.platform == "win32" else "Menlo", 9))
        self.log.pack(fill="both", expand=True)

        self.changes = tk.Text(self.pages["Changelog"], bg=PANEL, fg=TEXT, bd=0, padx=18, pady=12, wrap="word", font=(FONT, 10))
        self.changes.pack(fill="both", expand=True)
        self.changes.tag_configure("version", font=(FONT, 12, "bold"), foreground=BRASS, spacing1=10, spacing3=4)
        self.changes.tag_configure("item", lmargin1=8, lmargin2=20, spacing3=2)
        for line in changelog():
            self.changes.insert("end", line[1] + "\n", line[0])
        self.changes.config(state="disabled")

        Button(self, "Check for updates", self.look_for_update, size=9).place(relx=1.0, x=-20, y=18, anchor="ne")
        Button(self, "Join the Discord", lambda: webbrowser.open("https://discord.gg/ve36VS72Tv"), size=9).place(x=20, y=18, anchor="nw")
        self.protocol("WM_DELETE_WINDOW", self.leave)
        self.needs = []; self.look_at_mac()
        self.recall(); self.ready_to_save = True
        self.page("Manage" if self.needs else "Game"); self.check(); self.after(150, self.listen)

    def recall(self):
        try: kept = json.loads(settings_file().read_text(encoding="utf8"))
        except (OSError, ValueError): return
        for value, path in zip(self.images, kept.get("discs", [])): value.set(path)
        if kept.get("location"): self.place.set(kept["location"])
        for name, value in self.targets.items():
            if "targets" in kept: value.set(name in kept["targets"] and not (name == "android" and bool(self.android)))
        self.keep.set(bool(kept.get("keep")))

    def remember(self):
        now = json.dumps({"discs": [v.get().strip() for v in self.images], "location": self.place.get().strip(), "targets": self.chosen(), "keep": self.keep.get()})
        if now == self.saved: return
        try:
            settings_file().parent.mkdir(parents=True, exist_ok=True)
            settings_file().write_text(now, encoding="utf8"); self.saved = now
        except OSError: pass

    def look_for_update(self):
        def work():
            newer, said = update.check(version())
            self.news.put(("update", (newer, said)))
        threading.Thread(target=work, daemon=True).start()

    def section(self, page, title):
        outer = tk.Frame(page, bg=PANEL, padx=16, pady=10, highlightthickness=1, highlightbackground=LINE); outer.pack(fill="x", pady=(0, 10))
        heading(outer, title.upper(), 15).pack(anchor="w")
        tk.Frame(outer, bg=LINE, height=1).pack(fill="x", pady=(2, 8))
        inner = tk.Frame(outer, bg=PANEL); inner.pack(fill="x")
        inner.outer = outer
        return inner

    def entry(self, parent, start, row, span):
        value = tk.StringVar(value=start); value.trace_add("write", lambda *_: self.check() if hasattr(self, "clean") else None)
        tk.Entry(parent, textvariable=value, bg=BACK, fg=TEXT, insertbackground=TEXT, relief="flat", font=(FONT, 9), highlightthickness=1,
                 highlightbackground=LINE, highlightcolor=BRASS).grid(row=row, column=0, columnspan=span, sticky="ew", ipady=4)
        return value

    def page(self, name):
        self.pages[name].tkraise()
        for other, (words, line) in self.tabs.items():
            picture = art(other.upper(), 16, TEXT if other == name else MUTED, BACK)
            words.config(image=picture or "", text=other, fg=TEXT if other == name else MUTED)
            line.config(bg=RED if other == name else BACK)

    def choose(self, value):
        if name := filedialog.askopenfilename(filetypes=[("PSP disc image", "*.iso")]): value.set(name)

    def choose_place(self, value):
        if name := filedialog.askdirectory(initialdir=value.get() or None): value.set(str(Path(name)))

    def save(self): return Path(self.place.get().strip())

    def chosen(self): return [n for n, v in self.targets.items() if v.get()]

    # what it takes

    def space(self, targets):
        working = WORKING
        if (finished.work_folder(self.save()) / workspace.GAME_FILES).is_dir(): working -= 3
        return working + sum(EACH[t] for t in targets)

    def summary(self):
        targets = self.chosen()
        fetch = build.downloads(targets)
        total = sum(size for _, size in fetch)
        lines = []
        if fetch:
            lines.append(f"Downloads {total / 1e9:.1f} GB of tools from their makers: " + ", ".join(f"{name} {size / 1e6:.0f} MB" for name, size in fetch) + ".")
            lines.append(f"They are kept in {build.TOOLS} (about {UNPACKED_TOOLS + total / 1e9:.1f} GB with what they unpack to).")
        else: lines.append("Nothing needs downloading.")
        size = sum(EACH[t] for t in targets)
        lines.append(f"Needs about {self.space(targets):.0f} GB free while building. The finished game takes about {size:.1f} GB" + (", and the working files stay." if self.keep.get() else "; the working files are removed."))
        if self.place.get().strip():
            work = finished.work_folder(self.save())
            if work.parent.name != finished.GAMES: lines.append(f"That folder's path is too long for Windows to build in, so the working files go in {work}.")
        return "\n".join(lines)

    def disc_status(self):
        """One (text, colour) per disc box, then whether the pair is good."""
        result, seen = [], []
        for value, game in zip(self.images, workspace.GAMES):
            path = value.get().strip()
            if not path: result.append(("not chosen", MUTED)); continue
            try:
                from iso import Disc
                with Disc(path) as disc: name = disc.disc_id()
                seen.append(name)
                result.append(("US disc found", GREEN) if name == game else (f"this is {name or 'an unknown disc'}", BAD))
            except (DiscError, OSError): result.append(("not a disc image", BAD))
        return result

    def problem(self):
        paths = [v.get().strip() for v in self.images]
        if not all(paths): return "Choose both discs."
        try: workspace.identify(paths)
        except (DiscError, OSError) as error: return str(error)
        if not self.place.get().strip() or not self.save().is_absolute(): return "Choose a build location."
        near = next((p for p in (self.save(), *self.save().parents) if p.exists()), None)
        if near is None: return "That drive does not exist."
        if not os.access(near, os.W_OK): return "That folder cannot be written to. Choose another."
        if not finished.usable(finished.work_folder(self.save())): return f"{finished.work_folder(self.save())} holds other things. Choose another folder."
        if not self.chosen(): return "Tick at least one system."
        free = shutil.disk_usage(near).free / 1e9
        if free < self.space(self.chosen()): return f"Not enough room there: {free:.0f} GB free."
        if self.needs: return "Install what this Mac needs first (Manage tab)."
        return ""

    def mark(self, row, state, note=""):
        sign, text = self.marks[row]
        sign.config(text={"done": "✔", "now": "▶", "todo": "○"}[state], fg={"done": GREEN, "now": BRASS, "todo": MUTED}[state])
        text.config(text=note)

    def check(self):
        if self.saved is not None or self.ready_to_save: self.remember()
        problem = self.problem()
        self.cost.config(text=self.summary())
        busy = bool(self.running)
        states = self.disc_status()
        for widget, (text, colour) in zip(self.disc_states, states): widget.config(text=text, fg=colour)
        saved = bool(self.place.get().strip()) and self.save().is_absolute()
        playable = saved and finished.playable(self.save())
        ready = bool(playable and finished.built(self.save(), self.chosen(), self.mark_now))
        if not busy:
            good = all(colour == GREEN for _, colour in states)
            self.mark(0, "done" if good or ready else "todo", "both US discs" if good else "")
            fetch = build.downloads(self.chosen())
            self.mark(1, "todo" if fetch else "done", f"{sum(s for _, s in fetch) / 1e9:.1f} GB to fetch" if fetch else "already here")
            for row in (2, 3): self.mark(row, "done" if ready else "todo")
            self.state_text.config(text="Ready to play." if ready else problem or "Ready to build.", fg=BAD if problem and not ready else MUTED)
        self.playing = ready
        self.button.rename("Play" if ready else "Build")
        self.button.enable(not busy and (ready or not problem))
        self.files.enable(saved and (self.save() / finished.GAMES).is_dir())
        self.clean.enable(not busy)

    def act(self):
        if self.playing: finished.play(self.save())
        else: self.start()

    # progress: one bar for the part being done, one for the whole

    def meter(self, kind, *values):
        if kind == "plan": self.plan = values[0]
        elif kind == "start":
            if self.item: self.spent += self.item["seconds"]
            name, seconds, timed = values
            self.item = {"name": name, "seconds": seconds, "timed": timed, "part": 0, "began": time.monotonic()}
        elif self.item: self.item["part"] = values[0]

    def advance(self):
        if not self.item: return
        share = self.item["part"]
        if self.item["timed"]: share = max(share, min(0.95, (time.monotonic() - self.item["began"]) / self.item["seconds"]))
        total = max(self.plan, self.spent + self.item["seconds"])
        self.shares = [share, max(self.shares[1], min(0.99, (self.spent + share * self.item["seconds"]) / total))]
        self.draw()

    def draw(self):
        for share, name, (words, bar, percent) in zip(self.shares, (self.item["name"] if self.item else "", "Overall"), self.rows):
            words.config(text=name); percent.config(text=f"{int(share * 100)}%")
            bar.delete("all"); bar.create_rectangle(0, 0, round(bar.winfo_width() * share), 8, fill=RED, width=0)

    # Mac

    def look_at_mac(self):
        self.needs = mac_needs()
        for child in self.mac.winfo_children(): child.destroy()
        if not self.needs: return self.mac.outer.pack_forget()
        self.mac.outer.pack(fill="x", pady=(0, 10))
        for text, command in self.needs:
            row = tk.Frame(self.mac, bg=PANEL); row.pack(fill="x", pady=2)
            label(row, text, wraplength=420).pack(side="left")
            if command: Button(row, "Install", lambda c=command: self.install(c), size=9).pack(side="right")
            else:
                Button(row, "Get Homebrew", lambda: webbrowser.open("https://brew.sh"), size=9).pack(side="right")
                Button(row, "Check again", lambda: (self.look_at_mac(), self.check()), size=9).pack(side="right", padx=4)

    def install(self, command):
        def work():
            try:
                job = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
                for line in job.stdout: self.news.put(("note", line.rstrip()))
                self.news.put(("mac", "Installed." if not job.wait() else "That did not work; see the log."))
            except OSError as error: self.news.put(("mac", str(error)))
        self.page("Log"); self.begin(work)

    # building

    def begin(self, work):
        self.running = threading.Thread(target=work, daemon=True); self.check(); self.running.start()

    def start(self):
        images, targets = [v.get().strip() for v in self.images], self.chosen()
        save, keep = self.save(), self.keep.get()
        if not messagebox.askokcancel("Build?", self.summary() + "\n\nThe game goes in " + str(save / finished.GAMES) + ".\nBuilding takes about 15 minutes, longer while downloading."): return
        def work():
            def meter(*values): self.news.put(("meter", values))
            try:
                folder = finished.work_folder(save)
                finished.mark(folder)
                self.job = job = build.Build(folder, lambda text: self.news.put(("say", text)), targets, meter)
                job.prepare(images); job.assets(); job.games_for(targets)
                meter("start", "Finishing up", build.FINISHING, True)
                finished.collect(job.project, save, targets)
                finished.stamp(save, targets, self.mark_now)
                if not keep:
                    self.news.put(("note", "Removing the working files"))
                    finished.remove_work(folder)
                self.news.put(("done", "\n".join(["Finished. The game is in " + str(save / finished.GAMES)] + [AFTER[t] for t in targets if t in AFTER])))
            except Exception as error: self.news.put(("failed", str(error)))
        self.shares, self.item, self.plan, self.spent = [0, 0], None, 0, 0
        self.meters.pack(fill="x", pady=(4, 0))
        self.mark(1, "now"); self.mark(2, "todo"); self.mark(3, "todo")
        self.state_text.config(text="Getting the tools...", fg=MUTED)
        self.begin(work)

    def follow(self, text):
        """The checklist follows the build's own report."""
        if text.startswith("Unpacking and checking"): self.mark(1, "done"); self.mark(2, "now")
        elif found := re.match(r"\[(\d+)/(\d+)\] (.*?):", text):
            if found[1] == found[2]: self.mark(2, "done"); self.mark(3, "now")
        self.state_text.config(text=text, fg=MUTED)

    def remove(self):
        """The downloaded tools and any working files. The finished game stays."""
        places = [build.TOOLS]
        if self.place.get().strip() and self.save().is_absolute():
            work = finished.work_folder(self.save())
            if (work / finished.MARK).is_file(): places.append(work)
        own = build.ROOT.parent if build.ROOT.parent.name == "HeroesRenewedInstaller" else None   # the Mac's copy of this launcher
        if own: places.append(own)
        places = [p for p in places if p.exists()]
        if not places: return messagebox.showinfo("Nothing to remove", "There are no downloaded tools or working files. The finished game is yours to delete.")
        listed = "\n".join(f"{p}  ({finished.size(p) / 1e9:.1f} GB)" for p in places)
        extra = "\n\nRosetta and Homebrew stay. To remove the libraries: brew uninstall " + " ".join(BREW) if sys.platform == "darwin" else ""
        if not messagebox.askokcancel("Remove?", "These folders will be deleted:\n\n" + listed + "\n\nThe finished game stays." + extra): return
        def work():
            try:
                for place in places: finished.remove(place)
                self.news.put(("end", "Removed." + (" Close this window; the app copies itself again if opened." if own else "")))
            except OSError as error: self.news.put(("end", str(error)))
        self.begin(work)

    def leave(self):
        if self.running and not messagebox.askyesno("Stop?", "Work is still going on. Stop and close?"): return
        if self.job: self.job.cancel()
        self.destroy()

    def listen(self):
        while not self.news.empty():
            kind, text = self.news.get()
            if kind == "meter": self.meter(*text); continue
            if kind == "update":
                newer, said = text
                if newer and messagebox.askyesno("Update", said + "\n\nOpen the download page? Your settings and your game stay."): webbrowser.open(update.PAGE)
                elif not newer: messagebox.showinfo("Updates", said)
                continue
            if kind == "say": self.follow(text)
            self.log.config(state="normal"); self.log.insert("end", text + "\n"); self.log.see("end"); self.log.config(state="disabled")
            if kind in ("done", "end", "mac", "failed"):
                self.running = None
                if kind == "done": self.item, self.shares = {"name": "Finished"}, [1, 1]; self.draw()
                elif kind == "mac": self.look_at_mac()
                if kind != "done": self.meters.pack_forget()
                self.check()
                if kind in ("done", "failed", "end"): self.state_text.config(text=text, fg=BAD if kind == "failed" else GREEN)
                if kind == "failed": self.page("Log")
        if self.running and self.item: self.advance()
        self.after(150, self.listen)


if __name__ == "__main__":
    if sys.platform == "win32":   # its own place on the taskbar, with our icon rather than Python's
        import ctypes
        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("HeroesRenewed.Launcher")
    Window().mainloop()
