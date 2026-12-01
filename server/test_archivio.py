"""Le regole del contratto che, se si rompono, fanno perdere o riscrivere una riunione di Marco."""

import json
import tempfile
import threading
import unittest
import urllib.request
from http.server import HTTPServer
from pathlib import Path
from unittest import mock

import archivio

TOKEN = "t" * 40
UID = "3f1c2a4e-0000-4000-8000-000000000001"


class ArchivioTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        handler = archivio.make_handler(archivio.Archive(Path(self.dir.name)), TOKEN)
        self.server = HTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.dir.cleanup()

    def call(self, method, path, body=None, token=TOKEN):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, method=method)
        req.add_header("Authorization", f"Bearer {token}")
        try:
            with urllib.request.urlopen(req) as r:
                raw = r.read()
                return r.status, json.loads(raw) if raw else None
        except urllib.error.HTTPError as e:
            return e.code, None

    def test_senza_gettone_non_si_legge_ne_si_scrive(self):
        self.assertEqual(self.call("GET", "/voci", token="sbagliato")[0], 401)
        self.assertEqual(self.call("PUT", f"/voci/{UID}.json", {"id": UID}, token="")[0], 401)

    def test_una_voce_scritta_non_si_riscrive(self):
        self.assertEqual(self.call("PUT", f"/voci/{UID}.json", {"id": UID, "testo": "a"})[0], 201)
        self.assertEqual(self.call("PUT", f"/voci/{UID}.json", {"id": UID, "testo": "b"})[0], 409)
        self.assertEqual(self.call("GET", "/voci?dopo=0")[1]["voci"][0]["testo"], "a")

    def test_la_lapide_toglie_la_voce_e_ne_impedisce_il_ritorno(self):
        self.call("PUT", f"/voci/{UID}.json", {"id": UID, "testo": "a"})
        self.assertEqual(self.call("PUT", f"/voci/{UID}.cancellata.json", {"id": UID})[0], 201)
        self.assertEqual(self.call("PUT", f"/voci/{UID}.json", {"id": UID, "testo": "a"})[0], 409)
        self.assertEqual(self.call("GET", "/voci?dopo=0")[1]["voci"], [{"id": UID}])

    def test_id_fuori_formato_o_diverso_dal_nome(self):
        self.assertEqual(self.call("PUT", "/voci/..%2Fx.json", {"id": "x"})[0], 400)
        self.assertEqual(self.call("PUT", f"/voci/{UID}.json", {"id": "altro"})[0], 400)
        self.assertEqual(self.call("PUT", f"/voci/{UID}.json", ["non", "oggetto"])[0], 400)

    def test_una_voce_scritta_ma_non_elencata_ricompare_al_riavvio(self):
        (Path(self.dir.name) / f"{UID}.json").write_text(json.dumps({"id": UID}))
        voci = archivio.Archive(Path(self.dir.name)).since(0)["voci"]
        self.assertEqual(voci, [{"id": UID}])

    def test_il_cursore_da_solo_quelle_nuove_a_pagine(self):
        with mock.patch.object(archivio, "PAGE_SIZE", 2):
            for n in range(3):
                uid = UID[:-1] + str(n)
                self.call("PUT", f"/voci/{uid}.json", {"id": uid})
            prima = self.call("GET", "/voci?dopo=0")[1]
            seconda = self.call("GET", f"/voci?dopo={prima['cursore']}")[1]
        self.assertEqual((len(prima["voci"]), prima["altre"]), (2, True))
        self.assertEqual((len(seconda["voci"]), seconda["altre"]), (1, False))


if __name__ == "__main__":
    unittest.main()
