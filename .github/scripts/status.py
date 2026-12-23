# Prints where the builds stand in TestFlight. Reads only; prints no tester names.
import json, os, time, urllib.request, urllib.error
import jwt
API = "https://api.appstoreconnect.apple.com/v1"
def get(path):
    now = int(time.time())
    t = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
                   os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})
    try:
        with urllib.request.urlopen(urllib.request.Request(API + path, headers={"Authorization": "Bearer " + t})) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        print("STATUS error", path.split("?")[0], e.code, e.read().decode()[:300])
        return {"data": []}
app = get("/apps?filter[bundleId]=" + os.environ["BUNDLE_ID"])["data"][0]["id"]
for b in get(f"/builds?filter[app]={app}&sort=-uploadedDate&limit=5")["data"]:
    a = b["attributes"]
    d = get(f"/builds/{b['id']}/buildBetaDetail")["data"]
    s = d["attributes"] if d else {}
    print("STATUS build", a["version"], a["processingState"], "uploaded", a["uploadedDate"], "expired", a["expired"],
          "encryption", a.get("usesNonExemptEncryption"), "internal", s.get("internalBuildState"), "external", s.get("externalBuildState"))
for g in get(f"/apps/{app}/betaGroups")["data"]:
    a = g["attributes"]
    builds = [] if a.get("hasAccessToAllBuilds") else [b["attributes"]["version"] for b in get(f"/betaGroups/{g['id']}/builds?limit=20")["data"]]
    testers = len(get(f"/betaGroups/{g['id']}/betaTesters?limit=200")["data"])
    print("STATUS group internal", a["isInternalGroup"], "all builds", a.get("hasAccessToAllBuilds"), "builds", builds, "testers", testers)
