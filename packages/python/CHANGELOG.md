# Changelog

All notable changes to the PyPI package `tensorfactory` (the Python client, and the commands `tensorfactory` and `tf`).

## 0.2.1 (2026-12-18)

- `tf sandbox create --tools` and `tf.sandboxes.create(tools=[...])` wait for the tools to install: 2 minutes, plus 10
  minutes for each tool. `tf.sandboxes.install_tools` waits the same. Create used to give up after 2 minutes and
  `install_tools` after 10, while the API was still installing.
- When `tf sandbox create` gets no answer in that time, the message says the sandbox may still be starting and to check
  it with `tf sandbox list`.
- A request that gets no answer within the client's timeout raises `TensorFactoryError` with `type` `"timeout"`.

## 0.2.0 (2026-12-16)

- The client calls the rest of the API: `stream` (chat as it is written), `embed`, `generate` (images and music, saved
  to a file once made), `speech`, `transcribe`, `video` (saved to a file once made), `limits`, and
  `tf.sandboxes` (`create`, `list`, `get`, `exec`, `install_tools`, `stop`, `resume`, `delete`). `request` reaches any
  other route.
- Local files go in as a `pathlib.Path` or `bytes`: images for edits, the image a video starts from, audio to
  transcribe.
- `TensorFactoryError` has the API's error `type`, `field` and `retry_after_s`. A failed image or video run raises it
  with the run's error type.
- `pip install tensorfactory` gives the command `tf` as well as `tensorfactory`. `tf --version` prints the version, and
  `tf sandbox` has the npm package's sandbox commands, with the same output and exit codes. They need only Python, so
  they work on Windows.
- Safer requests: the API address must be https (plain http only to this machine), redirects are not followed, so the
  key cannot go to another host, signed file links are fetched without the key, and an error that echoes the key shows
  `[your key]`. A key file that is a link is refused, as `install.sh` does.
- `python -m tensorfactory` runs the command when the scripts folder is not on `PATH`.
- The client waits up to 30 minutes for an answer by default, up from 2. The API holds a call open while a model
  starts, and a call to a model that was not running failed after 2 minutes even when the API answered later.

## 0.1.0 (2026-12-16)

First release on PyPI.

- `uvx tensorfactory` runs `install.sh`, which sets up TensorFactory models in your coding tools.
- `TensorFactory().ask`, `chat` and `models` call the API with no dependencies.
