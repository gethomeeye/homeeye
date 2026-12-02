#!/usr/bin/env bash
# HomeEye installer. Install or update with one command:
#
#   curl -fsSL https://gethomeeye.github.io/homeeye/install.sh | bash
#
# It asks for the owner's email and password (and a download token only if HomeEye's downloads refuse this computer),
# then works on its own: installs or upgrades Docker and checks it, downloads HomeEye, sets it up for
# this machine's IP address and network, uses ./license.key if there is one (otherwise the page asks for the key),
# creates the owner account and starts HomeEye. Run it again to update; an update asks nothing.
#
# Forgot the password? Set a new one (or add an account) on the HomeEye machine itself:
#
#   curl -fsSL https://gethomeeye.github.io/homeeye/install.sh | bash -s -- --reset-password
#
# Remove HomeEye from this computer (asks first; can save a backup of its settings; Docker itself stays):
#
#   curl -fsSL https://gethomeeye.github.io/homeeye/install.sh | bash -s -- --remove
#
# Source: tools/homeeye-bootstrap.sh in the HomeEye repository, published by tools/homeeye-github-publish.
set -euo pipefail

# Signed releases (1 Dec 2026): the release description must be signed by HomeEye's release key, whose private half only the
# owner holds. This public key is its reviewed copy (SHA-256 of its DER encoding below; tools/release-trust in the repository).
HOMEEYE_TRUST_FPR=92ee0c5e4d45b0a0f0d54bd4576a6fdb6450d50885570276130809216da7643b
signed_release() {   # sets ref (setup image by digest), compose_sha, version and tag from the verified description
  local base=${HOMEEYE_RELEASES_URL:-https://gethomeeye.github.io/homeeye/releases} name=${HOMEEYE_VERSION:-latest} fpr
  command -v openssl >/dev/null 2>&1 || die "openssl is needed to check HomeEye's release signature (Ubuntu or Debian: sudo apt-get install -y openssl)."
  curl -fsSL "$base/$name.json" -o "$work/release.json" 2>>"$log" && curl -fsSL "$base/$name.json.sig" -o "$work/release.json.sig" 2>>"$log" \
    || die "Could not download HomeEye's signed release description ($base/$name.json)."
  cat >"$work/release-trust.pem" <<'HOMEEYE_TRUST'
-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0KPaOVYRUsxLWbmMw/fUiITudKPc
GEi/bpqe92U3/Lv2kqUiymDgayZAoRZuP7cxNemr68Y6se7f4JXv8g1IwQ==
-----END PUBLIC KEY-----
HOMEEYE_TRUST
  fpr=$(openssl pkey -pubin -in "$work/release-trust.pem" -outform DER 2>>"$log" | sha256sum | cut -d' ' -f1)
  [ "$fpr" = "$HOMEEYE_TRUST_FPR" ] || die "This install script's release key is damaged. Download the install command again."
  openssl dgst -sha256 -verify "$work/release-trust.pem" -signature "$work/release.json.sig" "$work/release.json" >>"$log" 2>&1 \
    || die "HomeEye's release description is not signed by HomeEye's release key. Nothing was installed or changed."
  field() { sed -n 's/^ *"'"$1"'": "\([^"]*\)",\{0,1\}$/\1/p' "$work/release.json" | head -n1; }
  version=$(field version); ref=$(field setup_image); compose_sha=$(field compose_sha256)
  printf '%s' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' \
    && printf '%s' "$ref" | grep -Eq "^docker\.io/homeeye/homeeye:setup-${version//./\\.}@sha256:[0-9a-f]{64}\$" \
    && printf '%s' "$compose_sha" | grep -Eq '^[0-9a-f]{64}$' \
    || die "HomeEye's release description is not in the expected form. Nothing was installed or changed."
  tag="setup-$version"
  note "Signed release: HomeEye ${version} (release key ${HOMEEYE_TRUST_FPR:0:16}…)."
}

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
  case "${1:-}" in
    --remove|--uninstall) remove_homeeye; return ;;
    --reset-password) reset_password; return ;;
    "") ;;
    *) die "Unknown option: $1 (use --reset-password, --remove, or nothing to install or update)." ;;
  esac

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
  # ---- Docker (Docker's own installer; the HomeEye installer then checks the version and upgrades if needed) ----
  if ! command -v docker >/dev/null 2>&1; then
    say "Installing Docker (a few minutes)…"
    curl -fsSL https://get.docker.com -o "$work/get-docker.sh" || die "Could not download Docker's installer."
    $sudo sh "$work/get-docker.sh" >>"$log" 2>&1 || { tail -n 20 "$log" >&2; die "Docker did not install."; }
  fi
  $sudo systemctl enable --now docker >>"$log" 2>&1 || true
  $sudo docker info >/dev/null 2>&1 || die "Docker is installed but not running (try: sudo systemctl start docker)."

  # ---- Which release: the one whose description carries HomeEye's release signature ----
  local ref="$image:$tag" compose_sha="" version=""
  if [ "${HOMEEYE_ALLOW_UNSIGNED:-0}" = 1 ]; then
    note "HOMEEYE_ALLOW_UNSIGNED=1: the release signature is not checked (testing only)."
  else
    signed_release
  fi

  # ---- The HomeEye installer from the release image, run from this folder so ./license.key is found ----
  say "Downloading HomeEye…"
  if ! $sudo docker pull -q "$ref" >>"$log" 2>&1; then
    # Only when the downloads are private (or a token was given): sign in once, then try again.
    if [ -z "$token" ] && [ "${HOMEEYE_SKIP_HUB_LOGIN:-0}" != 1 ]; then
      note "This computer needs a HomeEye download token (asked once)."
      while [ -z "$token" ]; do
        read -rsp "    HomeEye download token (it will not show): " token <"$tty" || die "No answer."; echo
      done
    fi
    if [ -n "$token" ]; then
      printf '%s' "$token" | $sudo docker login -u "$hub_user" --password-stdin >>"$log" 2>&1 \
        || die "The download token was not accepted. Check it and run the command again."
      token=""
    fi
    $sudo docker pull -q "$ref" >>"$log" 2>&1 || die "Could not download $ref (details: run 'sudo docker pull $ref')."
  fi
  if [ -n "$compose_sha" ]; then   # the setup image's compose file (which pins every image by digest) must be the signed one
    [ "$($sudo docker run --rm "$ref" compose 2>>"$log" | sha256sum | cut -d' ' -f1)" = "$compose_sha" ] \
      || die "HomeEye's release files do not match the signed release description. Nothing was installed or changed."
  fi
  $sudo docker run --rm "$ref" install >"$work/homeeye-install.sh" 2>>"$log" || die "The installer could not be read from $ref."
  HOMEEYE_OWNER_EMAIL=$email HOMEEYE_OWNER_PASSWORD=$password HOMEEYE_IMAGE=$image HOMEEYE_IMAGE_TAG=$tag \
    HOMEEYE_IMAGE_REF=$ref HOMEEYE_RELEASE_COMPOSE_SHA256=$compose_sha \
    bash "$work/homeeye-install.sh"
}

# 28 Nov 2026 (owner: the install command can also remove HomeEye). Deletes HomeEye's containers, data volumes
# (databases, camera clips), network, images and its folder; Docker stays installed.
reset_password() {
  # 29 Nov 2026 (owner: no admin key): whoever can run commands on the HomeEye machine sets a new password here.
  $sudo test -f "$app_dir/compose.yaml" || die "HomeEye is not installed in $app_dir."
  local ver
  ver=$($sudo grep -o 'homeeye:core-[0-9][0-9.]*' "$app_dir/compose.yaml" | head -n1 | sed 's/.*core-//')
  if [ -z "$ver" ] || ! printf '%s\n%s\n' 1.6.125 "$ver" | sort -V -C; then
    die "This HomeEye (${ver:-unknown version}) is too old for --reset-password. Update it first by running the install command without options, then try again."
  fi
  say "Set a new HomeEye password (or add an account). Nothing typed is shown or saved on disk."
  while ! printf '%s' "$email" | grep -Eq '^[^@[:space:]"]+@[^@[:space:]"]+\.[^@[:space:]"]+$'; do
    [ -z "$email" ] || note "That does not look like an email address."
    read -rp "    Email of the account: " email <"$tty" || die "No answer."
    email=$(printf '%s' "$email" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
  done
  while [ "${#password}" -lt 12 ] || [ "${#password}" -gt 200 ]; do
    [ -z "$password" ] || note "Use 12 to 200 characters."
    read -rsp "    New password (12 or more characters, it will not show): " password <"$tty" || die "No answer."; echo
    [ "${#password}" -ge 12 ] || continue
    read -rsp "    The same password again: " again <"$tty" || die "No answer."; echo
    if [ "$password" != "$again" ]; then note "The two passwords differ."; password=""; fi
  done
  again=""
  # shellcheck disable=SC2016  # $1 and $2 are expanded by the inner shell (passed as arguments)
  printf '%s\n' "$password" | $sudo sh -c 'cd "$1" && docker compose exec -T api homeeye-api account-set "$2"' sh "$app_dir" "$email" \
    || die "The password was not changed (is HomeEye running? Check: cd $app_dir && sudo docker compose ps)."
  password=""
  note "Sign in on HomeEye's page with ${email} and the new password."
}

remove_homeeye() {
  local project=homeeye answer="" backup=""
  command -v docker >/dev/null 2>&1 || die "Docker is not installed here, so HomeEye is not either."
  if $sudo test -f "$app_dir/.env"; then
    project=$($sudo sed -n 's/^COMPOSE_PROJECT_NAME=//p' "$app_dir/.env" | tail -n1)
    project=${project:-$(basename "$app_dir")}
  fi
  local containers volumes
  containers=$($sudo docker ps -aq --filter "label=com.docker.compose.project=$project" | wc -l)
  volumes=$($sudo docker volume ls -q --filter "label=com.docker.compose.project=$project")
  if ! $sudo test -d "$app_dir" && [ "$containers" -eq 0 ] && [ -z "$volumes" ]; then
    say "HomeEye is not installed on this computer (nothing in $app_dir, no HomeEye containers or data)."; return 0
  fi
  say "Removing HomeEye from this computer. This deletes:"
  note "- HomeEye's $containers containers and its images"
  note "- all of its data: databases, history, camera clips ($(printf '%s' "$volumes" | grep -c . ) data volumes)"
  note "- $app_dir: settings, license and certificates (the owner account goes with the data)"
  note "Docker itself stays installed. This cannot be undone."
  read -rp "    Save a backup of the settings folder ($app_dir) here first? [y/N] " answer <"$tty" || die "No answer."
  if printf '%s' "$answer" | grep -qi '^y' && $sudo test -d "$app_dir"; then backup="$PWD/homeeye-backup-$(date +%F-%H%M).tgz"; fi
  read -rp "    Type REMOVE to delete HomeEye: " answer <"$tty" || die "No answer."
  [ "$answer" = REMOVE ] || { say "Nothing removed."; return 1; }

  local has_compose=0
  $sudo test -f "$app_dir/compose.yaml" && has_compose=1
  say "Stopping HomeEye…"
  # shellcheck disable=SC2016  # $1 is expanded by the inner shell (the folder is passed as an argument)
  [ "$has_compose" = 0 ] || $sudo sh -c 'cd "$1" && docker compose stop' sh "$app_dir" >>"$log" 2>&1 || true
  if [ -n "$backup" ]; then
    # Stopped first, so no file changes while it is read. It holds the license and certificates: owner-only.
    if ( umask 077; $sudo tar czf "$backup" -C "$(dirname "$app_dir")" "$(basename "$app_dir")" ) >>"$log" 2>&1; then
      $sudo chown "$(id -u):$(id -g)" "$backup" 2>/dev/null || true
      $sudo chmod 600 "$backup" 2>/dev/null || true
      note "Backup saved: $backup (settings and files; database history and camera clips are not in it; keep it private)."
    else
      $sudo rm -f "$backup"
      # shellcheck disable=SC2016
      [ "$has_compose" = 0 ] || $sudo sh -c 'cd "$1" && docker compose start' sh "$app_dir" >>"$log" 2>&1 || true
      die "The backup failed, so nothing was removed and HomeEye was started again. Details: $log"
    fi
  fi

  say "Deleting HomeEye…"
  if [ "$has_compose" = 1 ]; then
    # From its folder, so compose.override.yaml and .env are read as when it runs.
    # shellcheck disable=SC2016  # \$1 is expanded by the inner shell (the folder is passed as an argument)
    $sudo sh -c 'cd "$1" && docker compose down --volumes --rmi all --remove-orphans' sh "$app_dir" >>"$log" 2>&1 || true
  fi
  # Anything the compose file did not cover (an older layout, a missing folder).
  local ids
  ids=$($sudo docker ps -aq --filter "label=com.docker.compose.project=$project")
  [ -z "$ids" ] || printf '%s\n' "$ids" | xargs $sudo docker rm -f >>"$log" 2>&1 || true
  ids=$($sudo docker volume ls -q --filter "label=com.docker.compose.project=$project")
  [ -z "$ids" ] || printf '%s\n' "$ids" | xargs $sudo docker volume rm -f >>"$log" 2>&1 || true
  ids=$($sudo docker network ls -q --filter "label=com.docker.compose.project=$project")
  [ -z "$ids" ] || printf '%s\n' "$ids" | xargs $sudo docker network rm >>"$log" 2>&1 || true
  ids=$($sudo docker images -q "$image" | sort -u)
  [ -z "$ids" ] || printf '%s\n' "$ids" | xargs $sudo docker rmi -f >>"$log" 2>&1 || true
  $sudo rm -rf "$app_dir"

  local left_c left_v
  left_c=$($sudo docker ps -aq --filter "label=com.docker.compose.project=$project" | wc -l)
  left_v=$($sudo docker volume ls -q --filter "label=com.docker.compose.project=$project" | wc -l)
  if [ "$left_c" -eq 0 ] && [ "$left_v" -eq 0 ] && ! $sudo test -e "$app_dir"; then
    say "HomeEye is removed. Docker is still installed; remove it with your system's package manager if nothing else uses it."
  else
    die "Some of HomeEye is still here ($left_c containers, $left_v data volumes). Details: $log"
  fi
}

main "$@"
