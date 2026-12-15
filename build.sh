#!/bin/sh
# Cloudflare build: copies only the files customers may see into dist/. Anything not listed here is never published.
set -e
rm -rf dist
mkdir dist
cp -r index.html links.html 404.html favicon.ico favicon.svg apple-touch-icon.png img _headers dist/
