import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
STORE = ROOT / "LilaShift/Facet/Core/IconThemeStore.swift"


def read_store():
    return STORE.read_text(encoding="utf-8")


class IconWebClipCreateWiringTests(unittest.TestCase):
    """58000059 device regression: adding a custom icon failed with
    `mkdir /private/var/mobile/Library/WebClips/<id>.webclip:
    Operation not permitted`. The delete path was fixed with forced
    WebClips grants (7655b46) but the create path still used a plain
    grant, which the Library ancestor grant — taken at the top of
    apply() for the IconState backup — turned into a cache no-op in
    both Hotd0g.grant and the shim, so the WebClips directory's own
    sandbox extension was never consumed before mkdir."""

    def test_apply_creates_clip_via_forced_grant_helper(self):
        src = read_store()
        self.assertIn("createWebClipDirectory(webclipID: webclipID, log: log)", src)
        # The old plain-grant create sequence must not come back.
        self.assertNotIn("try Hotd0g.grant(webClipsDir)", src)

    def test_forced_grant_precedes_mkdir_with_retries(self):
        src = read_store()
        start = src.index("private func createWebClipDirectory")
        end = src.index("private func writeRawFile", start)
        body = src[start:end]
        self.assertLess(body.index("Hotd0g.grantForced(webClipsDir)"),
                        body.index("mkdir(clipDir"))
        # Retries re-force the grant between attempts, and the new
        # clip directory gets its own forced grant for the writes.
        self.assertIn("for attempt in 0..<3", body)
        self.assertIn("Hotd0g.grantForced(clipDir)", body)

    def test_write_raw_file_retries_after_forced_parent_grant(self):
        src = read_store()
        start = src.index("private func writeRawFile")
        end = src.index("private func removeWebClipDirectory", start)
        body = src[start:end]
        self.assertIn("Hotd0g.grantForced(parent)", body)
        # 60000009 (F-05): the write itself is the hardened,
        # read-back-verified Hotd0g write, attempted once, then
        # retried after the forced parent grant. The old
        # hand-rolled O_TRUNC stream (with its errno==EPERM
        # check) must not come back.
        self.assertGreaterEqual(
            body.count("Hotd0g.writeVerified(path, data, creating: true)"), 2)
        self.assertNotIn("O_CREAT | O_WRONLY | O_TRUNC", body)


if __name__ == "__main__":
    unittest.main()
