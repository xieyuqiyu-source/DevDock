#!/usr/bin/env python3
"""用临时公钥、独立应用 ID 和本机 HTTP 服务验证 Sparkle 的真实安装路径。"""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os
import plistlib
import subprocess
import tempfile
import threading
import time
import uuid

root = Path(__file__).resolve().parent.parent
build = root / ".build"
tools = build / "artifacts/sparkle/Sparkle/bin"
app = root / "dist/universal/DevDock.app"


def run(*args, **kwargs):
    return subprocess.run(args, check=True, timeout=60, **kwargs)


def test(work):
    cli = work / "sparkle-cli"
    framework_dir = app / "Contents/Frameworks"
    # Sparkle 的 SwiftPM 包提供命令行工具源码，不含编译好的 sparkle-cli。
    run("xcrun", "clang", "-fobjc-arc", "-fmodules", "-DSPU_OBJC_DIRECT_MEMBERS=", "-DSPU_OBJC_DIRECT=",
        "-F", framework_dir, "-Xlinker", "-rpath", "-Xlinker", framework_dir,
        "-framework", "Cocoa", "-framework", "Sparkle",
        *sorted((build / "checkouts/Sparkle/sparkle-cli").glob("*.m")), "-o", cli)
    key = work / "test.key"
    public = run("swift", "-e", """
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print(key.publicKey.rawRepresentation.base64EncodedString())
""", key, stdout=subprocess.PIPE, text=True).stdout.strip()
    serve = work / "downloads"
    serve.mkdir()
    bundle = "cn.xieyuqiyu.devdock.test" + uuid.uuid4().hex
    target = work / "DevDock.app"
    source = work / "new" / "DevDock.app"
    archive = serve / "DevDock.zip"
    feed = serve / "appcast.xml"
    info = Path("Contents/Info.plist")
    with ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=str(serve))) as server:
        prefix = f"http://127.0.0.1:{server.server_port}/"
        for dest, number in [(target, 1), (source, 2)]:
            run("ditto", app, dest)
            data = plistlib.loads((dest / info).read_bytes())
            assert data["SURequireSignedFeed"] and data["SUVerifyUpdateBeforeExtraction"]
            assert data["SURequireFeedBundleIdentifier"] and data["SUFeedURL"].startswith("https://")
            data.update(CFBundleIdentifier=bundle, CFBundleVersion=str(number),
                        CFBundleShortVersionString=f"0.0.{number}", SUPublicEDKey=public, SUFeedURL=prefix+"appcast.xml")
            (dest / info).write_bytes(plistlib.dumps(data))
            run("codesign", "--force", "--sign", "-", dest)
        run("ditto", "-c", "-k", "--keepParent", source, archive)
        run(tools/"generate_appcast", "--ed-key-file", key, "--download-url-prefix", prefix, serve)
        threading.Thread(target=server.serve_forever, daemon=True).start()

        def check(status, version, mode="--check-immediately", error=None):
            # 仅对刚刚验签失败后 Sparkle 仍在清理的会话重试，不重复提交安装。
            for attempt in range(7):
                result = subprocess.run([cli, target, mode, "--verbose", "--user-agent-name", "DevDockTest"],
                                        timeout=60, capture_output=True, text=True)
                print(result.stderr[-400:], flush=True)
                if status != 0 or mode != "--check-immediately" or "error 1004 " not in result.stderr:
                    break
                time.sleep(3)
            assert result.returncode == status, (result.returncode, status)
            if error is not None:
                assert f"error {error} (SUSparkleErrorDomain)" in result.stderr, result.stderr
            assert plistlib.loads((target/info).read_bytes())["CFBundleVersion"] == str(version)

        xml = feed.read_bytes()
        feed.write_bytes(xml.replace(b"0.0.2", b"0.0.3"))
        assert feed.read_bytes() != xml
        check(1, 1, "--probe", error=1000)
        feed.write_bytes(xml)
        check(0, 1, "--probe")
        valid = archive.read_bytes()
        archive.write_bytes(valid[:-1] + bytes([valid[-1] ^ 1]))
        check(1, 1, error=4005)
        archive.write_bytes(valid)
        check(0, 2)
        time.sleep(2)
        check(4, 2, "--probe")
        run("codesign", "--verify", "--deep", "--strict", "--all-architectures", target)
        attributes = run("xattr", "-r", target, stdout=subprocess.PIPE, text=True).stdout
        assert "com.apple.quarantine" not in attributes, attributes[:500]
        print("PASS signed feed, tamper rejection, Sparkle install 1 -> 2, same version, signature")
        server.shutdown()


if __name__ == "__main__":
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="DevDockUpdate-") as directory:
        test(Path(directory).resolve())
