<p align="center">
  <img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/banner.png" alt="TensorFactory" width="320">
</p>

<p align="center"><strong>Use TensorFactory models in your coding tools. One command sets them up.</strong></p>

<p align="center">TensorFactory serves open models such as DeepSeek, Qwen, Kimi and GLM behind an OpenAI-compatible
endpoint. This repo connects that endpoint to the tools you already use.</p>

<p align="center">
  <a href="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/deepvariance/tensorfactory-integrations/actions/workflows/ci.yml/badge.png"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-blue"></a>
  <img alt="beta" src="https://img.shields.io/badge/status-beta-orange">
</p>

> **Beta.** Models and availability may change. Not for production use.

<!-- hero: a real recording of install.sh goes here; record it with assets/demo.tape and a demo key -->

```sh
curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh
```

It finds your coding tools, signs you in, and sets each one up with a TensorFactory model. Nothing changes until you
confirm, and every file it touches is backed up first. [All options](docs/install.md)

It edits your tools' config files and saves a key file, so read it before you run it: [install.sh](install.sh). Or
take a pinned copy from a [release](https://github.com/deepvariance/tensorfactory-integrations/releases), check it,
read it, then run it:

```sh
curl -fsSLO https://github.com/deepvariance/tensorfactory-integrations/releases/download/v0.3.0/install.sh
curl -fsSLO https://github.com/deepvariance/tensorfactory-integrations/releases/download/v0.3.0/SHA256SUMS
shasum -a 256 -c SHA256SUMS   # on Linux: sha256sum -c SHA256SUMS
less install.sh
sh install.sh
```

Runs on macOS and Linux. Windows is not supported; WSL may work but has not been tested.

## Works with

<table>
  <tr>
    <td align="center" width="120"><a href="agents/opencode/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/opencode.png" alt="" height="36"><br>OpenCode</a></td>
    <td align="center" width="120"><a href="agents/cline/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/cline.png" alt="" height="36"><br>Cline</a></td>
    <td align="center" width="120"><a href="agents/kilo/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/kilo.png" alt="" height="36"><br>Kilo Code</a></td>
    <td align="center" width="120"><a href="agents/goose/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/goose.png" alt="" height="36"><br>Goose</a></td>
    <td align="center" width="120"><a href="agents/aider/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/aider.png" alt="" height="36"><br>Aider</a></td>
  </tr>
  <tr>
    <td align="center" width="120"><a href="agents/pi/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/pi.png" alt="" height="36"><br>Pi</a></td>
    <td align="center" width="120"><a href="agents/qwen/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/qwen.png" alt="" height="36"><br>Qwen Code</a></td>
    <td align="center" width="120"><a href="agents/crush/"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/crush.png" alt="" height="36"><br>Crush</a></td>
    <td align="center" width="120"><a href="agents/interpreter/">Open Interpreter</a></td>
    <td align="center" width="120"><a href="docs/vscode.md"><img src="https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/assets/logos/vscode.png" alt="" height="36"><br>VS Code</a></td>
  </tr>
</table>

Each coding agent above has a recorded test run ([what that covers](GUIDES.md#what-verified-means)); for Cline and
Kilo Code the record does not say whether the extension or the CLI ran. VS Code has its own setup:
`npx @tensorfactory/vscode`. Guides for 12 more coding agents (Zed and Codex CLI among them, which `install.sh` can set
up), 10 SDKs and 6 chat apps are in [GUIDES.md](GUIDES.md); none of those has a test run yet.

## Your API key

Sign in with your browser during setup, or make a key on the [API keys page](https://tensorfactory.ai/settings/keys)
and paste it. It is saved in `~/.config/tensorfactory/api_key`, readable only by you.

## Check or undo

Run the same command with `sh -s -- doctor` at the end to check every setup and repair it, or `sh -s -- uninstall` to
put every file back the way it was.

## Help

[Report a bug or ask a question](https://github.com/deepvariance/tensorfactory-integrations/issues),
[report a security issue privately](SECURITY.md), read the [TensorFactory docs](https://tensorfactory.ai/docs), or
[contribute](CONTRIBUTING.md). MIT licensed.
