#!/bin/zsh
# Builds the GlassTube logo generator and renders the app icons, the tvOS icon layers and Top Shelf
# images, and the README logo from source.jpg (the artwork).
#   scripts/logo/generate.sh            → renders into $GLASSTUBE_LOGO_OUT (default ~/DevTemp/glasstube/logo)
#   scripts/logo/generate.sh --install  → same, then copies the results into the asset catalogs and docs/
# Review sheets (home-screen mocks, tvOS layer shifts, matting) land in <out>/out/review.
set -euo pipefail
here="${0:A:h}"
repo="${here:h:h}"
out="${GLASSTUBE_LOGO_OUT:-${HOME}/DevTemp/glasstube/logo}"
mkdir -p "${out}"
swiftc -O -o "${out}/glasstube-logo" "${here}/Core.swift" "${here}/Extract.swift" "${here}/Design.swift" \
  "${here}/Output.swift" "${here}/main.swift"
"${out}/glasstube-logo" extract "${here}/source.jpg" "${out}"
"${out}/glasstube-logo" render "${out}"
[[ "${1:-}" == "--install" ]] || exit 0

r="${out}/out"
brand="${repo}/GlassTubeApp/GlassTube tvOS/Assets.xcassets/App Icon & Top Shelf Image.brandassets"
for layer in Back Middle Front; do
  cp "${r}/tvos/${layer}/icon-tv-400x240.png" "${r}/tvos/${layer}/icon-tv-800x480.png" \
    "${brand}/App Icon.imagestack/${layer}.imagestacklayer/Content.imageset/"
  cp "${r}/tvos/${layer}/icon-tv-appstore-1280x768.png" \
    "${brand}/App Icon - App Store.imagestack/${layer}.imagestacklayer/Content.imageset/"
done
cp "${r}/tvos/icon-tv-topshelf-1920x720.png" "${r}/tvos/icon-tv-topshelf-3840x1440.png" \
  "${brand}/Top Shelf Image.imageset/"
cp "${r}/tvos/icon-tv-topshelf-wide-2320x720.png" "${r}/tvos/icon-tv-topshelf-wide-4640x1440.png" \
  "${brand}/Top Shelf Image Wide.imageset/"
cp "${r}/ios/AppIcon.png" "${r}/ios/AppIcon-Dark.png" "${r}/ios/AppIcon-Tinted.png" \
  "${repo}/GlassTubePhone.swiftpm/Sources/Assets.xcassets/AppIcon.appiconset/"
cp "${r}/docs/glasstube-logo.png" "${repo}/docs/"
echo "installed into the asset catalogs and docs/"
