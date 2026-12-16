#! /bin/bash
# Builds the otr toolchain and the otter-shell desktop applications from
# source in a Fedora 45 container with podman. No packaging: each component
# gets its own tarball (a usr/ subtree, sometimes etc/) in ./output/components.
#
#   ./build.sh                 build everything
#   IMAGE=fedora:46 ./build.sh (any glibc >= 2.44 release works)
#
# Components land in ./output/components/<name>.tar.gz; see MANIFEST there.
set -eu

cd "$(dirname "$0")"

# Fedora 45 is the oldest release whose glibc (2.44) satisfies the otr
# toolchain's bundled LTO plugin; 43/44 fail to link.
IMAGE=${IMAGE:-fedora:45}

mkdir -p output work

# Everything the build needs lives under work/ (sources, caches, results);
# the container writes there as root, so clean it up with:
#   podman run --rm -v "$PWD/work":/w "$IMAGE" rm -rf /w/src /w/stage /w/otr-out
podman run --rm \
    -v "$PWD":/pack:ro \
    -v "$PWD/work":/work \
    -w /work \
    "$IMAGE" bash -eu -c '
        set -o pipefail
        bash /pack/build-in-container.sh 2>&1 | tee /work/build.log
    ' || BUILD_FAILED=1

if [ -d work/components ]; then
    mkdir -p output/components
    rm -f output/components/*.tar.gz output/components/MANIFEST
    comps=(work/components/*.tar.gz)
    if [ ${#comps[@]} -gt 0 ] && [ -e "${comps[0]}" ]; then
        cp -v "${comps[@]}" output/components/
    fi
    [ -f work/components/MANIFEST ] && cp -v work/components/MANIFEST output/components/
fi

echo
echo "component tarballs: ./output/components/"
echo "staged trees:       ./work/stage/<component>/usr"
if [ "${BUILD_FAILED:-0}" = 1 ]; then
    echo "WARNING: the build reported failures; see ./work/build.log"
    echo "           and ./work/FAILED for the list of components."
    exit 1
fi