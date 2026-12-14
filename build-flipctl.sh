#!/bin/bash
# build-flipctl.sh - build flipctl for the image, as $IMG_OUT/flipctl-overlay.tar.zst.
#
# The archive holds what the rootfs unpacks onto /usr after the ospack, relative to that
# prefix: bin/flipctl, its remote-view assets under share/flipctl, and the four files the
# repository ships in systemd/, which are the unit and the three things it cannot start
# without.
# build-rootfs-img.sh runs this when the archive is missing, as it does build-ospack.sh.
#
# No apps. The image ships none: flipctl's app manager lists what the catalogue offers
# and downloads what somebody asks for, into the user's own Apps folder. That replaced
# both of the things this used to do, shipping the radio built and shipping every other
# app as sources for the device to compile, and with them the framework and fonts that
# an on-device build needed.
#
# Native on an arm64 builder, cross anywhere else. Nothing here links a C library (EGL
# and GBM are dlopened, wayland-client uses its Rust backend, slint renders in software),
# so a cross build needs the aarch64 std and a linker and nothing else.
: "${IMG_OUT:=out}"
: "${KEEP_SRC:=no}"
: "${FLIPCTL_DIR:=src/flipctl}"
: "${FLIPCTL_OUT:=prebuilt/flipctl}"
: "${FLIPCTL_GIT:=https://github.com/flipperdevices/flipctl-slint.git}"
: "${FLIPCTL_BRANCH:=dev}"
: "${FLIPCTL_FEATURES:=device,slint,remote,wayland,gpu}"

set -eo pipefail

SRC=$FLIPCTL_DIR
OUT=$FLIPCTL_OUT
PKG=flipctl
ARCHIVE=$IMG_OUT/flipctl-overlay.tar.zst

command -v cargo >/dev/null || { echo "build-flipctl: cargo not found" >&2; exit 1; }

# slint 1.17.1 sets the floor. An older cargo gets there through the resolver instead,
# a hundred lines of "requires rustc" for every crate in the graph, so check it here.
MSRV=92
ver=$(cargo --version 2>/dev/null | awk '{print $2}')
case "$ver" in 1.*) minor=${ver#1.}; minor=${minor%%.*} ;; *) minor=0 ;; esac
case "$minor" in ''|*[!0-9]*) minor=0 ;; esac
if [ "$minor" -lt "$MSRV" ]; then
        echo "build-flipctl: cargo ${ver:-unknown} is too old; flipctl needs 1.$MSRV (slint 1.17.1)" >&2
        echo "build-flipctl: on Debian, apt-get install -t trixie-backports cargo rustc libstd-rust-dev" >&2
        exit 1
fi

# Cross unless the builder is already arm64. Passing --target on an arm64 builder too
# would flatten this, at the cost of cargo building every proc macro and build script for
# the host separately from the target, which is the slint compiler twice over.
TARGET_ARG=()
if [ "$(uname -m)" != aarch64 ]; then
        TARGET=aarch64-unknown-linux-gnu
        TARGET_ARG=(--target "$TARGET")
        export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc
        # a toolchain carries the host's standard library and no other, and without the
        # target's the build fails a long way in with "can't find crate for std"
        [ -d "$(rustc --print sysroot)/lib/rustlib/$TARGET" ] || {
                echo "build-flipctl: no std for $TARGET" >&2
                echo "build-flipctl: on Debian, apt-get install libstd-rust-dev:arm64" >&2
                exit 1
        }
fi

# The checkout, fetched as build-ospack.sh fetches its repositories: KEEP_SRC=no clones
# afresh, update pulls, anything else uses what is there.
case "${KEEP_SRC}" in
        update) if [ -d "$SRC" ]; then git -C "$SRC" pull; fi ;;
        no) rm -rf "$SRC" ;;
esac
[ -d "$SRC" ] || git clone --depth 1 -b "$FLIPCTL_BRANCH" "$FLIPCTL_GIT" "$SRC"

# cargo install builds and places the binary in one step, and --root makes the staging
# tree what it installs into: bin/flipctl, already the install layout. --no-track
# keeps the .crates.toml it would leave beside it out of a tree that becomes /usr,
# --target-dir keeps the build cache in the checkout rather than the temporary directory
# cargo install builds in and throws away, and --locked pins what cargo build would:
# this is the one cargo command that ignores a lockfile unless told not to.
rm -rf "$OUT"
cargo install --path "$SRC/bin/$PKG" --root "$OUT" --no-track --locked \
        --target-dir "$SRC/target" "${TARGET_ARG[@]}" --features "$FLIPCTL_FEATURES"
# The browser view's own files: the device photo it draws the panel into.
mkdir -p "$OUT/share/flipctl/assets"
cp -R "$SRC/crates/flipper-ui/assets/remote" "$OUT/share/flipctl/assets/remote"

# The unit ships from the repository, not a copy in overlays/, so a deploy from a
# checkout restarts the same unit the image boots.
install -D -m 644 "$SRC/systemd/flipctl.service" "$OUT/lib/systemd/system/flipctl.service"

# What the unit needs in place before it can start, staged into the vendor paths under
# /usr rather than /etc, which is where a deploy onto a running system writes them.
#
# The groups are the ones that bite: SupplementaryGroups names `gpio` and `leds`, and
# systemd refuses to start a unit naming a group that does not exist, with 216/GROUP and
# nothing on the panel. sysusers creates them at boot, and the udev rule hands the
# gpiochip and spidev nodes and the network LEDs' attributes to them.
install -D -m 644 "$SRC/systemd/flipctl.sysusers.conf" "$OUT/lib/sysusers.d/flipctl.conf"
install -D -m 644 "$SRC/systemd/70-flipctl-devices.rules" \
        "$OUT/lib/udev/rules.d/70-flipctl-devices.rules"
# flipctl runs outside a login session, where polkit refuses NetworkManager to
# the user unless a rule grants it.
install -D -m 644 "$SRC/systemd/50-flipctl-networkmanager.rules" \
        "$OUT/share/polkit-1/rules.d/50-flipctl-networkmanager.rules"

# Modes fixed rather than taken from the checkout, owners root, times the commit's and
# entries sorted, so one binary always packs to one archive.
find "$OUT" -type d -exec chmod 755 {} +
find "$OUT/share" -type f -exec chmod 644 {} +
mkdir -p "$IMG_OUT"
tar -C "$OUT" --sort=name --owner=0 --group=0 --numeric-owner \
        --mtime="@$(git -C "$SRC" log -1 --format=%ct)" -cf - . \
        | zstd -q -T0 -12 -f -o "$ARCHIVE"

echo "build-flipctl: $ARCHIVE, $(du -h "$ARCHIVE" | cut -f1), flipctl $(git -C "$SRC" rev-parse --short=12 HEAD)"
