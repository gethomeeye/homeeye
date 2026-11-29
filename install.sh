#!/usr/bin/env bash
# HomeEye installer. Install or update with one command:
#
#   curl -fsSL https://raw.githubusercontent.com/v6on/homeeye/main/install.sh | bash
#
# It asks for the owner's email and password (and, on a machine that has never downloaded HomeEye, your HomeEye
# download token), then works on its own: installs or upgrades Docker and checks it, downloads HomeEye, sets it up for
# this machine's IP address and network, uses ./license.key if there is one (otherwise the page asks for the key),
# creates the owner account and starts HomeEye. Run it again to update; an update asks nothing.
#
# Source: tools/homeeye-bootstrap.sh in the HomeEye repository, published by tools/homeeye-github-publish.
set -euo pipefail

main() {
  local image=${HOMEEYE_IMAGE:-homeeye/homeeye} tag=${HOMEEYE_IMAGE_TAG:-setup-latest}
  local app_dir=${HOMEEYE_DIR:-/opt/homeeye} hub_user=homeeye
  local sudo="" tty=/dev/tty log mode=install email=${HOMEEYE_OWNER_EMAIL:-} password=${HOMEEYE_OWNER_PASSWORD:-}
  local token=${HOMEEYE_HUB_TOKEN:-} again=""

  local bold='' dim='' red='' reset=''
  if [ -t 1 ]; then bold=$'\033[1m'; dim=$'\033[2m'; red=$'\033[31m'; reset=$'\033[0m'; fi
  say()  { printf '%s\n' "${bold}==>${reset} $*"; }
  note() { printf '%s\n' "${dim}    $*${reset}"; }
  die()  { printf '%s\n' "${red}Error:${reset} $*" >&2; exit 1; }

  [ "$(uname -s)" = Linux ] || die "HomeEye installs on Linux (Ubuntu, Debian, Raspberry Pi OS, Rocky, Alma or RHEL)."
  command -v curl >/dev/null 2>&1 || die "curl is required."
  if [ "$(id -u)" -ne 0 ]; then
    command -v sudo >/dev/null 2>&1 || die "Run this as root, or install sudo."
    sudo=sudo
  fi
  { : <"$tty"; } 2>/dev/null || die "Run this in a terminal: it needs to ask for the owner's email and password."
  HOMEEYE_WORK=$(mktemp -d "${TMPDIR:-/tmp}/homeeye-setup.XXXXXX")
  local work=$HOMEEYE_WORK
  log="$work/bootstrap.log"
  trap 'rm -rf "${HOMEEYE_WORK:-/nonexistent}"' EXIT

  if $sudo test -f "$app_dir/.env" && $sudo grep -q '^HOMEEYE_CUSTOMER=' "$app_dir/.env"; then mode=update; fi

  # ---- The questions, all at the start, so the rest runs on its own ----
  if [ "$mode" = install ]; then
    say "Installing HomeEye. The owner's sign-in for the HomeEye page:"
    while ! printf '%s' "$email" | grep -Eq '^[^@[:space:]"]+@[^@[:space:]"]+\.[^@[:space:]"]+$'; do
      [ -z "$email" ] || note "That does not look like an email address."
      read -rp "    Email: " email <"$tty" || die "No answer."
      email=$(printf '%s' "$email" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
    done
    while [ "${#password}" -lt 12 ] || [ "${#password}" -gt 200 ]; do
      [ -z "$password" ] || note "Use 12 to 200 characters."
      read -rsp "    Password (12 or more characters, it will not show): " password <"$tty" || die "No answer."; echo
      [ "${#password}" -ge 12 ] || continue
      read -rsp "    The same password again: " again <"$tty" || die "No answer."; echo
      if [ "$password" != "$again" ]; then note "The two passwords differ."; password=""; fi
    done
    again=""
  else
    say "HomeEye is already installed in $app_dir: updating it (no questions)."
  fi
  # HomeEye's downloads are private: a machine that has not signed in yet needs the download token once.
  if [ -z "$token" ] && [ "${HOMEEYE_SKIP_HUB_LOGIN:-0}" != 1 ] \
     && ! $sudo sh -c 'grep -qs "index.docker.io" /root/.docker/config.json'; then
    note "This machine has not downloaded HomeEye before."
    while [ -z "$token" ]; do
      read -rsp "    HomeEye download token (it will not show): " token <"$tty" || die "No answer."; echo
    done
  fi

  # ---- Docker (Docker's own installer; the HomeEye installer then checks the version and upgrades if needed) ----
  if ! command -v docker >/dev/null 2>&1; then
    say "Installing Docker (a few minutes)…"
    curl -fsSL https://get.docker.com -o "$work/get-docker.sh" || die "Could not download Docker's installer."
    $sudo sh "$work/get-docker.sh" >>"$log" 2>&1 || { tail -n 20 "$log" >&2; die "Docker did not install."; }
  fi
  $sudo systemctl enable --now docker >>"$log" 2>&1 || true
  $sudo docker info >/dev/null 2>&1 || die "Docker is installed but not running (try: sudo systemctl start docker)."

  if [ -n "$token" ]; then
    say "Signing in to HomeEye downloads…"
    printf '%s' "$token" | $sudo docker login -u "$hub_user" --password-stdin >>"$log" 2>&1 \
      || die "The download token was not accepted. Check it and run the command again."
    token=""
  fi

  # ---- The HomeEye installer from the release image, run from this folder so ./license.key is found ----
  say "Downloading HomeEye…"
  $sudo docker pull -q "$image:$tag" >>"$log" 2>&1 || die "Could not download $image:$tag (is the token right? details: run 'sudo docker pull $image:$tag')."
  $sudo docker run --rm "$image:$tag" install >"$work/homeeye-install.sh" || die "The installer could not be read from $image:$tag."
  HOMEEYE_OWNER_EMAIL=$email HOMEEYE_OWNER_PASSWORD=$password HOMEEYE_IMAGE=$image HOMEEYE_IMAGE_TAG=$tag \
    bash "$work/homeeye-install.sh"
}

main "$@"
