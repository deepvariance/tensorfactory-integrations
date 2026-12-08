# tensorfactory

Set up TensorFactory in your coding tools:

```sh
uvx tensorfactory          # or: pipx run tensorfactory
```

It runs the same setup as `install.sh` and takes the same commands (`status`, `doctor`, `uninstall`, tool names).

Call the API from Python:

```python
from tensorfactory import TensorFactory

tf = TensorFactory()  # TENSORFACTORY_API_KEY, or the key the setup saved
print(tf.ask("qwen/qwen4-35b-a3b", "Say hi in five words."))
```

`tf.models()` lists the models, and `tf.chat(model, messages, **params)` returns the full response.
Any OpenAI SDK works too, with `base_url="https://api.tensorfactory.ai/v1"`.

Beta: models and availability may change, and it is not for production use. MIT licensed.
