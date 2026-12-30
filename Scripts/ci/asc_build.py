#!/usr/bin/env python3
"""Asks App Store Connect whether a build is there, and sets its TestFlight
"What to Test". release.yml's upload jobs use it so an upload is judged by
what App Store Connect holds, not by the upload action's exit code.

Why: the upload action uploads, then polls for processing with a token that
can lapse while it waits (v1.4.0-alpha.2's iOS upload, 2026-12-14: a 401
after ~13 minutes, with the build already uploaded). The job failed, a rerun
was refused as a duplicate (409), and "What to Test", which the action sets
only after processing, stayed empty.

  asc_build.py find      --bundle-id ID --platform IOS|TV_OS --version 1.4.0 --build 1240
  asc_build.py wait      (as find) [--timeout 1800] [--interval 60]
  asc_build.py set-notes --build-id ID --notes-file FILE

`find` and `wait` print the build's id and exit 0 when it's there, 3 when
it isn't. Credentials come from the environment: ASC_KEY_ID, ASC_ISSUER_ID
and ASC_PRIVATE_KEY (the .p8's text). Only the standard library and openssl,
which every runner has.
"""

import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.parse

API = "https://api.appstoreconnect.apple.com"
NOT_FOUND = 3
LOCALE = "en-US"


def b64url(data: bytes) -> bytes:
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def der_to_raw(der: bytes) -> bytes:
    """openssl signs ES256 as DER SEQUENCE{INTEGER r, INTEGER s}; a JWS wants
    r || s, each exactly 32 bytes."""
    if der[0] != 0x30:
        raise ValueError("not a DER sequence")
    index = 2
    parts = []
    for _ in range(2):
        if der[index] != 0x02:
            raise ValueError("not a DER integer")
        length = der[index + 1]
        parts.append(der[index + 2 : index + 2 + length].lstrip(b"\x00").rjust(32, b"\x00"))
        index += 2 + length
    return parts[0] + parts[1]


def make_token(key_id: str, issuer_id: str, private_key: str, now: int) -> str:
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    claims = {"iss": issuer_id, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signing_input = header + b"." + b64url(json.dumps(claims).encode())
    with tempfile.NamedTemporaryFile("w", suffix=".p8", delete=False) as key_file:
        key_file.write(private_key)
    try:
        der = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key_file.name],
            input=signing_input, capture_output=True, check=True,
        ).stdout
    finally:
        os.unlink(key_file.name)
    return (signing_input + b"." + b64url(der_to_raw(der))).decode()


def builds_path(app_id: str, platform: str, version: str, build: str) -> str:
    query = urllib.parse.urlencode({
        "filter[app]": app_id,
        "filter[version]": build,
        "filter[preReleaseVersion.version]": version,
        "filter[preReleaseVersion.platform]": platform,
        "limit": "1",
    })
    return f"/v1/builds?{query}"


def localization_to_update(localizations: list):
    """The en-US localization's id, or None when the build has none yet."""
    for item in localizations:
        if item.get("attributes", {}).get("locale") == LOCALE:
            return item["id"]
    return None


class Client:
    def __init__(self):
        self.key_id = os.environ["ASC_KEY_ID"]
        self.issuer_id = os.environ["ASC_ISSUER_ID"]
        self.private_key = os.environ["ASC_PRIVATE_KEY"]

    def request(self, method: str, path: str, body=None):
        # A fresh token per request: a long wait never outlives one.
        token = make_token(self.key_id, self.issuer_id, self.private_key, int(time.time()))
        # curl, not urllib: it trusts the system's certificates whichever
        # Python the runner has. The token goes on stdin, not the command line.
        command = ["curl", "-sS", "--fail-with-body", "--max-time", "60", "-X", method,
                   "-H", "@-", "-H", "Content-Type: application/json", API + path]
        stdin = f"Authorization: Bearer {token}\n"
        if body is not None:
            command[1:1] = ["--data-binary", json.dumps(body)]
        result = subprocess.run(command, input=stdin.encode(), capture_output=True)
        if result.returncode != 0:
            sys.exit(f"{method} {path} failed: {result.stderr.decode().strip()} {result.stdout.decode()[:500]}")
        return json.loads(result.stdout)

    def app_id(self, bundle_id: str) -> str:
        query = urllib.parse.urlencode({"filter[bundleId]": bundle_id, "limit": "1"})
        apps = self.request("GET", f"/v1/apps?{query}")["data"]
        if not apps:
            sys.exit(f"No app with bundle id {bundle_id} on App Store Connect.")
        return apps[0]["id"]

    def find(self, app_id: str, platform: str, version: str, build: str):
        builds = self.request("GET", builds_path(app_id, platform, version, build))["data"]
        return builds[0]["id"] if builds else None

    def set_notes(self, build_id: str, notes: str):
        localizations = self.request("GET", f"/v1/builds/{build_id}/betaBuildLocalizations")["data"]
        existing = localization_to_update(localizations)
        if existing:
            self.request("PATCH", f"/v1/betaBuildLocalizations/{existing}", {"data": {
                "type": "betaBuildLocalizations", "id": existing,
                "attributes": {"whatsNew": notes},
            }})
        else:
            self.request("POST", "/v1/betaBuildLocalizations", {"data": {
                "type": "betaBuildLocalizations",
                "attributes": {"locale": LOCALE, "whatsNew": notes},
                "relationships": {"build": {"data": {"type": "builds", "id": build_id}}},
            }})


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("find", "wait"):
        command = commands.add_parser(name)
        command.add_argument("--bundle-id", required=True)
        command.add_argument("--platform", required=True, choices=["IOS", "TV_OS"])
        command.add_argument("--version", required=True)
        command.add_argument("--build", required=True)
        if name == "wait":
            command.add_argument("--timeout", type=int, default=1800)
            command.add_argument("--interval", type=int, default=60)
    notes = commands.add_parser("set-notes")
    notes.add_argument("--build-id", required=True)
    notes.add_argument("--notes-file", required=True)
    args = parser.parse_args(argv)

    client = Client()
    if args.command == "set-notes":
        with open(args.notes_file) as notes_file:
            text = notes_file.read().strip()
        if text:
            client.set_notes(args.build_id, text)
        return 0

    app_id = client.app_id(args.bundle_id)
    deadline = time.time() + (args.timeout if args.command == "wait" else 0)
    while True:
        build_id = client.find(app_id, args.platform, args.version, args.build)
        if build_id:
            print(build_id)
            return 0
        if time.time() >= deadline:
            return NOT_FOUND
        time.sleep(args.interval)


if __name__ == "__main__":
    sys.exit(main())
