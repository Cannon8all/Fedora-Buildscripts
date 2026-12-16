#! /bin/bash
# Builds otr, zoolander and zoolander-settings from source in a Fedora 45
# container with podman. No packaging: the result is a staged /usr tree in
# ./work/prefix plus a tarball in ./output.
#
#   ./build.sh            build everything
#   IMAGE=fedora:46 ./build.sh    (any glibc >= 2.44 release works)
set -eu

cd "$(dirname "$0")"

# Fedora 45 is the oldest release whose glibc (2.44) satisfies the otr
# toolchain's bundled LTO plugin; 43/44 fail to link.
IMAGE=${IMAGE:-fedora:45}

mkdir -p output work

# Everything the build needs lives under work/ (sources, caches, results);
# the container writes there as root, so clean it up with:
#   podman run --rm -v "$PWD/work":/w "$IMAGE" rm -rf /w/src /w/prefix /w/otr-out
podman run --rm \
    -v "$PWD":/pack:ro \
    -v "$PWD/work":/work \
    -w /work \
    "$IMAGE" bash -eu -c '
        set -o pipefail
        bash /pack/build-in-container.sh 2>&1 | tee /work/build.log
    '

find work -maxdepth 1 -name 'zoolander-stack-*.tar.gz' -exec cp -v {} output/ \;
mkdir -p output/components
cp -v work/components/*.tar.gz output/components/ 2>/dev/null || true
echo
echo "staged tree: ./work/prefix   (usr/bin, usr/lib64, usr/share)"
echo "tarballs:    ./output/  +  ./output/components/ (zoolander, zoolander-settings)"