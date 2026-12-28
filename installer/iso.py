"""Reads PSP disc images (plain ISO 9660, 2048-byte sectors) without mounting or changing them. Standard library only."""
import struct
from pathlib import Path, PurePosixPath

SECTOR = 2048


class DiscError(Exception):
    """The image cannot be used; the text is meant for the user."""


class Disc:
    def __init__(self, path):
        self.path = Path(path)
        try:
            self.size = self.path.stat().st_size
            self.file = open(self.path, "rb")
        except OSError as error:
            raise DiscError(f"Cannot open {self.path}: {error.strerror or error}")
        try:
            self._mount()
        except Exception:
            self.file.close()
            raise

    def __enter__(self): return self
    def __exit__(self, *_): self.close()
    def close(self): self.file.close()

    def _mount(self):
        head = self.file.read(4)
        if head in (b"CISO", b"ZISO", b"JISO") or self.path.suffix.lower() in (".cso", ".zso", ".jso"):
            raise DiscError(f"{self.path.name} is a compressed image. Convert it to a plain .iso first.")
        volume = self._at(16 * SECTOR, SECTOR)
        if volume[1:6] != b"CD001" or volume[0] != 1:
            raise DiscError(f"{self.path.name} is not a disc image (.iso).")
        self.sectors = struct.unpack_from("<I", volume, 80)[0]
        if self.sectors * SECTOR > self.size:
            raise DiscError(f"{self.path.name} is incomplete: {self.size:,} of {self.sectors * SECTOR:,} bytes.")
        self.files = {}   # upper-case path -> (path, offset, size)
        root = volume[156:190]
        self._walk(PurePosixPath(""), *self._extent(root), seen=set())

    def _at(self, offset, count):
        self.file.seek(offset)
        data = self.file.read(count)
        if len(data) != count: raise DiscError(f"{self.path.name} is incomplete or damaged.")
        return data

    @staticmethod
    def _extent(record): return struct.unpack_from("<I", record, 2)[0], struct.unpack_from("<I", record, 10)[0]

    def _walk(self, folder, sector, size, seen):
        if sector in seen: return
        seen.add(sector)
        data, at = self._at(sector * SECTOR, size), 0
        while at < size:
            length = data[at]
            if length == 0:   # a record never crosses a sector
                at = (at // SECTOR + 1) * SECTOR
                continue
            record = data[at:at + length]; at += length
            name = record[33:33 + record[32]]
            if name in (b"\0", b"\1"): continue
            name = name.decode("ascii", "strict").split(";")[0]
            if "/" in name or "\\" in name or ":" in name or name in ("", ".", ".."):
                raise DiscError(f"{self.path.name} contains an unsafe file name.")
            start, count = self._extent(record)
            path = folder / name
            if record[25] & 2: self._walk(path, start, count, seen)
            else: self.files[str(path).upper()] = (str(path), start * SECTOR, count)

    def read(self, name):
        entry = self.files.get(str(name).upper())
        if entry is None: raise DiscError(f"{self.path.name} has no {name}.")
        return self._at(entry[1], entry[2])

    def chunks(self, name, count=1 << 20):
        _, offset, left = self.files[str(name).upper()]
        while left:
            part = self._at(offset, min(count, left))
            yield part
            offset += len(part); left -= len(part)

    def disc_id(self):
        try: return self.read("UMD_DATA.BIN").split(b"|")[0].decode("ascii", "replace").strip()
        except DiscError: raise DiscError(f"{self.path.name} is not a PSP game image.")
