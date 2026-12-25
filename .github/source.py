"""Writes the file from which PocketDesk, SideStore and AltStore learn about a new version: source.py <ipa> <download address> <out>
Everything they check before installing is read from the app itself, so it can't differ."""
import datetime, hashlib, json, pathlib, plistlib, re, sys, zipfile

ipa, address, out = sys.argv[1:]
data = pathlib.Path(ipa).read_bytes()
with zipfile.ZipFile(ipa) as z:
    name = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(z.read(name))
home = address.split("/releases/")[0]
raw = home.replace("//github.com/", "//raw.githubusercontent.com/") + "/main/"
icon = raw + "Assets.xcassets/AppIcon.appiconset/icon.png"
section = re.split(r"^## .*$", pathlib.Path("CHANGES.md").read_text(encoding="utf-8"), flags=re.M)[1]
news = "\n".join(re.sub(r"^- ", "• ", line) for line in section.strip().splitlines())
about = "A desktop for an iPhone connected to a monitor. The phone becomes the mouse pad. Without a monitor the desktop fills the phone."
json.dump({
    "name": "PocketDesk", "subtitle": "A desktop for your iPhone", "iconURL": icon, "website": home, "tintColor": "#4C8DFF",
    "apps": [{
        "name": info["CFBundleDisplayName"], "bundleIdentifier": info["CFBundleIdentifier"], "developerName": home.split("/")[3],
        "subtitle": "A desktop for your iPhone", "localizedDescription": about, "iconURL": icon, "tintColor": "#4C8DFF", "category": "utilities",
        "versions": [{
            "version": info["CFBundleShortVersionString"], "buildVersion": info["CFBundleVersion"],
            "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "localizedDescription": news,
            "downloadURL": address, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(), "minOSVersion": info["MinimumOSVersion"],
        }],
        "appPermissions": {"entitlements": [], "privacy": {k: v for k, v in sorted(info.items()) if k.endswith("UsageDescription")}},
    }],
    "news": [],
}, open(out, "w", encoding="utf-8"), indent=2, ensure_ascii=False)
