# Prepares App Store signing through the App Store Connect API, with no Mac or Xcode login.
# Registers the bundle id, makes a distribution certificate from csr.pem and an App Store
# profile, and checks that the app exists in App Store Connect.
# Writes dist.cer, app.mobileprovision and app_exists into the current folder.
import base64, json, os, sys, time, urllib.request, urllib.error
import jwt

KEY_ID = os.environ["ASC_KEY_ID"]
ISSUER = os.environ["ASC_ISSUER_ID"]
P8 = os.environ["ASC_KEY_P8"]
BUNDLE = os.environ["BUNDLE_ID"]
API = "https://api.appstoreconnect.apple.com/v1"
PROFILE_NAME = "Privat AI App Store (CI)"

def token():
    now = int(time.time())
    return jwt.encode({"iss": ISSUER, "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
                      P8, algorithm="ES256", headers={"kid": KEY_ID, "typ": "JWT"})

def call(method, path, body=None):
    req = urllib.request.Request(API + path, method=method,
                                 data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + token(),
                                          "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path} failed {e.code}: {e.read().decode()[:800]}")

# Bundle id
found = [b for b in call("GET", f"/bundleIds?filter[identifier]={BUNDLE}&limit=200")["data"]
         if b["attributes"]["identifier"] == BUNDLE]
if found:
    bundle_id = found[0]["id"]
else:
    bundle_id = call("POST", "/bundleIds", {"data": {"type": "bundleIds", "attributes":
                     {"identifier": BUNDLE, "name": "Privat AI", "platform": "IOS"}}})["data"]["id"]
    print("Registered bundle id", BUNDLE)

# Distribution certificate. The private key lives only in this run, so a new certificate is
# made each time. Apple allows few, so the oldest is revoked once two exist. Revoking does not
# touch builds already on TestFlight or the App Store.
certs = call("GET", "/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=200")["data"]
certs.sort(key=lambda c: c["attributes"]["expirationDate"])
while len(certs) >= 2:
    old = certs.pop(0)
    call("DELETE", f"/certificates/{old['id']}")
    print("Revoked older distribution certificate", old["attributes"]["serialNumber"])
csr = open("csr.pem").read()
cert = call("POST", "/certificates", {"data": {"type": "certificates", "attributes":
            {"certificateType": "DISTRIBUTION", "csrContent": csr}}})["data"]
open("dist.cer", "wb").write(base64.b64decode(cert["attributes"]["certificateContent"]))

# App Store profile, remade for the new certificate
for p in call("GET", f"/profiles?filter[name]={urllib.parse.quote(PROFILE_NAME)}&limit=200")["data"]:
    call("DELETE", f"/profiles/{p['id']}")
profile = call("POST", "/profiles", {"data": {"type": "profiles",
               "attributes": {"name": PROFILE_NAME, "profileType": "IOS_APP_STORE"},
               "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_id}},
                                 "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}}})["data"]
open("app.mobileprovision", "wb").write(base64.b64decode(profile["attributes"]["profileContent"]))

apps = call("GET", f"/apps?filter[bundleId]={BUNDLE}")["data"]
open("app_exists", "w").write("yes" if apps else "no")
print("App record:", apps[0]["attributes"]["name"] if apps else "missing")
