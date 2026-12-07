# Tab completion for the aws command
# (https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-completion.html).
# aws_completer only speaks bash's completion protocol, so zsh's bash
# compatibility layer is loaded for it. That layer needs compinit, which Oh My
# Zsh in the base image has normally run already. aws_completer is installed
# next to aws by run_at_docker_build.
if command -v aws_completer >/dev/null 2>&1; then
  if ! (( $+functions[compdef] )); then
    autoload -Uz compinit
    compinit
  fi
  autoload -Uz bashcompinit
  bashcompinit
  complete -C aws_completer aws
fi
