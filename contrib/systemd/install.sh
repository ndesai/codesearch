#!/bin/sh
# Installs ND Code Search as systemd user services that start at boot:
#
#   csweb.service    the web app
#   csindex.timer    updates the index at boot and every 10 minutes
#
# Usage, from a clone of the repository:
#
#   contrib/systemd/install.sh              # build, install and start
#   contrib/systemd/install.sh --no-build   # use existing ~/.local/bin binaries
#   contrib/systemd/install.sh --uninstall  # stop and remove the services
#
# Run it as the user whose code you want to search, not as root.

set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
bindir="$HOME/.local/bin"
unitdir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
confdir="${XDG_CONFIG_HOME:-$HOME/.config}/codesearch"
units="csweb.service csindex.service csindex.timer"
user=$(id -un)

build=yes
case "${1:-}" in
"") ;;
--no-build) build=no ;;
--uninstall)
	systemctl --user disable --now csweb.service csindex.timer 2>/dev/null || true
	systemctl --user stop csindex.service 2>/dev/null || true
	for u in $units; do rm -f "$unitdir/$u"; done
	systemctl --user daemon-reload
	echo "Removed the services. The binaries in $bindir, the configuration"
	echo "in $confdir and the index were left in place."
	exit 0
	;;
*)
	sed -n '2,13s/^# \{0,1\}//p' "$0" >&2
	exit 2
	;;
esac

if [ "$(id -u)" = 0 ]; then
	echo "install.sh: run this as your own user, not root" >&2
	exit 1
fi

if ! systemctl --user show-environment >/dev/null 2>&1; then
	echo "install.sh: cannot reach your systemd user manager." >&2
	echo "Log in as $user directly (su and sudo sessions have none), or run" >&2
	echo "  sudo loginctl enable-linger $user" >&2
	echo "and try again." >&2
	exit 1
fi

if [ $build = yes ]; then
	echo "Building csweb, csindex and csmcp into $bindir"
	mkdir -p "$bindir"
	(cd "$root" && GOBIN="$bindir" go install ./cmd/csweb ./cmd/csindex ./cmd/csmcp)
fi
for b in csweb csindex; do
	if [ ! -x "$bindir/$b" ]; then
		echo "install.sh: $bindir/$b not found" >&2
		exit 1
	fi
done

config="${CODESEARCH_CONFIG:-$confdir/config.yaml}"
if [ ! -f "$config" ]; then
	echo "Creating $config from the example; edit its repos: list."
	mkdir -p "$(dirname "$config")"
	cp "$root/codesearch.example.yaml" "$config"
	created=yes
fi
if [ -n "${CODESEARCH_CONFIG:-}" ] && ! grep -qs '^CODESEARCH_CONFIG=' "$confdir/env"; then
	mkdir -p "$confdir"
	echo "CODESEARCH_CONFIG=$CODESEARCH_CONFIG" >>"$confdir/env"
fi

mkdir -p "$unitdir"
for u in $units; do
	install -m 644 "$here/$u" "$unitdir/$u"
done
systemctl --user daemon-reload
systemctl --user enable csweb.service csindex.timer
systemctl --user restart csweb.service
systemctl --user restart csindex.timer
systemctl --user start --no-block csindex.service

# Without lingering, user services start only when the user logs in.
if command -v loginctl >/dev/null &&
	[ "$(loginctl show-user "$user" -p Linger --value 2>/dev/null)" != yes ]; then
	if loginctl enable-linger "$user" 2>/dev/null; then
		echo "Enabled lingering, so the services start at boot."
	else
		echo "To start the services at boot, without logging in, run:"
		echo "  sudo loginctl enable-linger $USER"
	fi
fi

listen=$(sed -n 's/^listen:[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$config" | head -n 1)
echo
echo "ND Code Search is running at http://${listen:-localhost:2473}/"
echo "  systemctl --user status csweb csindex.timer   # state"
echo "  journalctl --user -u csweb -u csindex -f       # logs"
echo "  systemctl --user start csindex                 # re-index now"
if [ "${created:-}" = yes ]; then
	echo
	echo "Edit $config to list your folders, then run:"
	echo "  systemctl --user restart csweb && systemctl --user start csindex"
fi
