#!/bin/sh
# Installer tests for oh-my-pi. Usage: sh test/install/omp.sh
# shellcheck source=test/install/lib.sh
. "$(dirname "$0")/lib.sh"

paths() { D=$HOME/.omp/agent; M=$D/models.yml; C=$D/config.yml; TF_OMP_DIR=$D; export TF_OMP_DIR; }
seed() { mkdir -p "$D"; cp "$FIX/omp/models.yml" "$FIX/omp/config.yml" "$D/"; }
# yv <file> <ruby dig path...>: a value from a YAML file (fails when the file isn't valid YAML)
yv() { f=$1; shift; ruby -ryaml -e 'v = YAML.safe_load(File.read(ARGV.shift)); ARGV.each { |k| v = v.is_a?(Array) ? v[k.to_i] : v[k] }; puts v' "$f" "$@"; }
yv_ok() { yv "$@" > /dev/null; }
model() { sed -n 's/^TensorFactory is set up in omp with .*It starts with \(.*\)\.$/\1/p' "$HOME/out" | head -1; }
fails() { ! sh "$SCRIPT" "$@" > "$HOME/out" 2>&1; }
says() { grep -q "$1" "$HOME/out"; }

new_home; paths; seed
tf omp
MODEL=$(model)
check "a model was picked" [ -n "$MODEL" ]
check "models.yml is valid YAML" yv_ok "$M" providers
check "provider speaks chat completions" [ "$(yv "$M" providers tensorfactory api)" = openai-completions ]
check "base URL" [ "$(yv "$M" providers tensorfactory baseUrl)" = "$TENSORFACTORY_BASE_URL" ]
check "key read by a command, not stored" [ "$(yv "$M" providers tensorfactory apiKey)" = "!cat '$CONF/tensorfactory/api_key'" ]
check "the command gives the key" [ "$(sh -c "$(yv "$M" providers tensorfactory apiKey | sed 's/^!//')")" = "$KEY" ]
check "model id" [ "$(yv "$M" providers tensorfactory models 0 id)" = "$MODEL" ]
check "the other model is in the list too" [ "$(yv "$M" providers tensorfactory models 1 id)" = qwen/qwen4-35b-a3b ]
check "context window" [ "$(yv "$M" providers tensorfactory models 0 contextWindow)" = 32768 ]
check "sends max_tokens" [ "$(yv "$M" providers tensorfactory models 0 compat maxTokensField)" = max_tokens ]
check "user's provider kept" [ "$(yv "$M" providers ollama apiKey)" = ollama ]
check "indented like the user's" grep -q '^    tensorfactory:' "$M"
check "config.yml is valid YAML" yv_ok "$C" theme
check "default model set" [ "$(yv "$C" modelRoles default)" = "tensorfactory/$MODEL" ]
check "user's smol role kept" [ "$(yv "$C" modelRoles smol)" = ollama/qwen-small ]
check "user's settings kept" [ "$(yv "$C" defaultThinkingLevel)" = medium ]
check "key never printed" no_key_in_output
before=$(snapshot "$M" "$C")
tf omp
check "second run changes nothing" [ "$before" = "$(snapshot "$M" "$C")" ]
tf omp --uninstall
check "uninstall: models.yml byte-identical" same "$M" "$FIX/omp/models.yml"
check "uninstall: config.yml byte-identical" same "$C" "$FIX/omp/config.yml"
check "uninstall: nothing of ours left" nothing_left

# omp saved a setting after setup: our lines go, the user's edit stays
new_home; paths; seed
tf omp
printf 'statusLine:\n  enabled: true\n' >> "$C"
tf omp --uninstall
check "edited: our default gone" [ -z "$(yv "$C" modelRoles default)" ]
check "edited: their new setting kept" [ "$(yv "$C" statusLine enabled)" = true ]
check "edited: their smol role kept" [ "$(yv "$C" modelRoles smol)" = ollama/qwen-small ]

new_home; paths
tf omp
check "fresh: models.yml is valid YAML" yv_ok "$M" providers tensorfactory
check "fresh: default model set" [ "$(yv "$C" modelRoles default)" = "tensorfactory/$(model)" ]
tf omp --uninstall
check "fresh: models.yml removed again" absent "$M"
check "fresh: config.yml removed again" absent "$C"

# a default model of their own is kept; they get a hint instead
new_home; paths; mkdir -p "$D"; cp "$FIX/omp/config-with-default.yml" "$C"
tf omp
check "own default: kept" same "$C" "$FIX/omp/config-with-default.yml"
check "own default: hint" grep -q 'omp --model tensorfactory/' "$HOME/out"
check "own default: provider still added" yv_ok "$M" providers tensorfactory

# models.yaml (the other name) is used when it is the one there
new_home; paths; mkdir -p "$D"; cp "$FIX/omp/models.yml" "$D/models.yaml"
tf omp
check "models.yaml: used" yv_ok "$D/models.yaml" providers tensorfactory
check "models.yaml: no models.yml made" absent "$M"

# shapes it won't guess at: nothing changes
new_home; paths; mkdir -p "$D"; printf 'providers: {}\n' > "$M"; cp "$M" "$HOME/m0"
fails omp
check "one-line providers: refused" says "on one line"
check "one-line providers: untouched" same "$M" "$HOME/m0"
new_home; paths; mkdir -p "$D"; printf 'providers:\n  tensorfactory:\n    baseUrl: x\n' > "$M"; cp "$M" "$HOME/m0"
fails omp
check "own tensorfactory provider: refused" says "already has a tensorfactory provider"
check "own tensorfactory provider: untouched" same "$M" "$HOME/m0"

# modelRoles indented four spaces: our line matches it
new_home; paths; mkdir -p "$D"; printf 'modelRoles:\n    smol: ollama/qwen-small\n' > "$C"
tf omp
check "four-space roles: valid YAML" [ "$(yv "$C" modelRoles smol)" = ollama/qwen-small ]
check "four-space roles: default set" [ "$(yv "$C" modelRoles default)" = "tensorfactory/$(model)" ]
# a default: under another key doesn't count as a default model
new_home; paths; mkdir -p "$D"; printf 'retry:\n  default: 3\nmodelRoles:\n  smol: x/y\n' > "$C"
tf omp
check "other default: ours still set" [ "$(yv "$C" modelRoles default)" = "tensorfactory/$(model)" ]
check "other default: theirs kept" [ "$(yv "$C" retry default)" = 3 ]
# YAML it won't edit by line: models.yml stops setup; config.yml only skips the default
for body in '"providers":\n  ollama:\n    api: x\n' '---\nproviders:\n  ollama:\n    api: x\n' 'base: &b\n  api: x\nproviders:\n  ollama: *b\n'; do
  new_home; paths; mkdir -p "$D"; printf '%b' "$body" > "$M"; cp "$M" "$HOME/m0"
  fails omp
  check "unusual models.yml: refused" says "YAML I won't edit by line"
  check "unusual models.yml: untouched" same "$M" "$HOME/m0"
done
new_home; paths; mkdir -p "$D"; printf 'theme: dark\n...\n' > "$C"; cp "$C" "$HOME/c0"
tf omp
check "unusual config.yml: untouched" same "$C" "$HOME/c0"
check "unusual config.yml: hint instead" says 'omp --model tensorfactory/'

done_tests
