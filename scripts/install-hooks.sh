#!/bin/zsh
# Installs a git post-merge hook so a plain `git pull` also rebuilds the engine (when needed) and regenerates the project.
set -euo pipefail
cd "${0:A:h}/.."
hook="$(git rev-parse --git-path hooks)/post-merge"
mkdir -p "${hook:h}"
cat > "$hook" <<'HOOK'
#!/bin/zsh
exec "$(git rev-parse --show-toplevel)/scripts/update.sh" --no-pull
HOOK
chmod +x "$hook"
echo "installed $hook"
