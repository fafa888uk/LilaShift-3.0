import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class EntranceTestEnvironmentTests(unittest.TestCase):
    """The entrance fade must render at rest under XCTest.

    The fade starts from opacity 0 and only becomes visible when
    onAppear's animation flips the state; under the UI-test
    runner that flip never landed, so every entrance-animated
    element — all of them on Home, the only animated page — kept
    a normal frame yet never became hittable (CI builds
    6b2c076/6b2c165), while every non-animated page interacted
    fine. The modifier therefore checks the XCTest environment
    and skips the animation there, exactly as snapshot hosts
    already opt out through `enabled: false`. The user-facing
    fade itself must stay: these pins fail if someone "fixes"
    the tests by deleting the effect instead.
    """

    def test_modifier_renders_at_rest_under_xctest(self):
        source = read("LilaShift/LilaShiftMotion.swift")
        self.assertIn("XCTestConfigurationFilePath", source)
        self.assertIn("!LilaTestEnvironment.isRunningTests", source)
        # No single signal is reliable in this UI-test setup
        # (CI builds 6b2c23f/6b2c2c51 disagreed on which one
        # fired), so the check accepts any of them; the suite's
        # own -LilaShift.UITesting launch argument, read from
        # the process arguments, is the deterministic one.
        self.assertIn("LilaUITesting.isActive", source)
        self.assertIn('arguments.contains("-LilaShift.UITesting")', source)

    def test_user_facing_fade_is_preserved(self):
        source = read("LilaShift/LilaShiftMotion.swift")
        self.assertIn(".opacity(!animate || shown ? 1 : 0)", source)
        self.assertIn("withAnimation(LilaMotion.entrance", source)


if __name__ == "__main__":
    unittest.main()
