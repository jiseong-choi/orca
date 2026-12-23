#!/bin/bash
set -euo pipefail
export ORCA_BACKGROUND_LAUNCH=1
tools=$(mktemp -d)
version=$(cat config/.bun-version)
npm install --prefix "$tools" --no-fund --no-audit --ignore-scripts "@oven/bun-darwin-aarch64@$version"
pnpm install --ignore-scripts --frozen-lockfile
NODE_PATH="$tools/node_modules" node node_modules/bun/install.js
pnpm exec bun --version
pnpm run build:packages
pnpm tc:web
pnpm test src/renderer/src/components/native-chat/linked-tabs/linked-chat-placement.test.ts src/renderer/src/lib/agent-session/linked-chat-reference.test.ts src/renderer/src/components/native-chat/workspace-split/workspace-chat-split.test.ts src/shared/sidebar-list/sections/project-grouping-index.test.ts --maxWorkers=2
sed '/^export default defineConfig/,$d' electron.vite.config.ts > custom.vite.config.ts
echo 'export default defineConfig({renderer:electronViteConfig.renderer})' >>custom.vite.config.ts
trap 'mv custom.vite.config.ts "$tools/"' EXIT
pnpm exec electron-vite build --config custom.vite.config.ts
