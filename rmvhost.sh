#!/bin/bash
#
# rmvhost — undo addvhost: remove a site's Apache vhosts, its /etc/hosts entry and its
#           mkcert dev certificate, then restart Homebrew httpd.
#
#   rmvhost [-y] [--keep-certs] <domain>
#
#   rmvhost mysite                 -> removes mysite.loc (asks before changing anything)
#   rmvhost -y mysite.loc          -> same, without the prompt
#   rmvhost --keep-certs mysite    -> leave ~/devcerts/mysite.loc*.pem in place
#
# The document root is never touched. Run WITHOUT sudo, like addvhost: only the
# /etc/hosts rewrite needs elevation, and the script sudo's for just that step.

set -euo pipefail

VHOSTS=/opt/homebrew/etc/httpd/extra/httpd-vhosts.conf
HOSTS=/etc/hosts
APACHECTL=/opt/homebrew/bin/apachectl
SUFFIX=.loc

REAL_USER="${SUDO_USER:-${USER:-$(id -un)}}"
USER_HOME=$(eval echo "~$REAL_USER")
CERTS="$USER_HOME/devcerts"

usage() {
    cat >&2 <<EOF
usage: $(basename "$0") [-y] [--keep-certs] <domain>

  -y, --yes      don't ask for confirmation
  --keep-certs   leave the mkcert certificate and key in ${CERTS}
  <domain>       site name, with or without the ${SUFFIX} suffix (e.g. "mysite" or "mysite${SUFFIX}")

examples:
  $(basename "$0") mysite
  $(basename "$0") -y --keep-certs mysite
EOF
    exit 1
}

die() { echo "error: $*" >&2; exit 1; }

# Run a command as the real (non-root) user — needed for brew and for keeping
# file ownership sane if the script was invoked under sudo.
as_user() {
    if [[ $EUID -eq 0 ]]; then
        sudo -u "$REAL_USER" "$@"
    else
        "$@"
    fi
}

# Run a command as root — prompts for a password only when not already root.
as_root() {
    if [[ $EUID -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

# strip_vhosts <host> <file> — print <file> without any <VirtualHost> block whose
# ServerName is <host> (on any port). Everything outside those blocks is kept verbatim.
strip_vhosts() {
    awk -v host="$1" '
        /^[[:space:]]*<VirtualHost[[:space:]>]/ { inblk = 1; blk = ""; match_host = 0 }
        inblk {
            blk = blk $0 "\n"
            if ($1 == "ServerName") { sn = $2; sub(/:.*/, "", sn); if (sn == host) match_host = 1 }
            if (/<\/VirtualHost>/) {
                if (!match_host) printf "%s", blk
                inblk = 0
            }
            next
        }
        { print }
        END { if (inblk) printf "%s", blk }
    ' "$2"
}

# strip_hosts <host> <file> — print a hosts file with <host> removed from every entry.
# A line that lists other names keeps them; a line left with no names is dropped.
# Comments and lines that do not mention <host> are kept verbatim.
strip_hosts() {
    awk -v host="$1" '
        /^[[:space:]]*(#|$)/ { print; next }
        {
            names = ""; comment = ""; removed = 0
            for (i = 2; i <= NF; i++) {
                if ($i ~ /^#/) {
                    for (j = i; j <= NF; j++) comment = comment " " $j
                    break
                }
                if ($i == host) { removed = 1; continue }
                names = names (names == "" ? "" : " ") $i
            }
            if (!removed) { print; next }
            if (names != "") print $1 "\t" names comment
        }
    ' "$2"
}

main() {
    local assume_yes=0 keep_certs=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -y|--yes)     assume_yes=1; shift ;;
            --keep-certs) keep_certs=1; shift ;;
            -h|--help)    usage ;;
            -*)           echo "error: unknown option '$1'" >&2; usage ;;
            *)            break ;;
        esac
    done
    [[ $# -eq 1 ]] || usage

    local domain="${1%$SUFFIX}"
    [[ "$domain" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || {
        echo "error: invalid domain name '${1}' — use lowercase letters, digits and hyphens" >&2
        usage
    }
    local host="${domain}${SUFFIX}"

    [[ -f "$VHOSTS" ]] || die "vhosts file not found: $VHOSTS"
    [[ -x "$APACHECTL" ]] || die "apachectl not found or not executable: $APACHECTL"

    # --- Work out what exists ------------------------------------------------

    local tmp
    tmp=$(mktemp -d)
    trap "rm -rf '$tmp'" EXIT

    local need_vhosts=0 need_hosts=0
    strip_vhosts "$host" "$VHOSTS" > "$tmp/vhosts"
    cmp -s "$VHOSTS" "$tmp/vhosts" || need_vhosts=1
    strip_hosts "$host" "$HOSTS" > "$tmp/hosts"
    cmp -s "$HOSTS" "$tmp/hosts" || need_hosts=1

    local cert="$CERTS/${host}.pem" key="$CERTS/${host}-key.pem"
    local certs=()
    if [[ $keep_certs -eq 0 ]]; then
        [[ -f "$cert" ]] && certs+=("$cert")
        [[ -f "$key" ]] && certs+=("$key")
    fi

    if [[ $need_vhosts -eq 0 && $need_hosts -eq 0 && ${#certs[@]} -eq 0 ]]; then
        echo "${host} is not configured — nothing to do."
        exit 0
    fi

    echo "removing ${host}:"
    [[ $need_vhosts -eq 1 ]] && echo "  - vhost blocks in ${VHOSTS}"
    [[ $need_hosts -eq 1 ]] && echo "  - entry in ${HOSTS}"
    local f
    for f in ${certs[@]+"${certs[@]}"}; do echo "  - ${f}"; done

    if [[ $assume_yes -eq 0 ]]; then
        local reply=""
        read -r -p "continue? [y/N] " reply || true
        [[ "$reply" =~ ^[Yy]$ ]] || { echo "aborted."; exit 1; }
    fi

    # --- 1. Remove the vhost blocks ------------------------------------------

    if [[ $need_vhosts -eq 1 ]]; then
        [[ -w "$VHOSTS" ]] || die "cannot write to $VHOSTS"

        local backup="${VHOSTS}.bak"
        as_user cp "$VHOSTS" "$backup"
        as_user tee "$VHOSTS" >/dev/null < "$tmp/vhosts"

        # Validate before touching /etc/hosts, so a bad config never leaves things half-removed.
        if ! "$APACHECTL" configtest; then
            as_user cp "$backup" "$VHOSTS"
            die "Apache config test failed — reverted ${VHOSTS} (backup kept at ${backup})"
        fi
        echo "removed vhosts for ${host}"
    else
        echo "no vhosts for ${host} — skipping"
    fi

    # --- 2. Remove the /etc/hosts entry --------------------------------------

    if [[ $need_hosts -eq 1 ]]; then
        # Guard against ever writing a hosts file that has lost its localhost line.
        grep -qE '(^|[[:space:]])localhost([[:space:]]|$)' "$tmp/hosts" ||
            die "refusing to write ${HOSTS}: the result would have no localhost entry"

        if [[ $EUID -ne 0 ]]; then
            echo "sudo password needed to remove ${host} from ${HOSTS}:"
        fi
        as_root tee "$HOSTS" >/dev/null < "$tmp/hosts"
        echo "removed ${host} from ${HOSTS}"
    else
        echo "${host} not in ${HOSTS} — skipping"
    fi

    # --- 3. Delete the dev certificate ---------------------------------------

    if [[ ${#certs[@]} -gt 0 ]]; then
        as_user rm -f "${certs[@]}"
        echo "deleted dev certificate for ${host}"
    elif [[ $keep_certs -eq 1 ]]; then
        echo "keeping dev certificate for ${host}"
    fi

    # --- 4. Restart Apache ----------------------------------------------------

    if [[ $need_vhosts -eq 1 ]]; then
        echo "restarting httpd..."
        as_user brew services restart httpd
    fi

    echo
    echo "done: ${host} removed (document root left in place)"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
