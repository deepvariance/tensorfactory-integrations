# tensorfactory

TensorFactory's API from Python, and the `tf` command that sets up TensorFactory models in your coding tools.

```sh
pip install tensorfactory
```

It has no dependencies and needs Python 3.9 or later.

## Call the API

```python
from tensorfactory import TensorFactory

tf = TensorFactory()  # TENSORFACTORY_API_KEY, or the key `tf login` saved
print(tf.ask("qwen/qwen4-35b-a3b", "Say hi in five words."))
```

| Call | What you get |
|---|---|
| `tf.ask(model, prompt)` | The reply's text |
| `tf.chat(model, messages, **params)` | The full chat response |
| `tf.stream(model, messages, **params)` | Each chunk of the reply as it arrives |
| `tf.embed(model, texts)` | One vector per text, in order |
| `tf.generate(model, path=..., **fields)` | An image or a music track, saved to `path` once it is made |
| `tf.speech(model, text, path=...)` | Spoken audio, as bytes and saved to `path` |
| `tf.transcribe(model, file)` | The text of an audio file |
| `tf.video(model, path, **fields)` | A video clip, saved to `path` once it is made |
| `tf.sandboxes` | Sandboxes: `create`, `list`, `get`, `exec`, `install_tools`, `stop`, `resume`, `delete` |
| `tf.models()`, `tf.limits()` | The models you can call, and your rate limits |
| `tf.request(method, path, body)` | Any other route of the API |

Model ids, voices, sizes and prices are in `tf.models()` and on the [models page](https://tensorfactory.ai/models).
Fields are the API's own, so the [API docs](https://tensorfactory.ai/docs/) apply as written.

The first call to a model that is not running waits while it starts, which can take minutes. The client waits up to 30
minutes for an answer. `TensorFactory(timeout=60)` gives up sooner.

### Stream a reply

```python
messages = [{"role": "user", "content": "List three bread names."}]
for chunk in tf.stream("qwen/qwen4-35b-a3b", messages):
    if chunk.get("choices"):
        print(chunk["choices"][0]["delta"].get("content") or "", end="", flush=True)
```

A model that thinks first sends its thoughts in `delta["reasoning"]`.

### Make an image

```python
from pathlib import Path

tf.generate("qwen-image/text-to-image", prompt="A frosted glass serum bottle on a pale stone plinth", path="bottle.png")
tf.generate("qwen-image/edit", prompt="Put the mug on a beige studio backdrop", image=Path("mug.jpg"), path="mug.png")
```

`generate` waits for the run and answers the generation, with its price in `price_usd`. When no GPU is free, a run
waits for one for up to 20 minutes, then fails with `timed_out` and costs nothing. An image field (`image`,
`image_2`, `image_3`, `mask`) takes a `Path` or `bytes` for a file on your computer. A string goes to the API as it
is: an https link, a `data:` URL or an upload id. The link to a finished file works once and is deleted 10 minutes
after the run, so pass `path` and the file is saved as soon as it is ready.

### Speech, video and embeddings

```python
tf.speech("qwen/qwen3-tts-1.7b", "Your order has shipped.", voice="Serena", path="shipped.mp3")
print(tf.transcribe("openai/whisper-large-v3-turbo", "call.mp3")["text"])
tf.video("wan2.2/text-to-video", "waves.mp4", prompt="Waves rolling onto an empty beach at dawn")
vectors = tf.embed("baai/bge-m3", ["first text", "second text"])
```

`wan2.2/image-to-video` takes the image to animate as `input_reference=Path("photo.jpg")`.

### Errors

Every failure raises `TensorFactoryError`. `status` is the HTTP status, or 0 when no answer came back or a job failed.
`type` is the API's error code, such as `insufficient_credit`, and `retry_after_s` says how long to wait before trying
again. The [error reference](https://tensorfactory.ai/docs/reference/errors/) lists every code.

Once `generate` or `video` has started a run, a lost connection, a 429 or a 5xx doesn't end the wait. It asks again for up
to 20 minutes, or 2 minutes when every answer is a 5xx. An error after the start has the run's id in `id`. Read an image with
`tf.request("GET", f"/generations/{e.id}")` and a video with `tf.request("GET", f"/videos/{e.id}")`.

When `generate` can't start a run, the error has the key it sent in `idempotency_key`. The run may have started all the same:
the same call with that key answers it and never pays twice.

```python
from tensorfactory import TensorFactoryError

try:
    tf.ask("qwen/qwen4-35b-a3b", "Hi")
except TensorFactoryError as e:
    print(e.status, e.type, e)
```

### Check the service and time a model

```python
s = tf.status()             # {"up": True, "ms": 182, "models": [{"id": ..., "status": "available", ...}, ...]}
r = tf.speedtest("qwen/qwen4-35b-a3b")
print(r["first_token_s"], r["tokens_per_s"], r["cost_usd"])
```

`status()` returns `{"up": False, "error": ...}` if the API doesn't answer or sends an invalid model list.
`speedtest()` times 3 streamed replies of up to 128 tokens and gives the middle values, each run, and what they cost.
It raises `TensorFactoryError` if a reply fails or ends without complete token counts and a `[DONE]` marker.

`build_feedback_links("It hangs on step 2", "Problem")` gives two links with your message filled in: `"issue"` starts a
GitHub issue and `"email"` a message to support@tensorfactory.ai. Nothing is sent until you send it.

## Sandboxes

A sandbox is a microVM with its own kernel and OpenCode inside, kept apart from other customers' sandboxes. By default it
reaches only TensorFactory's API and the hosts you allow: for now GitHub, PyPI and npm. We never put your API key in it.
You pay for the time it runs, and a stopped sandbox is not charged.

Sandboxes are for professional use only. Before your first one, accept
[section 9 of the Terms](https://tensorfactory.ai/terms#abliterated-models) in the console.

```python
box = tf.sandboxes.create(size="m", allow_hosts=["pypi.org"])
result = tf.sandboxes.exec(box["id"], ["uname", "-a"])
print(result["exit_code"], result["stdout"])
tf.sandboxes.delete(box["id"])
```

`create(tools=["trivy", "gitleaks"])` installs security tools before it answers, which can take up to 2 minutes a
tool, and `install_tools(id, [...])` adds them to a running sandbox.

`exec` takes a shell command line as a string, or a list of words that each reach the sandbox as one argument. Sizes,
prices and limits are in the [sandbox guide](https://tensorfactory.ai/docs/guides/sandboxes/).

## Set up your coding tools

```sh
uvx tensorfactory          # or: pipx run tensorfactory
```

It finds the coding tools on your computer, signs you in with your browser, and sets each one up with a TensorFactory
model. Every file it changes is backed up first. After `pip install tensorfactory`, the same command is `tf` (or
`tensorfactory`, if `tf` is taken on your computer):

```sh
tf                      # opens the menu: set up, sandboxes, model status, speed test, check, take out, remove, feedback, updates
tf setup                # asks which tools to set up
tf setup opencode aider # sets up the tools you name
tf status               # shows where TensorFactory is set up
tf models               # is the API up, and each model's price, context and recent record
tf speedtest            # times 3 short replies from a model: first token and tokens per second
tf doctor               # checks every setup, makes one test call and offers to repair it
tf uninstall opencode   # takes TensorFactory out of that tool, or out of every tool when you name none
tf remove               # also deletes the saved key and setup records
tf mcp claude-code      # connects an assistant to our MCP server: claude-code, codex, cursor or vscode
tf feedback             # prepares a draft for you to send
tf update               # looks for a new version and installs it
tf sandbox run          # a new sandbox with OpenCode open in it. Leaving it stops the sandbox
tf sandbox run job.py   # uploads job.py, runs it in a new sandbox, then deletes it
tf sandbox run --bg opencode     # starts it in the background and prints the sandbox's name
tf sandbox attach sleepy-otter   # goes into it. Ctrl-B, then D, leaves it running
tf sandbox ssh sleepy-otter      # another terminal in the same sandbox
tf sandbox cp sleepy-otter:results   # copies that file or folder from /workspace to where you are
```

`tf sandbox cp` needs the program `tar` on your computer. macOS, Linux and Windows 10 or newer have it. It starts a stopped
sandbox for the copy, which costs what the sandbox costs, and stops it again.

A sandbox gets a random name like `sleepy-otter` unless you give one with `--name`. When you leave OpenCode, the sandbox
stops. `tf sandbox run --in sleepy-otter` opens it again. `tf sandbox run --rm` deletes it instead. A stopped sandbox
keeps its files until it is deleted, which can be 7 days after it was made. Choose your own defaults at
https://tensorfactory.ai/settings/sandbox-configuration, and see them with `tf sandbox settings`. With `run job.py` the
sandbox is deleted when the program ends by itself, also when it fails. After Ctrl-C or a lost connection, or when the
program is killed, and with `--keep`, it is stopped instead.
`tf sandbox --help` lists the rest.

In every model list you can type part of a name to narrow it down.

On macOS and Linux, setup runs in a POSIX shell. Windows setup requires version 0.4.0 or later.
In PowerShell, choose either `uvx` or a pip install:

```powershell
uvx tensorfactory setup opencode

py -m pip install tensorfactory
tf.exe status
tensorfactory.exe uninstall opencode
```

Windows setup needs Windows PowerShell 5.1. It works on a PC that blocks scripts, unless a Group Policy setting does.
Install the coding tools separately. See [Windows setup](https://github.com/deepvariance/tensorfactory-integrations/blob/main/docs/install.md#windows)
for the source command, key access and tool-specific steps. The Python client and `tf sandbox` need only Python.
On Windows, the commands that open a terminal (`tf sandbox run` without a program, `attach` and `ssh`) need the npm
package, for example `npx tensorfactory sandbox run`. Every other sandbox command works from Python there too.

`tf login` saves a key in `~/.config/tensorfactory/api_key`, readable only by you. In scripts and CI, set
`TENSORFACTORY_API_KEY` instead. The OpenAI SDKs work as well, with `base_url="https://api.tensorfactory.ai/v1"`.

## Links

[Docs](https://tensorfactory.ai/docs/) ·
[Changelog](https://github.com/deepvariance/tensorfactory-integrations/blob/main/packages/python/CHANGELOG.md) ·
[Source](https://github.com/deepvariance/tensorfactory-integrations/tree/main/packages/python) ·
[Report a bug](https://github.com/deepvariance/tensorfactory-integrations/issues) ·
[Report a security issue](https://github.com/deepvariance/tensorfactory-integrations/blob/main/SECURITY.md) · MIT
