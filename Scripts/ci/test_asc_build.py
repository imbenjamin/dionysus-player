"""Tests for asc_build.py's offline parts: the ES256 signature's shape, the
builds query, and which localization gets the notes."""

import os
import sys
import unittest
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_build  # noqa: E402


def der(r: bytes, s: bytes) -> bytes:
    body = bytes([0x02, len(r)]) + r + bytes([0x02, len(s)]) + s
    return bytes([0x30, len(body)]) + body


class DerToRawTests(unittest.TestCase):
    def test_strips_the_sign_byte_openssl_adds_to_a_high_integer(self):
        r = b"\x00" + b"\x80" * 32
        s = b"\x01" * 32
        self.assertEqual(asc_build.der_to_raw(der(r, s)), b"\x80" * 32 + b"\x01" * 32)

    def test_pads_a_short_integer_to_32_bytes(self):
        raw = asc_build.der_to_raw(der(b"\x01" * 31, b"\x02" * 32))
        self.assertEqual(len(raw), 64)
        self.assertEqual(raw[:32], b"\x00" + b"\x01" * 31)

    def test_refuses_what_isnt_a_signature(self):
        with self.assertRaises(ValueError):
            asc_build.der_to_raw(b"\x02\x01\x00")


class BuildsPathTests(unittest.TestCase):
    def test_filters_on_app_build_version_and_platform(self):
        path = asc_build.builds_path("123", "TV_OS", "1.4.0", "1240")
        query = urllib.parse.parse_qs(urllib.parse.urlparse(path).query)
        self.assertEqual(query["filter[app]"], ["123"])
        self.assertEqual(query["filter[version]"], ["1240"])
        self.assertEqual(query["filter[preReleaseVersion.version]"], ["1.4.0"])
        self.assertEqual(query["filter[preReleaseVersion.platform]"], ["TV_OS"])


class LocalizationTests(unittest.TestCase):
    def test_updates_the_english_one(self):
        items = [{"id": "fr", "attributes": {"locale": "fr-FR"}},
                 {"id": "en", "attributes": {"locale": "en-US"}}]
        self.assertEqual(asc_build.localization_to_update(items), "en")

    def test_creates_one_when_there_is_none(self):
        self.assertIsNone(asc_build.localization_to_update([]))


if __name__ == "__main__":
    unittest.main()
