#!/bin/sh
# Always run the helper in this bundle. No link or account data goes through the shell.
set -eu
unset CDPATH
cd -P "$(/usr/bin/dirname "$0")"
exec ../MacOS/Wallplayer --steam-sign-in
