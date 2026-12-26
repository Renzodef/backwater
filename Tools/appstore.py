#!/usr/bin/env python3
"""Fill in the App Store page of the iOS app from AppStore/, and send a version to App Review.

    python3 Tools/appstore.py status
    python3 Tools/appstore.py prepare --build 12
    python3 Tools/appstore.py submit
python3 Tools/appstore.py withdraw
"""
import argparse
import hashlib
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

from testflight import API, ROOT, load_config, token

STORE = ROOT / "AppStore"
DISPLAY_TYPES = {"iphone": "APP_IPHONE_67", "ipad": "APP_IPAD_PRO_3GEN_129", "watch": "APP_WATCH_SERIES_10"}
CONTACT = {"first_name": "contactFirstName", "last_name": "contactLastName", "phone": "contactPhone", "email": "contactEmail"}
config = {}


class Refused(Exception):
    def __init__(self, status, errors):
        super().__init__(f"HTTP {status}: " + "; ".join(errors))
        self.status = status


def call(method, path, body=None):
    request = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                     headers={"Authorization": "Bearer " + token(config), "Accept": "application/json",
                                              "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            raw = response.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        try:
            payload = json.loads(error.read()).get("errors", [])
        except ValueError:
            payload = []
        errors = [item.get("detail") or item.get("title", "") for item in payload]
        for item in payload:
            for more in item.get("meta", {}).get("associatedErrors", {}).values():
                errors += [entry.get("detail") or entry.get("title", "") for entry in more]
        raise Refused(error.code, errors) from None


def get(path, **query):
    return call("GET", path + ("?" + urllib.parse.urlencode(query) if query else "")).get("data")


def get_or_none(path, **query):
    """For things that Apple answers with 404 until they are set for the first time."""
    try:
        return get(path, **query)
    except Refused as problem:
        if problem.status != 404:
            raise
        return None


def resource(kind, attributes=None, identifier=None, **relationships):
    data = {"type": kind}
    if identifier:
        data["id"] = identifier
    if attributes:
        data["attributes"] = attributes
    if relationships:
        data["relationships"] = {name: {"data": value} for name, value in relationships.items()}
    return {"data": data}


def link(kind, identifier):
    return {"type": kind, "id": identifier}


def patch(kind, identifier, attributes=None, **relationships):
    return call("PATCH", f"/v1/{kind}/{identifier}", resource(kind, attributes, identifier, **relationships))


def post(kind, attributes=None, **relationships):
    return call("POST", f"/v1/{kind}", resource(kind, attributes, **relationships))["data"]


def current_version(creates=False):
    """The version that can still be edited. A new one starts with `prepare`, when the last one is on the store."""
    versions = get(f"/v1/apps/{config['app_id']}/appStoreVersions", **{"filter[platform]": "IOS", "limit": 5})
    editable = [item for item in versions if item["attributes"]["appVersionState"] in
                ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY")]
    if not editable and creates and all(item["attributes"]["appVersionState"] in ("READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION") for item in versions):
        print(f"new version {marketing_version()}")
        return post("appStoreVersions", {"platform": "IOS", "versionString": marketing_version()}, app=link("apps", config["app_id"]))
    if not editable:
        sys.exit("No version can be edited: " + ", ".join(f"{item['attributes']['versionString']} {item['attributes']['appVersionState']}" for item in versions))
    return editable[0]


def marketing_version():
    return re.search(r'^VERSION = "(.+)"$', (ROOT / "Tools/generate_project.py").read_text(), re.M).group(1)


def prepare_texts(metadata, version):
    patch("appStoreVersions", version["id"], {"versionString": marketing_version(), **metadata["version"]})
    existing = {item["attributes"]["locale"]: item["id"] for item in get(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")}
    for locale, texts in metadata["localizations"].items():
        attributes = {name: texts[name] for name in ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl")}
        if texts.get("whatsNew"):
            attributes["whatsNew"] = texts["whatsNew"]
        if locale in existing:
            patch("appStoreVersionLocalizations", existing[locale], attributes)
        else:
            existing[locale] = post("appStoreVersionLocalizations", {"locale": locale, **attributes},
                                    appStoreVersion=link("appStoreVersions", version["id"]))["id"]
        print(f"{locale}: texts")
    return existing


def prepare_app(metadata):
    app = config["app_id"]
    patch("apps", app, {"contentRightsDeclaration": metadata["contentRightsDeclaration"]})
    info = next(item for item in get(f"/v1/apps/{app}/appInfos") if item["attributes"]["state"] != "READY_FOR_DISTRIBUTION")
    patch("appInfos", info["id"], primaryCategory=link("appCategories", metadata["primaryCategory"]))
    patch("ageRatingDeclarations", get(f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["id"], metadata["ageRating"])
    existing = {item["attributes"]["locale"]: item["id"] for item in get(f"/v1/appInfos/{info['id']}/appInfoLocalizations")}
    for locale, texts in metadata["localizations"].items():
        attributes = {"name": texts["name"], "subtitle": texts["subtitle"], "privacyPolicyUrl": metadata["privacyPolicyUrl"]}
        if locale in existing:
            patch("appInfoLocalizations", existing[locale], attributes)
        else:
            post("appInfoLocalizations", {"locale": locale, **attributes}, appInfo=link("appInfos", info["id"]))
    print("category, age rating, content rights, name, subtitle and privacy policy")


def prepare_price(metadata):
    """Free, in every country except the excluded ones. China asks for a licence that a player like this does not have."""
    app, territory = config["app_id"], metadata["baseTerritory"]
    if not get_or_none(f"/v1/appPriceSchedules/{app}/manualPrices", limit=1):
        points = get(f"/v1/apps/{app}/appPricePoints", **{"filter[territory]": territory, "limit": 200})
        free = next(item for item in points if float(item["attributes"]["customerPrice"]) == 0)
        body = resource("appPriceSchedules", app=link("apps", app), baseTerritory=link("territories", territory), manualPrices=[link("appPrices", "${free}")])
        body["included"] = [resource("appPrices", {"startDate": None}, "${free}", appPricePoint=link("appPricePoints", free["id"]))["data"]]
        call("POST", "/v1/appPriceSchedules", body)
        print("price: free")
    if not get_or_none(f"/v1/apps/{app}/appAvailabilityV2"):
        names = [item["id"] for item in get("/v1/territories", limit=200)]
        body = resource("appAvailabilities", {"availableInNewTerritories": True}, app=link("apps", app),
                        territoryAvailabilities=[link("territoryAvailabilities", "${" + name + "}") for name in names])
        body["included"] = [resource("territoryAvailabilities", {"available": name not in metadata["excludedTerritories"]}, "${" + name + "}", territory=link("territories", name))["data"]
                            for name in names]
        call("POST", "/v2/appAvailabilities", body)
        print(f"available in {len(set(names) - set(metadata['excludedTerritories']))} territories")


def upload_screenshot(set_id, path):
    data = path.read_bytes()
    shot = post("appScreenshots", {"fileName": path.name, "fileSize": len(data)}, appScreenshotSet=link("appScreenshotSets", set_id))
    for part in shot["attributes"]["uploadOperations"]:
        request = urllib.request.Request(part["url"], method=part["method"], data=data[part["offset"]:part["offset"] + part["length"]],
                                         headers={item["name"]: item["value"] for item in part["requestHeaders"]})
        urllib.request.urlopen(request, timeout=120).close()
    patch("appScreenshots", shot["id"], {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()})
    return shot["id"]


def prepare_screenshots(localizations):
    """Replaces the pictures only where they differ from the ones in the repository."""
    uploaded = []
    for locale, identifier in localizations.items():
        sets = {item["attributes"]["screenshotDisplayType"]: item["id"] for item in get(f"/v1/appStoreVersionLocalizations/{identifier}/appScreenshotSets")}
        for folder, display in DISPLAY_TYPES.items():
            files = sorted((STORE / "screenshots" / locale / folder).glob("*.png"))
            if not files:
                sys.exit(f"No pictures for {locale} {folder}. Run Tools/store_screenshots.sh")
            set_id = sets.get(display) or post("appScreenshotSets", {"screenshotDisplayType": display},
                                               appStoreVersionLocalization=link("appStoreVersionLocalizations", identifier))["id"]
            present = get(f"/v1/appScreenshotSets/{set_id}/appScreenshots")
            if [item["attributes"]["sourceFileChecksum"] for item in present] == [hashlib.md5(file.read_bytes()).hexdigest() for file in files]:
                continue
            for item in present:
                call("DELETE", f"/v1/appScreenshots/{item['id']}")
            uploaded += [upload_screenshot(set_id, file) for file in files]
            print(f"{locale}: {len(files)} pictures for {folder}")
    deadline = time.monotonic() + 300
    while uploaded and time.monotonic() < deadline:
        states = {item: get(f"/v1/appScreenshots/{item}")["attributes"]["assetDeliveryState"] for item in uploaded}
        failed = [state for state in states.values() if state["state"] == "FAILED"]
        if failed:
            sys.exit(f"Apple refused a picture: {failed[0].get('errors')}")
        uploaded = [item for item, state in states.items() if state["state"] != "COMPLETE"]
        if uploaded:
            time.sleep(5)
    if uploaded:
        sys.exit("Apple is still processing the pictures. Run prepare again later")


def attach_build(version, number):
    found = get("/v1/builds", **{"filter[app]": config["app_id"], "filter[version]": number, "filter[preReleaseVersion.version]": marketing_version()})
    if not found or found[0]["attributes"]["processingState"] != "VALID":
        sys.exit(f"Build {number} of version {marketing_version()} is not ready")
    call("PATCH", f"/v1/appStoreVersions/{version['id']}/relationships/build", {"data": link("builds", found[0]["id"])})
    print(f"build {number} attached")


def submit(version):
    contact = config.get("review_contact") or {}
    if any(not contact.get(name) for name in CONTACT):
        sys.exit("The signing configuration lacks review_contact with " + ", ".join(CONTACT))
    attributes = {CONTACT[name]: contact[name] for name in CONTACT}
    attributes |= {"demoAccountRequired": False, "notes": (STORE / "review-notes.txt").read_text().strip()}
    detail = get_or_none(f"/v1/appStoreVersions/{version['id']}/appStoreReviewDetail")
    if detail:
        patch("appStoreReviewDetails", detail["id"], attributes)
    else:
        post("appStoreReviewDetails", attributes, appStoreVersion=link("appStoreVersions", version["id"]))
    app = config["app_id"]
    waiting = get("/v1/reviewSubmissions", **{"filter[app]": app, "filter[platform]": "IOS", "filter[state]": "READY_FOR_REVIEW"})
    submission = waiting[0] if waiting else post("reviewSubmissions", {"platform": "IOS"}, app=link("apps", app))
    if not get(f"/v1/reviewSubmissions/{submission['id']}/items"):
        post("reviewSubmissionItems", reviewSubmission=link("reviewSubmissions", submission["id"]),
             appStoreVersion=link("appStoreVersions", version["id"]))
    state = patch("reviewSubmissions", submission["id"], {"submitted": True})["data"]["attributes"]["state"]
    print(f"version {version['attributes']['versionString']} sent to App Review: {state}")


def withdraw():
    """Takes back the iOS version that waits for App Review, so that it can be changed and sent again."""
    waiting = get("/v1/reviewSubmissions", **{"filter[app]": config["app_id"], "filter[platform]": "IOS", "filter[state]": "WAITING_FOR_REVIEW"})
    if not waiting:
        sys.exit("No version waits for App Review")
    patch("reviewSubmissions", waiting[0]["id"], {"canceled": True})
    deadline = time.monotonic() + 120
    while (state := get(f"/v1/reviewSubmissions/{waiting[0]['id']}")["attributes"]["state"]) == "CANCELING":
        if time.monotonic() > deadline:
            sys.exit("Apple is still taking it back. Look at the status later")
        time.sleep(5)
    print(f"submission {state}, version {current_version()['attributes']['appVersionState']}")


def status():
    for item in get(f"/v1/apps/{config['app_id']}/appStoreVersions", limit=10):
        print(item["attributes"]["platform"], item["attributes"]["versionString"], item["attributes"]["appVersionState"])
    for item in get("/v1/reviewSubmissions", **{"filter[app]": config["app_id"]}):
        print("submission", item["attributes"]["submittedDate"], item["attributes"]["state"])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=("status", "prepare", "submit", "withdraw"))
    parser.add_argument("--build", type=int, help="prepare: the build number to attach")
    arguments = parser.parse_args()
    config.update(load_config())
    try:
        if arguments.command == "status":
            status()
        elif arguments.command == "submit":
            submit(current_version())
        elif arguments.command == "withdraw":
            withdraw()
        else:
            metadata = json.loads((STORE / "metadata.json").read_text())
            version = current_version(creates=True)
            localizations = prepare_texts(metadata, version)
            prepare_app(metadata)
            prepare_price(metadata)
            prepare_screenshots(localizations)
            if arguments.build:
                attach_build(version, arguments.build)
    except Refused as problem:
        sys.exit(str(problem))


if __name__ == "__main__":
    main()
