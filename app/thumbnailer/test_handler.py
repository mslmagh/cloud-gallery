import io

from PIL import Image

import handler


def test_parse_key_accepts_upload_keys():
    assert handler.parse_key("uploads/user-1/20261121-abc") == ("user-1", "20261121-abc")


def test_parse_key_rejects_other_keys():
    assert handler.parse_key("thumbs/user-1/photo.jpg") is None
    assert handler.parse_key("uploads/photo") is None
    assert handler.parse_key("uploads//photo") is None


def test_make_thumbnail_scales_down_and_reports_original_size():
    source = io.BytesIO()
    Image.new("RGBA", (1600, 900), "teal").save(source, format="PNG")

    thumbnail, width, height = handler.make_thumbnail(source.getvalue(), size=480)

    assert (width, height) == (1600, 900)
    result = Image.open(io.BytesIO(thumbnail))
    assert result.format == "JPEG"
    assert result.size == (480, 270)
