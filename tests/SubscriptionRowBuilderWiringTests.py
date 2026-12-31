# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the subscription-row summary fix.

Codemagic build #32 failed compiling the GestaltX app target with
"Type '()' cannot conform to 'View'" (x3, no source location in the
log): in `NetworkHubSubscriptionsView.row`, a6ec538's stepped summary
concatenation sat inside the row's VStack ViewBuilder, where the two
`if` statements whose branches only mutated the local `summary`
produce a `()` branch result for `buildOptional`. The fix moved the
assembly into plain statements ahead of `return VStack`, keeping the
stepped form (a6ec538's type-check-timeout fix) verbatim. These
checks pin that arrangement so a merge cannot silently move the
assembly back into the builder.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VIEW = ROOT / "LilaShift" / "NetworkHub" / "NetworkHubSubscriptionsView.swift"


def row_body():
    text = VIEW.read_text(encoding="utf-8")
    start = text.index("private func row(")
    end = text.index("private var unknown", start)
    return text[start:end]


class SubscriptionRowBuilderWiringTests(unittest.TestCase):
    def test_summary_assembly_stays_outside_the_view_builder(self):
        body = row_body()
        assembly = body.index("var summary = origin")
        builder = body.index("return VStack")
        self.assertLess(assembly, builder)
        # The conditional appends are part of the plain-statement
        # assembly, ahead of the builder as well.
        for marker in ('if subscription.isPresetFreeSubscription {',
                       'if !subscription.enabled {'):
            self.assertLess(body.index(marker), builder)

    def test_stepped_concatenation_kept_verbatim(self):
        body = row_body()
        for marker in ('summary += " · " + hubText("内置", "Built-in")',
                       'summary += " · \\(subscription.nodes.count) "',
                       'summary += hubText("个节点", "nodes", localizationKey: "Network Node Count Unit")',
                       'summary += " · " + hubText("已停用", "Disabled")'):
            self.assertIn(marker, body)
        # And the assembled string is what the row's Text renders.
        self.assertIn("Text(summary)", body[body.index("return VStack"):])


if __name__ == "__main__":
    unittest.main()
