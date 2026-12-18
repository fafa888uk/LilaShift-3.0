import hashlib
import hmac
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]

# RFC 5054 2048-bit group, generator 2: the GrandSlam group.
N = int(
    "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B225"
    "14A087982E3404DDEF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B"
    "0BFF5CB6F406B7EDEE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A"
    "69163FA8FD24CF5F83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C"
    "32905E462E36CE3BE39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE"
    "15D2261898FA051015728E5A8AACAA68FFFFFFFFFFFFFFFF",
    16,
)
G = 2


def H(*parts):
    return hashlib.sha256(b"".join(parts)).digest()


def pad(value):
    return value.to_bytes(256, "big")


def derive_x(password, salt, iterations, protocol):
    digest = H(password.encode())
    material = digest if protocol == "s2k" else digest.hex().encode()
    derived = hashlib.pbkdf2_hmac("sha256", material, salt, iterations, 32)
    # corecrypto noUsernameInX: x = H(salt || H(":" || P)).
    return H(salt, H(b":", derived))


class GrandSlamSRPTests(unittest.TestCase):
    """Independent client+server simulation of the GrandSlam SRP
    exchange, plus static checks that the Swift implementation
    keeps the formulas this simulation proves. The 57000009
    failure (-22406 for the correct password) was x missing the
    inner H(":" || P); the vectors below pin the corrected form.
    """

    def test_private_key_vectors(self):
        salt = bytes.fromhex("00112233445566778899aabbccddeeff")
        self.assertEqual(
            derive_x("correct horse battery staple", salt, 1000, "s2k").hex(),
            "7ec9ff6141dad08fb0f6df75ea6977769056cd6431e20d6811fe0a8bddd0e847",
        )
        self.assertEqual(
            derive_x("correct horse battery staple", salt, 1000, "s2k_fo").hex(),
            "b07058c4fc1fe4b6dcb55afc834d38795318021121ea29cc31f369371e422da0",
        )

    def test_client_proof_verifies_on_server_side(self):
        salt = bytes.fromhex("00112233445566778899aabbccddeeff")
        username = "user@example.com"
        x = int.from_bytes(
            derive_x("correct horse battery staple", salt, 1000, "s2k"), "big"
        )
        verifier = pow(G, x, N)
        k = int.from_bytes(H(pad(N), pad(G)), "big")
        a = int.from_bytes(bytes(range(1, 33)), "big")
        A = pow(G, a, N)
        b = int.from_bytes(bytes(range(33, 65)), "big")
        B = (k * verifier + pow(G, b, N)) % N
        u = int.from_bytes(H(pad(A), pad(B)), "big")

        # Client side, exactly as AppleIDSigning computes it.
        secret_client = pow((B - k * verifier) % N, a + u * x, N)
        key_client = H(pad(secret_client))
        xor = bytes(p ^ q for p, q in zip(H(pad(N)), H(pad(G))))
        m1 = H(xor, H(username.encode()), salt, pad(A), pad(B), key_client)
        m2 = H(pad(A), m1, key_client)

        # Server side: same session key, same proofs.
        secret_server = pow(A * pow(verifier, u, N) % N, b, N)
        key_server = H(pad(secret_server))
        self.assertEqual(key_client, key_server)
        self.assertEqual(
            m1, H(xor, H(username.encode()), salt, pad(A), pad(B), key_server)
        )
        self.assertEqual(m2, H(pad(A), m1, key_server))

        # The old x (no inner hash) must NOT verify: that was
        # the deterministic -22406.
        digest = H(b"correct horse battery staple")
        derived = hashlib.pbkdf2_hmac("sha256", digest, salt, 1000, 32)
        x_old = int.from_bytes(H(salt, derived), "big")
        secret_old = pow((B - k * pow(G, x_old, N)) % N, a + u * x_old, N)
        self.assertNotEqual(H(pad(secret_old)), key_server)

    def test_negotiation_proof_vector(self):
        key = bytes.fromhex(
            "b0ad82f974abc1faa74bf84c9a32ee02e5b6a74f71cbf46b520b18cd0ce9dd01"
        )
        spd = bytes(range(16))
        transcript = b"s2k,s2k_fo||s2k|" + len(spd).to_bytes(4, "little") + spd + b"||"
        hmac_key = hmac.new(key, b"HMAC key:", hashlib.sha256).digest()
        self.assertEqual(
            hmac.new(hmac_key, H(transcript), hashlib.sha256).hexdigest(),
            "36a130131368e1accb369239496a34f16588b4981a760ce7003a298e3de93e01",
        )

    def test_swift_implementation_keeps_protocol_shape(self):
        source = (
            ROOT / "SigningEngine/Sources/SigningEngine/AppleIDSigning.swift"
        ).read_text(encoding="utf-8")
        # Corrected x derivation and padded hashing.
        self.assertIn('sha256(salt, sha256(Data(":".utf8), derived))', source)
        self.assertIn("let sessionKey = sha256(padded(secret))", source)
        self.assertIn("padded(A), padded(B), sessionKey", source)
        self.assertIn('"A2k": SRP.padded(publicEphemeral)', source)
        # cpd carries the anisette identity; np is not M2; the
        # second-factor mode is read from Status.au.
        self.assertIn("clientProvidedData(headers: fetched)", source)
        self.assertIn('complete["M2"]', source)
        self.assertIn("negotiationProof(sessionKey: proof.sessionKey", source)
        self.assertIn('(complete["Status"] as? [String: Any])?["au"]', source)
        # Uppercase MD-LU and built-in-server failover.
        self.assertIn('String(format: "%02X", $0)', source)
        self.assertIn("failoverOrder(current: state.server)", source)


if __name__ == "__main__":
    unittest.main()
