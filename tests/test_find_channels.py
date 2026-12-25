"""Offline regressions: missing form values never become network searches."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts import find_channels as channels


class ChannelInputTests(unittest.TestCase):
    def test_placeholder_variants_are_absent(self):
        for placeholder in ("_No response_", "No response", "**No response**", "- _No response_", ""):
            with self.subTest(placeholder=placeholder):
                request = channels.parse_issue_body(
                    "### Country / Region\n\nAustralia\n"
                    "### Channels you'd like added\n\n" + placeholder
                )
                self.assertEqual(request.country_code, "au")
                self.assertEqual(request.channels, [])

    def test_empty_country_does_not_crash(self):
        request = channels.parse_issue_body("### Country / Region\n\n### Channels\nBBC One")
        self.assertEqual(request.country_code, "")
        self.assertEqual(request.channels, ["BBC One"])

    def test_mixed_placeholder_and_named_channels_deduplicate(self):
        request = channels.parse_issue_body(
            "### Channels\n_No response_\n- BBC One\nBBC One\n<!-- ignored -->\n"
            "### Notes\n_No response_"
        )
        self.assertEqual(request.channels, ["BBC One"])
        self.assertEqual(request.notes, "")

    def test_country_only_does_not_fetch_match_or_probe(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parents[1]) as directory:
            with patch.object(channels, "fetch_channels_for_country") as country, \
                    patch.object(channels, "fetch_global_channels") as global_index, \
                    patch.object(channels, "match_channels") as matches, \
                    patch.object(channels, "check_health_batch") as health:
                result = channels.run(
                    "### Country / Region\nAustralia\n### Channels\n_No response_",
                    "unused.json", directory,
                )
                for mocked in (country, global_index, matches, health):
                    mocked.assert_not_called()
                self.assertEqual(result.found, [])
                self.assertEqual(result.not_found, [])

    def test_unrelated_broadcasters_do_not_match(self):
        for requested, candidate in (
            ("Al Rabiaa sports 1", "RTS 1"),
            ("Al Rabiaa sports 2", "RT"),
            ("Air Connect TV", "TV"),
            ("NHK G", "NHK World"),
            ("BBC One", "BBC One Extra"),
        ):
            with self.subTest(requested=requested, candidate=candidate):
                self.assertFalse(channels._name_matches(requested, candidate))
        self.assertTrue(channels._name_matches("BBC One", "BBC 1 HD"))

    def test_country_input_cannot_become_a_playlist_path(self):
        for raw in ("../../internal", "https://invalid.example", "_No response_", "日本", "Youtube"):
            self.assertEqual(channels.resolve_country_code(raw), "")


if __name__ == "__main__":
    unittest.main()
