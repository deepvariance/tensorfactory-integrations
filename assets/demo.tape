# Usage: TF_DEMO_KEY=<demo key> vhs assets/demo.tape (charmbracelet VHS). Records the README's hero, assets/demo.gif.
# Needs a demo account's key and at least one supported tool installed. The key is set off camera and never shown, and
# HOME is a temporary folder, so no real tool config changes. Unset TENSORFACTORY_BASE_URL first.
# Recorded 2026-12-14 against the live API (Zed, Codex CLI and oh-my-pi found), the key revoked afterwards. Check the
# GIF for secrets before committing.

Output assets/demo.gif
Set Shell "bash"
Set FontSize 16
Set Width 1280
Set Height 720
Set TypingSpeed 40ms

Hide
Type 'export HOME="$(mktemp -d)" TENSORFACTORY_API_KEY="$TF_DEMO_KEY"; clear'
Enter
Show

Type "curl -fsSL https://tensorfactory.ai/install.sh | sh"
Enter
Sleep 5s
# Keep the detected tools, take the default model, then say yes to the changes.
Enter
Sleep 2s
Enter
Sleep 2s
Type "y"
Sleep 12s

Type "curl -fsSL https://tensorfactory.ai/install.sh | sh -s -- status"
Enter
Sleep 5s
