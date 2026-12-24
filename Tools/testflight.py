#!/usr/bin/env python3
import argparse
import base64
import json
import os
import plistlib
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
DEFAULT_CONFIG = Path.home() / "Library/Application Support/BackwaterSigning/config.json"
API = "https://api.appstoreconnect.apple.com"


def load_config():
    path = Path(os.environ.get("BACKWATER_SIGNING_CONFIG", DEFAULT_CONFIG)).expanduser()
    config = json.loads(path.read_text())
    missing = [key for key in ("key_id", "issuer_id", "key_path", "team_id", "app_id", "profile", "widget_profile", "watch_profile")
               if not config.get(key)]
    if missing:
        sys.exit(f"{path} lacks: {', '.join(missing)}")
    config["key_path"] = str(Path(config["key_path"]).expanduser())
    return config


def encode(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def raw_signature(der):
    index = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        length = der[index + 1]
        parts.append(int.from_bytes(der[index + 2:index + 2 + length], "big").to_bytes(32, "big"))
        index += 2 + length
    return b"".join(parts)


def token(config):
    now = int(time.time())
    header = {"alg": "ES256", "kid": config["key_id"], "typ": "JWT"}
    claims = {"iss": config["issuer_id"], "iat": now - 10, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signing_input = b".".join(encode(json.dumps(part, separators=(",", ":")).encode()) for part in (header, claims))
    der = subprocess.run(["/usr/bin/openssl", "dgst", "-sha256", "-sign", config["key_path"]],
                         input=signing_input, capture_output=True, check=True).stdout
    return (signing_input + b"." + encode(raw_signature(der))).decode()


def api(config, method, path, body=None):
    request = urllib.request.Request(API + path, method=method,
                                     data=json.dumps(body).encode() if body is not None else None,
                                     headers={"Authorization": "Bearer " + token(config),
                                              "Accept": "application/json", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=40) as response:
            raw = response.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        try:
            codes = [item.get("code", "") for item in json.loads(error.read()).get("errors", [])]
        except ValueError:
            codes = []
        sys.exit(f"App Store Connect returned HTTP {error.code} for {method} {path.split('?')[0]} {codes}")


def builds(config, version=None):
    query = {"filter[app]": config["app_id"], "fields[builds]": "version,processingState,expired", "limit": "200"}
    if version:
        query["filter[version]"] = str(version)
    return api(config, "GET", "/v1/builds?" + urllib.parse.urlencode(query)).get("data", [])


def upload_state(config, version):
    query = urllib.parse.urlencode({"filter[cfBundleVersion]": str(version), "limit": "1"})
    found = api(config, "GET", f"/v1/apps/{config['app_id']}/buildUploads?{query}").get("data", [])
    return found[0]["attributes"]["state"] if found else {}


def next_build(config):
    uploads = api(config, "GET", f"/v1/apps/{config['app_id']}/buildUploads?limit=200").get("data", [])
    versions = [item["attributes"]["version"] for item in builds(config)]
    versions += [item["attributes"].get("cfBundleVersion") or "" for item in uploads]
    return max((int(version) for version in versions if version.isdigit()), default=0) + 1


def run(*command):
    log = BUILD / "testflight.log"
    environment = dict(os.environ, PATH="/usr/bin:/bin:/usr/sbin:/sbin:" + os.environ.get("PATH", ""))
    with log.open("ab") as output:
        result = subprocess.run([str(part) for part in command], cwd=ROOT, env=environment,
                                stdout=output, stderr=subprocess.STDOUT)
    if result.returncode != 0:
        lines = log.read_text(errors="replace").splitlines()
        problems = [line[:300] for line in lines if line.startswith("error:") or " error: " in line][-12:]
        sys.exit(f"{command[0]} failed, see {log}\n" + "\n".join(problems or [line[:300] for line in lines[-6:]]))


def main():
    parser = argparse.ArgumentParser(description="Archive the iOS app and upload it to TestFlight.")
    parser.add_argument("--build", type=int, help="build number; default: the next free one")
    parser.add_argument("--carplay-lyrics", action="store_true", help="keep the CarPlay lyrics screen in the build")
    parser.add_argument("--no-wait", action="store_true", help="do not wait for Apple to process the build")
    arguments = parser.parse_args()

    config = load_config()
    number = arguments.build or next_build(config)
    BUILD.mkdir(exist_ok=True)
    (BUILD / "testflight.log").write_bytes(b"")
    archive = BUILD / "Backwater.xcarchive"
    export = BUILD / "export"
    options = BUILD / "ExportOptions.plist"
    bundle_id = config.get("bundle_id", "app.backwater.music")
    identity = config.get("identity", "Apple Distribution")

    print(f"build {number}: archiving")
    run("xcodebuild", "archive", "-project", "Backwater.xcodeproj", "-scheme", "Backwater",
        "-configuration", "Release", "-destination", "generic/platform=iOS",
        "-derivedDataPath", BUILD / "DerivedData", "-archivePath", archive,
        f"CURRENT_PROJECT_VERSION={number}", "BACKWATER_SIGN_STYLE=Manual",
        f"BACKWATER_SIGN_IDENTITY={identity}", f"BACKWATER_TEAM={config['team_id']}",
        f"BACKWATER_PROFILE={config['profile']}", f"BACKWATER_WIDGET_PROFILE={config['widget_profile']}",
        f"BACKWATER_WATCH_PROFILE={config['watch_profile']}",
        "BACKWATER_FEATURE_FLAGS=" + ("CARPLAY_LYRICS" if arguments.carplay_lyrics else ""),
        *(["BACKWATER_IOS_ENTITLEMENTS=Config/Backwater-iOS-CarPlay.entitlements", "BACKWATER_SIRI=YES"] if config.get("carplay") else []))

    options.write_bytes(plistlib.dumps({
        "method": "app-store-connect", "destination": "upload", "teamID": config["team_id"],
        "signingStyle": "manual", "signingCertificate": identity,
        "provisioningProfiles": {bundle_id: config["profile"], bundle_id + ".widget": config["widget_profile"],
                                 bundle_id + ".watchkitapp": config["watch_profile"]},
        "manageAppVersionAndBuildNumber": False, "uploadSymbols": True,
    }))
    print(f"build {number}: uploading")
    run("xcodebuild", "-exportArchive", "-archivePath", archive, "-exportOptionsPlist", options,
        "-exportPath", export, "-authenticationKeyPath", config["key_path"],
        "-authenticationKeyID", config["key_id"], "-authenticationKeyIssuerID", config["issuer_id"])

    if arguments.no_wait:
        print(f"build {number}: uploaded")
        return
    print(f"build {number}: waiting for Apple to process it")
    deadline = time.monotonic() + 1800
    state, build_id = "", ""
    while time.monotonic() < deadline:
        found = builds(config, number)
        if found:
            build_id, state = found[0]["id"], found[0]["attributes"]["processingState"]
            if state != "PROCESSING":
                break
        else:
            upload = upload_state(config, number)
            if upload.get("state") == "FAILED":
                problems = [str(item.get("description") or item.get("code")) for item in upload.get("errors", [])]
                sys.exit(f"build {number}: Apple rejected the upload\n" + "\n".join(problems))
        time.sleep(30)
    if state in ("", "PROCESSING"):
        sys.exit(f"build {number}: uploaded, but Apple is still processing it. Do not upload it again, check TestFlight later")
    if state != "VALID":
        sys.exit(f"build {number}: processing ended as {state}")
    if config.get("beta_group_id"):
        api(config, "POST", f"/v1/betaGroups/{config['beta_group_id']}/relationships/builds",
            {"data": [{"type": "builds", "id": build_id}]})
        print(f"build {number}: added to the TestFlight group")
    print(f"build {number}: ready in TestFlight")


if __name__ == "__main__":
    main()
