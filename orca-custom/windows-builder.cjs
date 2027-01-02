const path = require('node:path')

const source = process.env.ORCA_CUSTOM_SOURCE_DIRECTORY
const marker = process.env.ORCA_CUSTOM_BUILD_MARKER
if (!source || !marker) {
  throw new Error('Build Windows Orca Custom with orca-custom/build-windows.ps1')
}

const base = require(path.join(source, 'config', 'electron-builder.config.cjs'))

module.exports = {
  ...base,
  files: [...base.files, '!orca-custom{,/**/*}'],
  win: {
    ...base.win,
    extraResources: [...base.win.extraResources, { from: marker, to: 'orca-custom-build.json' }]
  },
  publish: null
}
