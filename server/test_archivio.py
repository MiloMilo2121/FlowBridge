"""Le regole del contratto che, se si rompono, fanno perdere o riscrivere una riunione di Marco."""

import hashlib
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
MCP = "m" * 40
UID = "3f1c2a4e-0000-4000-8000-000000000001"


class ArchivioTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        handler = archivio.make_handler(archivio.Archive(Path(self.dir.name)), TOKEN, MCP)
        self.server = HTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.dir.cleanup()

    def call(self, method, path, body=None, token=TOKEN, raw=None):
        data = raw if raw is not None else json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, method=method)
        req.add_header("Authorization", f"Bearer {token}")
        try:
            with urllib.request.urlopen(req) as r:
                out = r.read()
                if path.startswith("/audio/") and method == "GET":
                    return r.status, out
                return r.status, json.loads(out) if out else None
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
        (Path(self.dir.name) / "diario" / f"{UID}.json").write_text(json.dumps({"id": UID}))
        nomi, _, _ = archivio.Archive(Path(self.dir.name)).voci.since(0)
        self.assertEqual(nomi, [f"{UID}.json"])

    def test_il_cursore_da_solo_quelle_nuove_a_pagine(self):
        with mock.patch.object(archivio, "PAGE_SIZE", 2):
            for n in range(3):
                uid = UID[:-1] + str(n)
                self.call("PUT", f"/voci/{uid}.json", {"id": uid})
            prima = self.call("GET", "/voci?dopo=0")[1]
            seconda = self.call("GET", f"/voci?dopo={prima['cursore']}")[1]
        self.assertEqual((len(prima["voci"]), prima["altre"]), (2, True))
        self.assertEqual((len(seconda["voci"]), seconda["altre"]), (1, False))

    def test_audio_della_riunione_dal_telefono_al_mac(self):
        audio = b"\xff\xf1" + b"x" * 5000
        sha = hashlib.sha256(audio).hexdigest()
        sidecar = {"layout": "mono_mic", "dispositivo": "iphone"}
        self.assertEqual(self.call("PUT", f"/audio/{sha}.rec.json", sidecar)[0], 412)
        self.assertEqual(self.call("PUT", f"/audio/{'0' * 64}.aac", raw=audio)[0], 400)
        self.assertEqual(self.call("PUT", f"/audio/{sha}.aac", raw=audio)[0], 201)
        self.assertEqual(self.call("PUT", f"/audio/{sha}.aac", raw=audio)[0], 409)
        self.assertEqual(self.call("PUT", f"/audio/{sha}.rec.json", sidecar)[0], 201)
        elenco = self.call("GET", "/audio?dopo=0")[1]["file"]
        self.assertEqual(elenco, [f"{sha}.aac", f"{sha}.rec.json"])
        self.assertEqual(self.call("GET", f"/audio/{sha}.aac"), (200, audio))
        self.assertEqual(self.call("DELETE", f"/audio/{sha}.aac")[0], 204)
        self.assertEqual(self.call("GET", "/audio?dopo=0")[1]["file"], [])
        self.assertEqual(self.call("GET", f"/audio/{sha}.aac")[0], 404)

    def mcp(self, metodo, params=None, gettone=MCP):
        msg = {"jsonrpc": "2.0", "id": 1, "method": metodo, "params": params or {}}
        status, out = self.call("POST", f"/mcp/{gettone}", msg, token="")
        return out["result"] if status == 200 else status

    def test_mcp_senza_indirizzo_giusto_non_risponde(self):
        self.assertEqual(self.mcp("tools/list", gettone=TOKEN), 404)
        self.assertEqual(self.mcp("tools/list", gettone=""), 404)

    def test_mcp_claude_scrive_una_nota_e_la_ritrova(self):
        self.assertEqual(self.mcp("initialize", {"protocolVersion": "2025-06-18"})
                         ["protocolVersion"], "2025-06-18")
        nomi = [t["name"] for t in self.mcp("tools/list")["tools"]]
        self.assertEqual(nomi, ["cerca", "elenca", "leggi", "scrivi_nota"])
        chiama = lambda nome, **a: self.mcp("tools/call", {"name": nome, "arguments": a})
        salvata = chiama("scrivi_nota", testo="Riassunto: il preventivo parte lunedi", titolo="R")
        self.assertFalse(salvata["isError"])
        uid = salvata["content"][0]["text"].split("id ")[1].split(")")[0]
        trovata = chiama("cerca", parole="PREVENTIVO lunedi")["content"][0]["text"]
        self.assertIn(uid, trovata)
        self.assertIn("parte lunedi", chiama("leggi", id=uid)["content"][0]["text"])
        self.assertIn("Nessuna", chiama("cerca", parole="martedi")["content"][0]["text"])
        self.assertTrue(chiama("cerca")["isError"])  # manca un argomento richiesto
        # la nota arriva ai dispositivi come una voce qualsiasi
        voce = self.call("GET", "/voci?dopo=0")[1]["voci"][0]
        self.assertEqual((voce["tipo"], voce["dispositivo"]), ("nota", "claude"))

    def test_mcp_di_una_riunione_rifatta_mostra_solo_l_ultima(self):
        for n, testo in enumerate(["prima versione", "versione ripassata"]):
            uid = UID[:-1] + str(n)
            self.call("PUT", f"/voci/{uid}.json", {"id": uid, "tipo": "call", "testo": testo,
                                                   "quando": "2026-12-10T11:11:00+01:00",
                                                   "impronta": "a" * 64})
        out = self.mcp("tools/call", {"name": "elenca", "arguments": {}})["content"][0]["text"]
        self.assertNotIn("prima versione", out)
        self.assertIn("versione ripassata", out)


if __name__ == "__main__":
    unittest.main()
