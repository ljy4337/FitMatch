import unittest
import release_qa_ai as qa


class Fixture:
    def __init__(self, leak=False, cached=False, lens=None):
        self.lens = lens
        self.actions = []
        self.verified = False
        self.leak, self.cached = leak, cached

    def authenticate(self):
        self.verified = True

    def request(self, owner, path, body):
        if not self.verified:
            raise qa.db.Failed("authentication order")
        if path == qa.USAGE:
            return [{"period": "month", "action": name, "calls": 1, "successes": 1,
                     "hits": 0, "failures": 0} for name in self.actions if owner == "A" or self.leak]
        if path != qa.ADVICE or owner != "A":
            raise qa.db.Failed("invalid route")
        name = body["action"]
        self.actions.append(name)
        tags = qa.TAGS if name == "diagnostic_probe" else ["classic", "sport"]
        if name == "garment_context":
            return {"action": name, "focus": ["chest_width"], "subtype": "down_jacket",
                    **({"lens": self.lens} if self.lens is not None else {}),
                    "meta": {"provider_attempted": True, "provider_responded": True, "cache": "miss",
                             "usage_recorded": True, "upstream_http": 200, "outcome": "success",
                             "input_tokens": 12, "output_tokens": 5}}
        return {"action": name, "meta": {"provider_attempted": True, "provider_responded": True,
                "upstream_http": 200, "outcome": "success", "usage_recorded": True,
                "cache": "hit" if self.cached else "none", "input_tokens": 10, "output_tokens": 6},
                **({"styles": tags} if name != "compare" else {"indices": [0, 2]})}


class SignedChecks(unittest.TestCase):
    def test_fixture(self):
        client = Fixture()
        qa.check(client)
        self.assertEqual(client.actions, ["diagnostic_probe", "catalog_style", "compare"])

    def test_public_automatic_focus(self):
        client = Fixture()
        qa.check(client, include_garment=True)
        self.assertEqual(client.actions[-1], "garment_context")

    def test_briefing_lens(self):
        qa.check(Fixture(lens="layering"), include_garment=True)

    def test_unrelated_lens_is_not_evidence(self):
        for lens in ("waist", "shoulders", "buy XL"):
            with self.subTest(lens=lens), self.assertRaises(qa.db.Failed):
                qa.check(Fixture(lens=lens), include_garment=True)

    def test_owner_isolation(self):
        with self.assertRaises(qa.db.Failed):
            qa.check(Fixture(leak=True))

    def test_cache_not_proof(self):
        with self.assertRaises(qa.db.Failed):
            qa.check(Fixture(cached=True))
