#!/usr/bin/env python3
"""Run native iPhone UI tests on a new simulator. Requires Xcode, an iOS runtime and OpenSSL."""
import argparse
import json
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
TARGET = "TripPlotNativePreview"
ORIGIN = "https://localhost:19471"


def run(*args, capture=False, **kwargs):
    return subprocess.run(args, cwd=ROOT, text=True, check=True,
                          stdout=subprocess.PIPE if capture else None, **kwargs).stdout


def simulator_type(runtime_id):
    runtimes = json.loads(run("xcrun", "simctl", "list", "runtimes", "-j", capture=True))["runtimes"]
    available = [r for r in runtimes if r["isAvailable"] and r["platform"] == "iOS"]
    if runtime_id:
        available = [r for r in available if r["identifier"] == runtime_id]
    # Use the tested runtime where installed, otherwise use the newest compatible iPhone.
    for runtime in sorted(available, key=lambda r: (r["version"] == "26.5", tuple(map(int, r["version"].split(".")))), reverse=True):
        phones = [t for t in runtime["supportedDeviceTypes"] if t["productFamily"] == "iPhone"]
        if phones:
            return phones[0]["identifier"], runtime["identifier"]
    raise SystemExit("Install an iPhone simulator runtime in Xcode or select an installed --runtime.")


def make_certificates(directory):
    ca_config = directory / "ca.cnf"
    ca_config.write_text("[req]\nprompt=no\ndistinguished_name=dn\nx509_extensions=ca\n[dn]\n"
                         "CN=TripPlot temporary test CA\n[ca]\nbasicConstraints=critical,CA:true\n"
                         "keyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\n")
    leaf_config = directory / "leaf.cnf"
    leaf_config.write_text("subjectAltName=DNS:localhost,IP:127.0.0.1\nextendedKeyUsage=serverAuth\n"
                           "basicConstraints=critical,CA:false\nkeyUsage=digitalSignature,keyEncipherment\n"
                           "subjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always\n")
    ca, ca_key = directory / "ca.pem", directory / "ca.key"
    cert, key, csr = directory / "server.pem", directory / "server.key", directory / "server.csr"
    run("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-sha256",
        "-config", ca_config, "-keyout", ca_key, "-out", ca)
    run("openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=localhost",
        "-keyout", key, "-out", csr)
    run("openssl", "x509", "-req", "-in", csr, "-CA", ca, "-CAkey", ca_key, "-CAcreateserial",
        "-days", "2", "-sha256", "-extfile", leaf_config, "-out", cert)
    return ca, cert, key


def configure_tests(manifest, sharing):
    with manifest.open("rb") as source:
        data = plistlib.load(source)
    if "TestConfigurations" in data:
        targets = [target for config in data["TestConfigurations"] for target in config["TestTargets"]]
    else:
        targets = [data[TARGET + "UITests"]]
    for target in targets:
        target.setdefault("EnvironmentVariables", {})["TRIPPLOT_SHARING_FIXTURE"] = "localhost:19471" if sharing else ""
    with manifest.open("wb") as output:
        plistlib.dump(data, output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--without-sharing", action="store_true", help="explicitly skip the four local HTTPS tests")
    parser.add_argument("--runtime", help="installed CoreSimulator iOS runtime identifier")
    parser.add_argument("--result", type=Path, help="new .xcresult path (default: a fresh temporary results directory)")
    args = parser.parse_args()
    result = (args.result or Path(tempfile.mkdtemp(prefix="tripplot-ui-results-")) / "NativeUI.xcresult").resolve()
    if result.exists():
        parser.error("--result must be a new path")
    result.parent.mkdir(parents=True, exist_ok=True)
    print("XCResult:", result, flush=True)
    device, runtime = simulator_type(args.runtime)
    sharing = not args.without_sharing
    with tempfile.TemporaryDirectory(prefix="tripplot-ui-") as tmp:
        work = Path(tmp)
        sim = None
        server = None
        try:
            if sharing:
                ca, cert, key = make_certificates(work)
                server = subprocess.Popen([sys.executable, ROOT / "tests/fixtures/native-sharing-server.py", cert, key])
                for _ in range(50):
                    if server.poll() is not None:
                        raise RuntimeError("Fixture exited before startup. Check availability of loopback port 19471.")
                    probe = subprocess.run(["curl", "--noproxy", "*", "--silent", "--fail", "--max-time", "1",
                                            "--cacert", ca, ORIGIN + "/api/config"], capture_output=True)
                    if probe.returncode == 0 and json.loads(probe.stdout).get("supabaseUrl") == ORIGIN:
                        break
                    time.sleep(.1)
                else:
                    raise RuntimeError("Local HTTPS fixture did not become ready.")
            sim = run("xcrun", "simctl", "create", "TripPlot UI " + uuid.uuid4().hex[:10], device, runtime, capture=True).strip()
            print("Temporary simulator:", sim, runtime, flush=True)
            run("xcrun", "simctl", "boot", sim)
            run("xcrun", "simctl", "bootstatus", sim, "-b")
            # Files runs in a system process; set its language before staging picker fixtures.
            run("xcrun", "simctl", "spawn", sim, "defaults", "write", "NSGlobalDomain", "AppleLanguages", "-array", "ko", "en")
            run("xcrun", "simctl", "spawn", sim, "defaults", "write", "NSGlobalDomain", "AppleLocale", "ko_KR")
            run("xcrun", "simctl", "shutdown", sim)
            run("xcrun", "simctl", "boot", sim)
            run("xcrun", "simctl", "bootstatus", sim, "-b")
            if sharing:
                run("xcrun", "simctl", "keychain", sim, "add-root-cert", ca)
            derived = work / "DerivedData"
            run("xcodebuild", "-project", "ios/TravelPlaner.xcodeproj", "-scheme", TARGET, "-destination", "id=" + sim,
                "-derivedDataPath", derived, "CODE_SIGNING_ALLOWED=YES", "TRIPPLOT_MAPS_API_KEY=",
                "TRIPPLOT_NATIVE_WEB_URL=" + (ORIGIN if sharing else "https://127.0.0.1:1"), "build-for-testing")
            products = derived / "Build/Products"
            app = products / "Debug-iphonesimulator" / (TARGET + ".app")
            run("codesign", "--verify", app)
            run("xcrun", "simctl", "install", sim, app)
            data = run("xcrun", "simctl", "get_app_container", sim, "com.travelplaner.app.nativepreview", "data", capture=True)
            docs = Path(data.strip()) / "Documents" / "00-TripPlot-Backup-Fixtures"
            docs.mkdir(parents=True, exist_ok=True)
            for name, source in [("invalid", "invalid-backup"), ("legacy", "legacy-trip-backup"), ("android", "android-export")]:
                shutil.copyfile(ROOT / "contracts/native/fixtures" / (source + ".json"), docs / ("stage2-" + name + ".json"))
            manifest, = products.glob(TARGET + "_*.xctestrun")
            configure_tests(manifest, sharing)
            run("xcodebuild", "-xctestrun", manifest, "-destination", "id=" + sim, "-parallel-testing-enabled", "NO",
                "-testLanguage", "ko", "-testRegion", "KR", "-collect-test-diagnostics", "never",
                "-resultBundlePath", result, "test-without-building")
            summary = json.loads(run("xcrun", "xcresulttool", "get", "test-results", "summary", "--path", result, capture=True))
            expected_skips = 0 if sharing else 4
            if summary["passedTests"] < 1 or summary["skippedTests"] != expected_skips:
                raise RuntimeError(f"UI tests passed {summary['passedTests']}, skipped {summary['skippedTests']} (expected {expected_skips} skips).")
        finally:
            if server is not None and server.poll() is None:
                server.terminate()
                server.wait()
            if sim:
                subprocess.run(["xcrun", "simctl", "shutdown", sim], check=False)
                run("xcrun", "simctl", "delete", sim)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    main()
