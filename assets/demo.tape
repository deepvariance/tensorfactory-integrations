# Usage: TF_DEMO_KEY=<demo key> vhs assets/demo.tape (charmbracelet VHS). Records the README's hero, assets/demo.gif.
# Needs a demo account's key and at least one supported tool installed. The key is set off camera and never shown.
# Do a dry run first: the picker's keys and the sleeps may need tuning. Check the GIF for secrets before committing.

Output assets/demo.gif
Set Shell "bash"
Set FontSize 16
Set Width 1200
Set Height 720
Set TypingSpeed 40ms

Hide
Type 'export TENSORFACTORY_API_KEY="$TF_DEMO_KEY"; clear'
Enter
Show

Type "curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh"
Enter
Sleep 5s
# Tool picker: keep the detected tools, then confirm the changes.
Enter
Sleep 5s
Enter
Sleep 10s

Type "curl -fsSL https://raw.githubusercontent.com/deepvariance/tensorfactory-integrations/main/install.sh | sh -s -- status"
Enter
Sleep 5s
