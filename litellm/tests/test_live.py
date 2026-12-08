"""Two real runs on the live API (about $0.007): text to image, then an edit of that image.

Runs only with TF_LIVE=1 and TENSORFACTORY_API_KEY set.
"""

from __future__ import annotations

import base64
import os

import litellm
import pytest

import tensorfactory_litellm as tf

pytestmark = pytest.mark.skipif(not (os.environ.get("TF_LIVE") and os.environ.get("TENSORFACTORY_API_KEY")),
                                reason="set TF_LIVE=1 and TENSORFACTORY_API_KEY for the live runs")


def test_generate_then_edit():
    tf.register()
    r = litellm.image_generation(model="tensorfactory/qwen-image/text-to-image", size="1280x720", mode="fast",
                                 prompt='A ceramic mug with the word "MORNING" on a wooden table, soft window light')
    (img,) = r.data
    png = base64.b64decode(img.b64_json)
    meta = img.provider_specific_fields
    assert png[:8] == b"\x89PNG\r\n\x1a\n"
    assert (meta["width"], meta["height"]) == (1280, 720)  # the size table's 1280x720 is 16:9 at 1K
    assert meta["mode"] == "fast" and meta["price_usd"] > 0
    print("generate", meta)

    r = litellm.image_edit(model="tensorfactory/qwen-image/edit", image=png, mode="fast",
                           prompt="Make the mug matte black. Keep the lettering and the table unchanged.")
    (img,) = r.data
    meta = img.provider_specific_fields
    assert base64.b64decode(img.b64_json)[:8] == b"\x89PNG\r\n\x1a\n"
    assert meta["width"] and meta["height"] and meta["price_usd"] > 0
    print("edit", meta)
    with open(os.environ.get("TF_LIVE_OUT", os.devnull), "wb") as f:
        f.write(base64.b64decode(img.b64_json))
