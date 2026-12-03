"""L'archivio condiviso di FlowBridge: una copia muta della cartella diario, piu' la coda
dell'audio delle riunioni dell'iPhone che il Mac trascrive.

Il formato delle voci e le regole (un file per voce, mai riscritto, lapidi) sono quelli di
CONTRATTO-DIARIO.md in trascrittore-auto; audio e sidecar seguono CONTRATTO-CANALE.md.
Il server non legge i contenuti: li conserva e li elenca.

  PUT /voci/<uuid>.json                 crea una voce (409 se c'e' gia' o ha la lapide)
  PUT /voci/<uuid>.cancellata.json      crea la lapide e toglie la voce
  GET /voci?dopo=<cursore>              voci e lapidi arrivate dopo il cursore, a pagine
  PUT /audio/<sha256>.aac               l'audio, solo se lo sha256 torna (409 se c'e' gia')
  PUT /audio/<sha256>.rec.json          il sidecar, solo dopo il suo audio
  GET /audio?dopo=<cursore>             i nomi arrivati dopo il cursore
  GET /audio/<nome>                     un file
  DELETE /audio/<sha256>.aac            audio e sidecar, quando il testo e' salito
"""

import hashlib
import hmac
import json
import os
import re
import shutil
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

MAX_VOCE_BYTES = 2 * 1024 * 1024  # una riunione di 72 minuti e' circa 80 KB di testo
MAX_AUDIO_BYTES = 80 * 1024 * 1024  # due ore di AAC a 64 kbps sono circa 60 MB
MAX_SIDECAR_BYTES = 64 * 1024
CHUNK = 1024 * 1024
PAGE_SIZE = 200
LOG_NAME = "elenco.txt"  # i nomi dei file in ordine di arrivo: la riga e' il cursore
UUID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
VOCE_RE = re.compile(rf"^/voci/({UUID})(\.cancellata)?\.json$")
AUDIO_RE = re.compile(r"^/audio/([0-9a-f]{64})(\.aac|\.rec\.json)$")


class Folder:
    """Una cartella con l'elenco dei file nell'ordine in cui sono arrivati."""

    def __init__(self, path: Path):
        self.path = path
        self.path.mkdir(parents=True, exist_ok=True)
        self.log = path / LOG_NAME
        self.log.touch()
        self.lock = threading.Lock()
        # Un arresto fra la scrittura del file e la riga nell'elenco lo lascerebbe invisibile
        # per sempre (il client riceve 409 e non lo rimanda): all'avvio si rimette in coda.
        listed = set(self.log.read_text().splitlines())
        missing = sorted(p.name for p in path.iterdir()
                         if p.name != LOG_NAME and p.name not in listed)
        with self.log.open("a") as f:
            f.writelines(name + "\n" for name in missing)

    def create(self, name: str, source: Path) -> bool:
        """Mette `source` al posto di `name` solo se `name` non c'e': mai una riscrittura."""
        try:
            os.link(source, self.path / name)  # atomico ed esclusivo, come RENAME_EXCL
        except FileExistsError:
            return False
        with self.lock, self.log.open("a") as f:
            f.write(name + "\n")
        return True

    def since(self, cursor: int) -> tuple:
        names = self.log.read_text().splitlines()
        end = min(cursor + PAGE_SIZE, len(names))
        page = [n for n in names[cursor:end] if (self.path / n).exists()]
        return page, end, end < len(names)


class Archive:
    def __init__(self, root: Path):
        self.voci = Folder(root / "diario")
        self.audio = Folder(root / "audio")
        self.tmp = root / "tmp"  # sullo stesso volume: os.link non attraversa i dischi
        self.tmp.mkdir(exist_ok=True)
        for leftover in self.tmp.iterdir():  # corpi di invii caduti a meta' prima di un arresto
            leftover.unlink()


def make_handler(archive: Archive, token: str):
    class Handler(BaseHTTPRequestHandler):
        timeout = 30  # un client fermo non tiene occupato un thread per sempre

        def _authorized(self) -> bool:
            sent = self.headers.get("Authorization", "")
            return hmac.compare_digest(sent.encode(), f"Bearer {token}".encode())

        def _reply(self, status: int, payload=None):
            data = json.dumps(payload).encode() if payload is not None else b""
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _receive(self, limit: int):
            """Il corpo in un file temporaneo, a pezzi, con il suo sha256; None se fuori misura."""
            length = int(self.headers.get("Content-Length") or 0)
            if not 0 < length <= limit:
                return None, None
            digest = hashlib.sha256()
            fd, name = tempfile.mkstemp(dir=archive.tmp)
            left = length
            with os.fdopen(fd, "wb") as f:
                while left:
                    chunk = self.rfile.read(min(CHUNK, left))
                    if not chunk:
                        break
                    digest.update(chunk)
                    f.write(chunk)
                    left -= len(chunk)
                f.flush()
                os.fsync(f.fileno())
            if left:  # il client e' caduto a meta'
                os.unlink(name)
                return None, None
            return Path(name), digest.hexdigest()

        def do_PUT(self):
            if not self._authorized():
                return self._reply(401)
            voce, audio = VOCE_RE.match(self.path), AUDIO_RE.match(self.path)
            if voce:
                return self._put_voce(voce.group(1), bool(voce.group(2)))
            if audio:
                return self._put_audio(audio.group(1), audio.group(2))
            self._reply(400)

        def _put_voce(self, uid: str, tombstone: bool):
            folder = archive.voci
            voce, lapide = folder.path / f"{uid}.json", folder.path / f"{uid}.cancellata.json"
            if lapide.exists() or (voce.exists() and not tombstone):
                return self._reply(409)
            body, _ = self._receive(MAX_VOCE_BYTES)
            if body is None:
                return self._reply(400)
            try:
                try:
                    same_id = str(json.loads(body.read_bytes()).get("id", "")).lower() == uid
                except (ValueError, AttributeError):
                    same_id = False
                if not same_id:
                    return self._reply(400)
                if not folder.create((lapide if tombstone else voce).name, body):
                    return self._reply(409)
                if tombstone:
                    voce.unlink(missing_ok=True)
                self._reply(201)
            finally:
                body.unlink()

        def _put_audio(self, sha: str, kind: str):
            folder = archive.audio
            if (folder.path / f"{sha}{kind}").exists():
                return self._reply(409)
            if kind == ".rec.json" and not (folder.path / f"{sha}.aac").exists():
                return self._reply(412)  # il sidecar fa partire la pipeline: prima l'audio
            body, digest = self._receive(MAX_AUDIO_BYTES if kind == ".aac" else MAX_SIDECAR_BYTES)
            if body is None:
                return self._reply(400)
            try:
                if kind == ".aac" and digest != sha:
                    return self._reply(400)  # il nome e' l'impronta: deve essere quella vera
                self._reply(201 if folder.create(f"{sha}{kind}", body) else 409)
            finally:
                body.unlink()

        def do_GET(self):
            if not self._authorized():
                return self._reply(401)
            url = urlparse(self.path)
            if AUDIO_RE.match(url.path):
                return self._send_file(archive.audio.path / url.path.rsplit("/", 1)[1])
            dopo = parse_qs(url.query).get("dopo", ["0"])[0]
            if url.path not in ("/voci", "/audio") or not dopo.isdigit():
                return self._reply(400)
            if url.path == "/voci":
                names, end, more = archive.voci.since(int(dopo))
                items = [json.loads((archive.voci.path / n).read_bytes()) for n in names]
                return self._reply(200, {"voci": items, "cursore": end, "altre": more})
            names, end, more = archive.audio.since(int(dopo))
            self._reply(200, {"file": names, "cursore": end, "altre": more})

        def _send_file(self, path: Path):
            try:
                f = path.open("rb")
            except FileNotFoundError:
                return self._reply(404)
            with f:
                self.send_response(200)
                self.send_header("Content-Length", str(os.fstat(f.fileno()).st_size))
                self.end_headers()
                shutil.copyfileobj(f, self.wfile, CHUNK)

        def do_DELETE(self):
            if not self._authorized():
                return self._reply(401)
            match = AUDIO_RE.match(self.path)
            if not match or match.group(2) != ".aac":
                return self._reply(400)
            for kind in (".aac", ".rec.json"):
                (archive.audio.path / f"{match.group(1)}{kind}").unlink(missing_ok=True)
            self._reply(204)

        def log_message(self, *args):  # niente righe di log con i nomi dei file
            pass

    return Handler


def main():
    token = os.environ["FLOWBRIDGE_ARCHIVIO_GETTONE"]
    if len(token) < 32:  # vuoto, «Bearer » da solo aprirebbe l'archivio
        raise SystemExit("FLOWBRIDGE_ARCHIVIO_GETTONE: serve un gettone di almeno 32 caratteri")
    # Senza volume i file sparirebbero al primo rilascio: meglio non partire.
    root = Path(os.environ["RAILWAY_VOLUME_MOUNT_PATH"])
    port = int(os.environ.get("PORT", "8080"))
    # Un thread per richiesta: un'ora di audio che sale dal telefono non ferma il Mac.
    server = ThreadingHTTPServer(("0.0.0.0", port), make_handler(Archive(root), token))
    server.serve_forever()


if __name__ == "__main__":
    main()
