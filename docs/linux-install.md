# Building and installing RMobl on Linux

How to build the Linux app from source and install it for your own user, without
`sudo`, with an entry in the desktop's menu. The repository has no installer, so
this unpacks the package and links to it.

It needs x86-64 and glibc 2.38 or newer, as on Ubuntu 24.04. See
[Linux](../README.md#linux) in the README for what the build can do and its
limits.

## Build

Use Flutter 3.47.0, the version CI uses. On Ubuntu 24.04, install the rest with:

```sh
sudo apt install clang cmake ninja-build pkg-config git libgtk-3-dev libpulse-dev meson
```

Run everything below from the root of the repository, in one terminal, since
later steps use `version`:

```sh
version="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' pubspec.yaml)"
flutter build linux
tool/package_linux.sh
tool/check_linux_package.sh "build/rmobl-linux-x64-$version.tar.gz"
```

The first build downloads native dependencies, so it needs a network connection.

To try the app without installing it, stop after `flutter build linux` and run
`build/linux/x64/release/bundle/rmobl`.

## Install

Close RMobl first if it is running. This replaces any copy already in
`~/.local/opt/rmobl`:

```sh
rm -rf ~/.local/opt/rmobl
mkdir -p ~/.local/opt/rmobl ~/.local/bin
tar -xzf "build/rmobl-linux-x64-$version.tar.gz" -C ~/.local/opt/rmobl --strip-components=1
ln -sfn ~/.local/opt/rmobl/rmobl ~/.local/bin/rmobl
```

`rmobl` then starts it from a terminal, if `~/.local/bin` is on your `PATH`.

## Add a menu entry

```sh
install -Dm644 store/google-play/icon.png \
  ~/.local/share/icons/hicolor/512x512/apps/org.gregoire.rmobl.png

mkdir -p ~/.local/share/applications
cat > ~/.local/share/applications/org.gregoire.rmobl.desktop <<EOF
[Desktop Entry]
Type=Application
Name=RMobl
Comment=Push-to-talk, calls and messages over Reticulum
Exec=$HOME/.local/opt/rmobl/rmobl
Icon=org.gregoire.rmobl
Terminal=false
Categories=Network;
StartupWMClass=org.gregoire.rmobl
EOF
```

RMobl appears under Internet or Network, depending on the desktop. If it does
not, log out and in.

## Import your identity

RMobl creates an identity the first time it needs one. To use one you already
have, import it. RMobl can read:

- a text file holding the key that **Export identity** shows in RMobl, or that
  Sideband or `rnid -B` gives;
- a Sideband backup, `sideband_backup_*.tar.gz`; or
- a Reticulum identity file.

RMobl's own export shows the key as text and can copy it, but does not write a
file. Either paste that key, or save it as the only text in a file.

1. Open **Push to talk**. If you are connected, disconnect: the identity
   buttons show only while disconnected.
2. Importing replaces the identity this computer has now. If you may want that
   one again, select **Export identity**, then **Show key**, and keep the key
   somewhere safe.
3. Select **Import identity**, then **Choose file**, and choose your file. Or
   paste the key into **Private key**.
4. Check the **Sideband address** shown. If the identity came from Sideband, it
   must match the address Sideband shows.
5. Select **Replace identity**.

Anyone with the key can impersonate you and read what is sent to you. Delete the
file once it is imported, unless it is your only copy, and do not put it in this
repository. A Sideband backup also holds your messages. See
[Identity](../README.md#identity) for more.

## USB radios

Your user must be in the `dialout` group. Log out and in after adding it:

```sh
sudo usermod -aG dialout "$USER"
```

## Update

Pull the new source, then repeat [Build](#build) and [Install](#install). The
menu entry needs no change.

## Uninstall

```sh
rm -rf ~/.local/opt/rmobl
rm -f ~/.local/bin/rmobl \
  ~/.local/share/applications/org.gregoire.rmobl.desktop \
  ~/.local/share/icons/hicolor/512x512/apps/org.gregoire.rmobl.png
```

Your identity is kept in `~/.local/share/org.gregoire.rmobl`, which none of
these steps touch. Deleting that directory loses the identity, so export it
first if you may want it again.
