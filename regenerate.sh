#!/bin/bash
set -euo pipefail
#####################################################################
# Author  : Erik Dubois
# Website : https://kiroproject.be
#
#   DO NOT JUST RUN THIS. EXAMINE AND JUDGE. RUN AT YOUR OWN RISK.
#
#   Purpose:
#   - Regenerate the WHOLE celestial-themes snapshot from the fork's main:
#     prepare a celestial checkout, generate every colour, compile the SCSS,
#     render all assets (~1h, resumable), then copy the GTK themes, Kvantum
#     and KDE trees into the celestial-themes package repo.
#   - Stops there: review the diff, then run flow-celestial-themes to push,
#     build and publish.
#
#   Why: after an upstream celestial bump the full rerun was a recipe in a
#   TODO. One command makes it repeatable, and stopping before the build
#   keeps a human look at hundreds of re-rendered themes before they ship.
#
#   Usage: regenerate.sh [--fresh]
#     --fresh  delete the checkout and clone the fork's main again
#####################################################################
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Throwaway checkout by default (matches celestial-dir.sh); override to keep one.
CELESTIAL_DIR="${CELESTIAL_DIR:-/tmp/celestial-gtk-theme}"
# The celestial-themes package repo that receives the rendered output.
CT_DIR="${CT_DIR:-${HOME}/EDU/celestial-themes}"
FRESH=0

#####################################################################
# Colors
#####################################################################
if command -v tput >/dev/null 2>&1 && [[ -t 1 ]]; then
    RED="$(tput setaf 1)"
    GREEN="$(tput setaf 2)"
    YELLOW="$(tput setaf 3)"
    BLUE="$(tput setaf 4)"
    CYAN="$(tput setaf 6)"
    RESET="$(tput sgr0)"
else
    RED="" GREEN="" YELLOW="" BLUE="" CYAN="" RESET=""
fi

#####################################################################
# Logging
#####################################################################
log_section() {
    echo
    echo "${GREEN}############################################################################${RESET}"
    echo "$1"
    echo "${GREEN}############################################################################${RESET}"
    echo
}

log_info() {
    echo
    echo "${BLUE}############################################################################${RESET}"
    echo "$1"
    echo "${BLUE}############################################################################${RESET}"
    echo
}

log_warn() {
    echo
    echo "${YELLOW}############################################################################${RESET}"
    echo "$1"
    echo "${YELLOW}############################################################################${RESET}"
    echo
}

log_error() {
    echo
    echo "${RED}############################################################################${RESET}"
    echo "$1"
    echo "${RED}############################################################################${RESET}"
    echo
}

log_success() {
    echo
    echo "${GREEN}############################################################################${RESET}"
    echo "$1"
    echo "${GREEN}############################################################################${RESET}"
    echo
}

#####################################################################
# Error handling
#####################################################################
on_error() {
    local lineno="$1"
    local cmd="$2"
    echo
    echo "${RED}ERROR on line ${lineno}: ${cmd}${RESET}"
    echo
    sleep 10
}

trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR

#####################################################################
# Functions
#####################################################################
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --fresh) FRESH=1 ;;
            *) log_error "Unknown option: $1 (usage: $(basename "$0") [--fresh])"; exit 1 ;;
        esac
        shift
    done
}

prepare_checkout() {
    log_section "1/6 — Preparing celestial checkout at ${CELESTIAL_DIR}"
    [[ -d "${CT_DIR}" ]] || { log_error "celestial-themes repo not found at ${CT_DIR}"; exit 1; }
    if [[ "${FRESH}" -eq 1 ]]; then
        python3 "${SCRIPT_DIR}/prepare-celestial.py" --dir "${CELESTIAL_DIR}" --force
    else
        python3 "${SCRIPT_DIR}/prepare-celestial.py" --dir "${CELESTIAL_DIR}"
    fi
    # A kept checkout is never pulled, so an old one would silently re-render an old version.
    git -C "${CELESTIAL_DIR}" fetch -q origin main
    if [[ "$(git -C "${CELESTIAL_DIR}" rev-parse HEAD)" != "$(git -C "${CELESTIAL_DIR}" rev-parse FETCH_HEAD)" ]]; then
        log_error "${CELESTIAL_DIR} is behind the fork's main — rerun with --fresh"
        exit 1
    fi
    log_info "Celestial version: $(grep -m1 -oP '^## \[\K[0-9.]+' "${CELESTIAL_DIR}/CHANGELOG.md")"
}

generate_sources() {
    log_section "2/6 — Generating every colour's colors.def, SCSS and assets"
    CELESTIAL_DIR="${CELESTIAL_DIR}" bash "${SCRIPT_DIR}/generate-arc-colors.sh"
}

compile_sass() {
    log_section "3/6 — Compiling SCSS to CSS"
    (cd "${CELESTIAL_DIR}" && bash ./parse_sass.sh)
}

render_assets() {
    log_section "4/6 — Rendering all assets (~1h on 16 cores, resumable)"
    CELESTIAL_DIR="${CELESTIAL_DIR}" bash "${SCRIPT_DIR}/render-all.sh"
}

install_gtk_kvantum() {
    log_section "5/6 — Installing GTK themes + Kvantum into ${CT_DIR}"
    (cd "${CELESTIAL_DIR}" && bash ./install.sh -d "${CT_DIR}")
    # install.sh -d only redirects the GTK themes; its Kvantum path is hardcoded.
    install -dm755 "${CT_DIR}/Kvantum"
    local d
    for d in "${CELESTIAL_DIR}"/src/Kvantum/Celestial-*; do
        rm -rf "${CT_DIR}/Kvantum/$(basename "${d}")"
        cp -r "${d}" "${CT_DIR}/Kvantum/"
    done
    log_info "Kvantum: $(find "${CT_DIR}/Kvantum" -mindepth 1 -maxdepth 1 | wc -l) themes"
}

stage_kde() {
    local kde_src="${CELESTIAL_DIR}/src/kde" d
    log_section "6/6 — Staging KDE tree into ${CT_DIR}/kde"
    for d in color-schemes look-and-feel desktoptheme aurorae sddm; do
        [[ -n "$(ls -A "${kde_src}/${d}" 2>/dev/null)" ]] || { log_error "missing or empty: ${kde_src}/${d}"; exit 1; }
    done
    install -dm755 "${CT_DIR}/kde"
    for d in color-schemes look-and-feel desktoptheme aurorae sddm; do
        rm -rf "${CT_DIR}/kde/${d}"
        cp -r "${kde_src}/${d}" "${CT_DIR}/kde/${d}"
        log_info "staged kde/${d} ($(find "${CT_DIR}/kde/${d}" -mindepth 1 -maxdepth 1 | wc -l) entries)"
    done
}

summary() {
    log_section "Review before building"
    echo "Changed or new paths in ${CT_DIR}: $(git -C "${CT_DIR}" status --porcelain | wc -l)"
    echo "New paths (a new colour needs a package in PKGBUILD + a README line):"
    git -C "${CT_DIR}" status --porcelain | awk '$1=="??"{print "  " $2}'
}

#####################################################################
# Main
#####################################################################
main() {
    parse_args "$@"
    prepare_checkout
    generate_sources
    compile_sass
    render_assets
    install_gtk_kvantum
    stage_kde
    summary

    log_success "$(basename "$0") done — review the diff in ${CT_DIR}, then run flow-celestial-themes."
}

main "$@"
