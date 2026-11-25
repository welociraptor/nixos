# Studio's source build is Zed's GPUI, which is a multi-hour build here, so the
# release tarball is adopted. Upstream builds it on Ubuntu 22.04 and links
# nothing but the libraries below; the rest GPUI opens at run time.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  alsa-lib,
  fontconfig,
  freetype,
  libglvnd,
  libx11,
  libxcb,
  libxcursor,
  libxi,
  libxkbcommon,
  libxrandr,
  vulkan-loader,
  wayland,
}:

let
  # The binary links only libxcb, libxkbcommon and libxkbcommon-x11. Everything
  # else GPUI (vulkan, EGL, Wayland, Xcursor/Xi/Xrandr) and font discovery
  # (fontconfig, freetype) resolve with dlopen, so they need an rpath rather
  # than a DT_NEEDED entry. Upstream's flake names this same set for Linux.
  # libgcc_s is the one dependency stdenv does not supply.
  dlopenLibs = [
    alsa-lib
    (lib.getLib fontconfig)
    freetype
    libglvnd
    libx11
    libxcb
    libxcursor
    libxi
    libxkbcommon
    libxrandr
    vulkan-loader
    wayland
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "omnigraph-studio";
  version = "0.4.11";

  src = fetchurl {
    url = "https://github.com/ModernRelay/omnigraph-studio/releases/download/v${finalAttrs.version}/omnigraph-studio-${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-XwLSVhpMzWgXfng4BSBb9/1CNbeshPE+CEwf26yk02c=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = dlopenLibs ++ [ stdenv.cc.cc.lib ];

  # `buildInputs` alone would satisfy autoPatchelf but leave no rpath behind,
  # because none of these is a DT_NEEDED entry.
  runtimeDependencies = dlopenLibs;

  installPhase = ''
    runHook preInstall
    install -Dm755 bin/omnigraph-studio "$out/bin/omnigraph-studio"
    install -Dm644 share/applications/omnigraph-studio.desktop \
      "$out/share/applications/omnigraph-studio.desktop"
    install -Dm644 share/icons/hicolor/512x512/apps/omnigraph-studio.png \
      "$out/share/icons/hicolor/512x512/apps/omnigraph-studio.png"
    runHook postInstall
  '';

  meta = {
    description = "Desktop app for browsing and changing Omnigraph graphs";
    homepage = "https://github.com/ModernRelay/omnigraph-studio";
    license = lib.licenses.gpl3Plus;
    mainProgram = "omnigraph-studio";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
