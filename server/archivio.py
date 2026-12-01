"""L'archivio condiviso di FlowBridge: una copia muta della cartella diario.

Il formato delle voci e le regole (un file per voce, mai riscritto, lapidi) sono quelli di
CONTRATTO-DIARIO.md in trascrittore-auto. Il server non legge le voci: le conserva e le elenca.

  PUT /voci/<uuid>.json             crea una voce (409 se c'e' gia' o ha la lapide)
  PUT /voci/<uuid>.cancellata.json  crea la lapide e toglie la voce
  GET /voci?dopo=<cursore>          voci e lapidi arrivate dopo il cursore, a pagine
"""

import hmac
import json
import os
import re
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

MAX_BYTES = 2 * 1024 * 1024  # una riunione di 72 minuti e' circa 80 KB di testo
PAGE_SIZE = 200
LOG_NAME = "elenco.txt"  # i nomi dei file in ordine di arrivo: la riga e' il cursore
PATH_RE = re.compile(
    r"^/voci/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(\.cancellata)?\.json$"
)


class Archive:
    def __init__(self, folder: Path):
        self.folder = folder
        self.folder.mkdir(parents=True, exist_ok=True)
        self.log = folder / LOG_NAME
        self.log.touch()
        # Un arresto fra la scrittura della voce e la riga nell'elenco la lascerebbe invisibile
        # per sempre (il client riceve 409 e non la rimanda): all'avvio si rimette in coda.
        listed = set(self.log.read_text().splitlines())
        missing = sorted(p.name for p in folder.glob("*.json") if p.name not in listed)
        with self.log.open("a") as f:
            f.writelines(name + "\n" for name in missing)

    def put(self, uid: str, tombstone: bool, body: bytes) -> int:
        voce = self.folder / f"{uid}.json"
        lapide = self.folder / f"{uid}.cancellata.json"
        target = lapide if tombstone else voce
        if lapide.exists() or (voce.exists() and not tombstone):
            return 409
        try:
            # O_EXCL: una voce scritta non si riscrive, nemmeno con un PUT che arriva due volte.
            fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            return 409
        with os.fdopen(fd, "wb") as f:
            f.write(body)
            f.flush()
            os.fsync(f.fileno())
        with self.log.open("a") as f:
            f.write(target.name + "\n")
        if tombstone:
            voce.unlink(missing_ok=True)
        return 201

    def since(self, cursor: int) -> dict:
        names = self.log.read_text().splitlines()
        page = names[cursor:cursor + PAGE_SIZE]
        items = []
        for name in page:
            path = self.folder / name
            if path.exists():  # una voce tolta dalla sua lapide non si elenca piu'
                items.append(json.loads(path.read_bytes()))
        end = cursor + len(page)
        return {"voci": items, "cursore": end, "altre": end < len(names)}


def make_handler(archive: Archive, token: str):
    class Handler(BaseHTTPRequestHandler):
        timeout = 30  # un client lento non tiene fermo l'unico processo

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

        def do_PUT(self):
            if not self._authorized():
                return self._reply(401)
            match = PATH_RE.match(self.path)
            length = int(self.headers.get("Content-Length") or 0)
            if not match or not 0 < length <= MAX_BYTES:
                return self._reply(400)
            body = self.rfile.read(length)
            try:
                voce = json.loads(body)
                same_id = str(voce.get("id", "")).lower() == match.group(1)
            except (ValueError, AttributeError):
                same_id = False
            if not same_id:
                return self._reply(400)
            self._reply(archive.put(match.group(1), bool(match.group(2)), body))

        def do_GET(self):
            if not self._authorized():
                return self._reply(401)
            url = urlparse(self.path)
            dopo = parse_qs(url.query).get("dopo", ["0"])[0]
            if url.path != "/voci" or not dopo.isdigit():
                return self._reply(400)
            self._reply(200, archive.since(int(dopo)))

        def log_message(self, *args):  # niente righe di log con i percorsi delle voci
            pass

    return Handler


def main():
    token = os.environ["FLOWBRIDGE_ARCHIVIO_GETTONE"]
    if len(token) < 32:  # vuoto, «Bearer » da solo aprirebbe l'archivio
        raise SystemExit("FLOWBRIDGE_ARCHIVIO_GETTONE: serve un gettone di almeno 32 caratteri")
    # Senza volume la cartella sparirebbe al primo rilascio: meglio non partire.
    folder = Path(os.environ["RAILWAY_VOLUME_MOUNT_PATH"]) / "diario"
    # scorciatoia: un processo, una richiesta alla volta; basta per una persona, non per il team.
    port = int(os.environ.get("PORT", "8080"))
    server = HTTPServer(("0.0.0.0", port), make_handler(Archive(folder), token))
    server.serve_forever()


if __name__ == "__main__":
    main()
