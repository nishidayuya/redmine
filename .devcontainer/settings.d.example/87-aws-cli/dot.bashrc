# Tab completion for the aws command
# (https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-completion.html).
# aws_completer is installed next to aws by run_at_docker_build.
if command -v aws_completer >/dev/null 2>&1; then
  complete -C aws_completer aws
fi
