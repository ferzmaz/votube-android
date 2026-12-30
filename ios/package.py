"""Build an AltStore Classic / SideStore source for the IPA being released."""
import datetime
import json
import pathlib
import plistlib
import subprocess
import sys
import zipfile

out = pathlib.Path(sys.argv[1])
ipa, = out.glob("*.ipa")
with zipfile.ZipFile(ipa) as archive:
    app = "Payload/VOTube.app/"
    info = plistlib.loads(archive.read(app + "Info.plist"))
    for name in ("VOTube", "vot_ios_bridge.js", "ios_shell.js", "app_shell.js", "vot-min.user.js", "votube_extensions.js",
                 "THIRD_PARTY_VOT_LICENSE.txt", "Assets.car"):
        assert archive.getinfo(app + name).file_size > 0, name
version = info["CFBundleShortVersionString"]
assert ipa.name == f"VOTube-v{version}.ipa"
ipa = ipa.rename(out / f"VOTube-iOS-v{version}.ipa")
repo = "ferzmaz/votube"
base = f"https://github.com/{repo}/releases"
icon = f"https://raw.githubusercontent.com/{repo}/main/ios/icon.png"
release = dict(version=version, date=datetime.date.today().isoformat(),
               downloadURL=f"{base}/download/ios-v{version}/{ipa.name}",
               size=ipa.stat().st_size, minOSVersion=info["MinimumOSVersion"])
app = dict(name="VOTube", bundleIdentifier=info["CFBundleIdentifier"], developerName="ferzmaz",
           subtitle="YouTube with voice-over translation",
           localizedDescription="YouTube with voice-over translation, a mini player and background playback. Based on VOTube by Kanoel7.",
           iconURL=icon, tintColor="FF443A", versions=[release],
           appPermissions=dict(entitlements=[], privacy={}))
source = dict(name="VOTube", identifier="com.youtubetranslator.source", iconURL=icon, apps=[app], news=[],
              sourceURL=f"https://raw.githubusercontent.com/{repo}/main/ios/source.json")
(out / "source.json").write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")

# The package is ready at this point; the checks only add a report next to it.
subprocess.run(["bash", str(pathlib.Path(__file__).with_name("check_iphone.sh")), str(out)], check=False)
