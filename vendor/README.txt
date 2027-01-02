qrcode-generator 1.4.4 (MIT) encoder subset, used offline for QR matrices.
Source: https://unpkg.com/qrcode-generator@1.4.4/qrcode.js
Project: https://github.com/kazuhikoarase/qrcode-generator
License: qrcode-LICENSE.txt (from the project repository).

qrcode-classic.js is the first IIFE from the published file, excluding the AMD/CommonJS wrapper.
The default byte converter is adapted to emit UTF-8 for BMP characters under classic Windows JScript.
The encoding routines, parity, masks, tables and the original rendering functions are preserved.
LTHN does not use the vendor drawing functions: Windows Script Host reads the module grid,
and PowerShell renders it as an inline SVG. No Node, browser, network or package manager required.
