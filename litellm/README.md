# TensorFactory images for LiteLLM

A LiteLLM custom provider, `tensorfactory/`, that serves `image_generation` and `image_edit` (and their async forms) from
TensorFactory's generations API. Chat models need none of this: they work through LiteLLM's `openai/` prefix, see
[the LiteLLM guide](../sdks/litellm/).

This package isn't on PyPI. Install it from this repository:

```sh
pip install "tensorfactory-litellm @ git+https://github.com/deepvariance/tensorfactory-integrations#subdirectory=litellm"
```

## In Python

```python
import base64
import litellm
import tensorfactory_litellm

tensorfactory_litellm.register()  # adds tensorfactory/ to litellm.custom_provider_map

r = litellm.image_generation(
    model="tensorfactory/qwen-image/text-to-image",
    prompt='A ceramic mug with the word "MORNING" on a wooden table, soft window light',
    size="1280x720",
)
open("mug.png", "wb").write(base64.b64decode(r.data[0].b64_json))

r = litellm.image_edit(
    model="tensorfactory/qwen-image/edit",
    image=open("mug.png", "rb"),
    prompt="Make the mug matte black. Keep the lettering and the table unchanged.",
)
```

The key comes from `api_key=` or `TENSORFACTORY_API_KEY`, the address from `api_base=` or `TENSORFACTORY_BASE_URL`
(default `https://api.tensorfactory.ai/v1`).

## In the LiteLLM proxy

With the package installed where the proxy runs, `config.yaml`:

```yaml
model_list:
  - model_name: tf-image
    litellm_params:
      model: tensorfactory/qwen-image/text-to-image
      api_key: os.environ/TENSORFACTORY_API_KEY
  - model_name: tf-edit
    litellm_params:
      model: tensorfactory/qwen-image/edit
      api_key: os.environ/TENSORFACTORY_API_KEY

litellm_settings:
  custom_provider_map:
    - {"provider": "tensorfactory", "custom_handler": tensorfactory_litellm.tensorfactory_images}
```

Then `POST /v1/images/generations` and `POST /v1/images/edits` on the proxy reach TensorFactory.

## What maps to what

| LiteLLM | TensorFactory |
|---|---|
| `prompt` | `prompt` |
| `image` (one to three files, bytes, paths or https links) | `image`, `image_2`, `image_3`; files are sent inline |
| `size` | `aspect_ratio` and `resolution`, for the sizes in the table below only; anything else is refused before a request |
| `n` (1 to 10) | that many runs, each charged on its own. If one fails, the others still running are cancelled |
| `response_format` | `b64_json` (default) downloads the image; `url` returns the link without opening it |
| `seed`, `mode`, `steps`, `aspect_ratio`, `resolution`, `output_format`, `transparent_background`, `mask`, `end_user` and the camera-angle and outpaint fields | sent as they are |
| `quality`, `style`, `user` | not sent (`user` is not sent as `end_user`: it is often an email) |

Pass TensorFactory's own fields as keyword arguments. `extra_body` also works for `image_generation`, but LiteLLM drops it
on `image_edit`.

Sizes for text to image: 1024x1024, 1280x720, 720x1280, 1152x864, 864x1152, 896x1120 (1K); 1328x1328, 1664x928,
928x1664, 1472x1104, 1104x1472, 1184x1472 (1.3K); 2048x2048, 2048x1152, 1152x2048, 2048x1536, 1536x2048, 1632x2048
(2K). For edits: 1024x1024, 1280x720, 720x1280 (1K) and 2048x2048, 2048x1152, 1152x2048 (2K); leave `size` out to keep
the photo's shape.

A result link works for one download and lapses 10 minutes after the run, so with `response_format="url"` fetch it
straight away. Each image carries the run's `id`, `seed`, `mode`, `price_usd`, `width` and `height` in
`provider_specific_fields`. A run that doesn't end within LiteLLM's `timeout` (600 seconds by default) is cancelled, and
a cancelled or failed run costs nothing. If the cancel doesn't go through, the error says so and names the run.

## Tests

```sh
pip install -e ".[test]"
pytest                                    # offline, against a stand-in API
TF_LIVE=1 TENSORFACTORY_API_KEY=... pytest tests/test_live.py   # two real runs, about $0.007
```

## Status

- Verified on 2026-12-08, live-tested: `tests/test_live.py` against the live API with LiteLLM 1.112.3 drew a 1280x720 image,
  then edited it; the result was checked by eye. Offline tests run in CI on 1.112.3 and the newest LiteLLM.
- Docs: https://docs.litellm.ai/docs/providers/custom_llm_server (checked 2026-12-08)
