#!/usr/bin/env python3
"""Uploads a bundle to a Google Play track with the Android Publisher API (no extra libraries).

  python3 tools/play_upload.py build/play/tinker-<code>.aab [--track internal] [--status completed|draft]
          [--mapping build/play/mapping-<code>.txt] [--notes "What's new text"]

Access token, first that is set:
  PLAY_ACCESS_TOKEN                       a token with the androidpublisher scope
  PLAY_SERVICE_ACCOUNT_KEY_FILE=<path>    a service account JSON key file (GitHub upload job); the key is signed
                                          locally with openssl and only Google's token endpoint sees the signature
  PLAY_SERVICE_ACCOUNT=<sa email>         gcloud's current identity mints one for that service account
                                          (needs Service Account Token Creator on it); the service account must be
                                          a Play Console user with release permission for this app
Track guard: PLAY_ALLOWED_TRACKS=internal[,alpha,...] refuses any other track before anything is sent (the GitHub
upload job sets it to internal, so CI can never touch production).
Package: PLAY_PACKAGE (default my.otono.tinker). Production uploads default to status "draft", so the release
is reviewed in Play Console and sent for review by a person.
"""
import argparse, base64, json, os, subprocess, sys, tempfile, time, urllib.parse, urllib.request

PACKAGE = os.environ.get("PLAY_PACKAGE", "my.otono.tinker")
API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/" + PACKAGE
UPLOAD = "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/" + PACKAGE
SCOPE = "https://www.googleapis.com/auth/androidpublisher"


def b64url(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def token_from_key_file(path):
    with open(path) as f:
        key = json.load(f)
    uri = key.get("token_uri", "https://oauth2.googleapis.com/token")
    now = int(time.time())
    head = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
    claims = b64url(json.dumps({"iss": key["client_email"], "scope": SCOPE, "aud": uri,
                                "iat": now, "exp": now + 1800}).encode())
    with tempfile.TemporaryDirectory() as d:
        pem = os.path.join(d, "k.pem")
        fd = os.open(pem, os.O_WRONLY | os.O_CREAT, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(key["private_key"])
        sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", pem], input=(head + "." + claims).encode(),
                             capture_output=True, check=True).stdout
    body = urllib.parse.urlencode({"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                                   "assertion": head + "." + claims + "." + b64url(sig)}).encode()
    try:
        return json.load(urllib.request.urlopen(urllib.request.Request(uri, data=body)))["access_token"]
    except urllib.error.HTTPError as e:
        sys.exit("could not get a Play token for %s: %s %s" % (key["client_email"], e.code, e.read().decode()[:300]))


def token():
    if os.environ.get("PLAY_ACCESS_TOKEN"):
        return os.environ["PLAY_ACCESS_TOKEN"]
    if os.environ.get("PLAY_SERVICE_ACCOUNT_KEY_FILE"):
        return token_from_key_file(os.environ["PLAY_SERVICE_ACCOUNT_KEY_FILE"])
    sa = os.environ.get("PLAY_SERVICE_ACCOUNT")
    if not sa:
        sys.exit("set PLAY_ACCESS_TOKEN, PLAY_SERVICE_ACCOUNT_KEY_FILE or PLAY_SERVICE_ACCOUNT")
    me = subprocess.check_output(["gcloud", "auth", "print-access-token"], text=True).strip()
    body = json.dumps({"scope": [SCOPE], "lifetime": "1800s"}).encode()
    req = urllib.request.Request(
        "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/%s:generateAccessToken" % sa,
        data=body, headers={"Authorization": "Bearer " + me, "Content-Type": "application/json"})
    try:
        return json.load(urllib.request.urlopen(req))["accessToken"]
    except urllib.error.HTTPError as e:
        sys.exit("could not get a Play token for %s: %s %s" % (sa, e.code, e.read().decode()[:300]))


def call(method, url, tok, data=None, ctype="application/json"):
    if isinstance(data, (dict, list)):
        data = json.dumps(data).encode()
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": ctype})
    try:
        raw = urllib.request.urlopen(req, timeout=600).read()
        return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit("%s %s -> %s %s" % (method, url.split("?")[0], e.code, e.read().decode()[:500]))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("aab")
    ap.add_argument("--track", default="internal")
    ap.add_argument("--status", default=None)
    ap.add_argument("--mapping", default=None)
    ap.add_argument("--notes", default=None)
    ap.add_argument("--name", default=None)
    a = ap.parse_args()
    allowed = [t.strip() for t in os.environ.get("PLAY_ALLOWED_TRACKS", "").split(",") if t.strip()]
    if allowed and a.track not in allowed:
        sys.exit("track %r is not allowed here (PLAY_ALLOWED_TRACKS=%s)" % (a.track, ",".join(allowed)))
    status = a.status or ("draft" if a.track == "production" else "completed")
    tok = token()
    edit = call("POST", API + "/edits", tok, {})["id"]
    with open(a.aab, "rb") as f:
        bundle = call("POST", UPLOAD + "/edits/%s/bundles?uploadType=media" % edit, tok, f.read(),
                      "application/octet-stream")
    code = bundle["versionCode"]
    print("uploaded versionCode", code)
    if a.mapping and os.path.exists(a.mapping):
        with open(a.mapping, "rb") as f:
            call("POST", UPLOAD + "/edits/%s/apks/%s/deobfuscationFiles/proguard?uploadType=media" % (edit, code),
                 tok, f.read(), "application/octet-stream")
        print("deobfuscation file attached")
    release = {"versionCodes": [str(code)], "status": status}
    if a.name:
        release["name"] = a.name
    if a.notes:
        release["releaseNotes"] = [{"language": "en-US", "text": a.notes}]
    call("PUT", API + "/edits/%s/tracks/%s" % (edit, a.track), tok, {"track": a.track, "releases": [release]})
    call("POST", API + "/edits/%s:commit" % edit, tok, b"")
    print("committed: %s on track %s (%s)" % (code, a.track, status))


if __name__ == "__main__":
    main()
