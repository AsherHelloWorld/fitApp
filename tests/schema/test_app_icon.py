"""App icon checks: the asset catalog must hold a 1024x1024 opaque PNG,
because App Store / Xcode reject icons with an alpha channel."""
import json
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ICONSET = ROOT / "ios/FitApp/Assets.xcassets/AppIcon.appiconset"


def _png_header(path):
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    width, height, _depth, color_type = struct.unpack(">IIBB", data[16:26])
    return width, height, color_type, data


def test_contents_json_names_existing_1024_icon():
    contents = json.loads((ICONSET / "Contents.json").read_text())
    images = [i for i in contents["images"] if i.get("filename")]
    assert images, "AppIcon.appiconset has no image"
    for image in images:
        assert image["size"] == "1024x1024"
        assert (ICONSET / image["filename"]).is_file()


def test_icon_is_1024_square_without_alpha():
    width, height, color_type, data = _png_header(ICONSET / "AppIcon.png")
    assert (width, height) == (1024, 1024)
    assert color_type == 2, "icon must be RGB with no alpha channel"
    assert b"tRNS" not in data, "icon must not carry transparency"


def test_project_uses_app_icon():
    assert "ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon" in (ROOT / "ios/project.yml").read_text()
