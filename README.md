<p align="center">
  <img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/banner.png" alt="TensorFactory" width="320">
</p>

<p align="center"><strong>Use TensorFactory models in your coding tools. One command sets them up.</strong></p>

<p align="center">
  <a href="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml/badge.png"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-blue"></a>
  <img alt="beta" src="https://img.shields.io/badge/status-beta-orange">
</p>

<!-- hero: a real recording of install.sh goes here -->

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh
```

It finds your coding tools, signs you in, and sets each one up with a TensorFactory model. Nothing changes until you
confirm, and every file it touches is backed up first. [All options](docs/install.md)

## Works with

<table>
  <tr>
    <td align="center" width="120"><a href="agents/opencode/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/opencode.png" alt="" height="36"><br>OpenCode</a></td>
    <td align="center" width="120"><a href="agents/cline/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/cline.png" alt="" height="36"><br>Cline</a></td>
    <td align="center" width="120"><a href="agents/kilo/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/kilo.png" alt="" height="36"><br>Kilo Code</a></td>
    <td align="center" width="120"><a href="agents/zed/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/zed.png" alt="" height="36"><br>Zed</a></td>
    <td align="center" width="120"><a href="agents/goose/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/goose.png" alt="" height="36"><br>Goose</a></td>
    <td align="center" width="120"><a href="agents/aider/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/aider.png" alt="" height="36"><br>Aider</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="agents/pi/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/pi.png" alt="" height="36"><br>Pi</a></td>
    <td align="center" width="120"><a href="agents/interpreter/">Open Interpreter</a></td>
    <td align="center" width="120"><a href="agents/codex/">Codex CLI</a></td>
    <td align="center" width="120"><a href="agents/qwen/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/qwen.png" alt="" height="36"><br>Qwen Code</a></td>
    <td align="center" width="120"><a href="agents/crush/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/crush.png" alt="" height="36"><br>Crush</a></td>
    <td align="center" width="120"><a href="docs/vscode.md"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/vscode.png" alt="" height="36"><br>VS Code</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="agents/oh-my-pi/">oh-my-pi</a></td>
    <td align="center" width="120"><a href="agents/hermes-agent/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/hermes.png" alt="" height="36"><br>Hermes Agent</a></td>
    <td align="center" width="120"><a href="agents/openclaw/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/openclaw.png" alt="" height="36"><br>OpenClaw</a></td>
    <td align="center" width="120"><a href="agents/factory-droid/">Factory Droid</a></td>
  </tr>
</table>

VS Code has its own setup: `npx @tensorfactory/vscode`. Guides for 6 more coding agents, 10 SDKs and 6 chat apps are in
[GUIDES.md](GUIDES.md).

## Your API key

Sign in with your browser during setup, or make a key on the [API keys page](https://tensorfactory.ai/settings/keys)
and paste it. It is saved in `~/.config/tensorfactory/api_key`, readable only by you.

## Check or undo

Run the same command with `sh -s -- doctor` at the end to check every setup and repair it, or `sh -s -- uninstall` to
put every file back the way it was.

---

Beta: models and availability may change, and it is not for production use. Read the [docs](https://tensorfactory.ai/docs), or [contribute](SPEC.md).
