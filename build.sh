#!/bin/sh
# Cloudflare build: copies only the files customers may see into dist/. Anything not listed here is never published.
set -e
rm -rf dist
mkdir dist
cp -r index.html links.html rider.html 404.html robots.txt sitemap.xml favicon.ico favicon.svg apple-touch-icon.png img _headers dist/
# Cloudflare's own rules (the repo's _redirects file is Netlify's and is not published here):
# the QR code on each bag, /o/<code>, shows the rider page, which reads the code from the address.
printf '/o/*  /rider  200\n' > dist/_redirects
