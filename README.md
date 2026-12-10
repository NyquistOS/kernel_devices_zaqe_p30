# ZAQE P30 kernel

Build files of the ZAQE P30 kernel, built from the Android Common Kernel
(`common/`, branch `nyquist-24.0`) with Kleaf. This repository is checked
out at `devices/zaqe/p30` by the `ack.xml` manifest of `kernel_manifest`.

| File | Contents |
|---|---|
| `BUILD.bazel` | kernel build, device tree images and dist target |
| `dist.sh` | assembles the output in the layout of `device/zaqe/p30-kernel` |
| `modules.*` | modules of each partition, in load order |

The board device tree (`mt6765-zaqe-p30.dts`), the overlay the stock LK
bootloader requires (`mt6765-zaqe-p30-lk.dtso`) and the config fragment
(`zaqe_p30_gki.fragment`) are in `common/`.

## Module signing key

The kernel only loads modules with a SHA-256 signature by the key of its
build (`CONFIG_MODULE_SIG_FORCE`). The key belongs to whoever builds the
kernel and is never part of a source tree. Generate one once:

    mkdir -p ~/keys/kernel && cd ~/keys/kernel && umask 077
    openssl req -new -nodes -utf8 -sha256 -days 36500 -batch -x509 \
        -config <checkout>/common/certs/default_x509.genkey \
        -outform PEM -out signing_key.pem -keyout signing_key.pem

The build reads it from a Bazel repository outside the checkout: a
directory holding the key (or a symbolic link to it) as `signing_key.pem`,
an empty `REPO.bazel` and a `BUILD.bazel` with

    exports_files(["signing_key.pem"], visibility = ["//visibility:public"])

Pass that directory and the key to the build:

    tools/bazel run \
        --inject_repository=nyquist_module_signing_key=<dir> \
        --//devices/zaqe/p30:module_signing_key=@nyquist_module_signing_key//:signing_key.pem \
        //devices/zaqe/p30:zaqe_p30_dist -- --dest_dir=<out>

Without a key the build stops. The kernel embeds only the certificate, and
its configuration names the key by file name only. The dist script fails
if a private key shows up in its output.

Kleaf builds `sign-file` against BoringSSL, which signs through PKCS#7
only; `common/` carries a `sign-file` change that lets it sign with
SHA-256 there.

## Output

    Image.gz                         kernel image (LK only boots gzip)
    dtb/mt6765-zaqe-p30.dtb          SoC device tree in a DT table
    dtbo.img                         LK overlay, one entry with id 0
    kernel.config                    kernel config
    modules/vendor_ramdisk/          modules.load, modules.load.recovery
    modules/vendor_dlkm/             modules.load
    modules/system_dlkm/             GKI modules, modules.load

The modules are stripped and signed. The device build must install them as
they are: stripping would drop the signature.
