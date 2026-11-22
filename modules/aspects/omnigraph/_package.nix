# Omnigraph's release archive, adopted rather than built. Upstream's flake
# compiles the Rust workspace with fenix and naersk (Lance, Arrow, DataFusion),
# which is a multi-hour build on this machine. The archive carries the same
# binaries their installer ships and links nothing but glibc and libgcc_s, so
# autoPatchelf is the whole port.
#
# Pin the version: the archive's storage format and HTTP contract move with the
# CLI, and the skill exported for agents has to match it.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "omnigraph";
  version = "0.16.0";

  src = fetchurl {
    url = "https://github.com/ModernRelay/omnigraph/releases/download/v${finalAttrs.version}/omnigraph-linux-x86_64.tar.gz";
    hash = "sha256-mwgPdh49Dsdnmly2DUebouiYK/l5dCCit1zpnCsCl3k=";
  };

  # The archive has no top-level directory.
  sourceRoot = ".";

  nativeBuildInputs = [ autoPatchelfHook ];
  # libgcc_s.so.1 is the only dependency stdenv does not supply.
  buildInputs = [ stdenv.cc.cc.lib ];

  # Stripped upstream; stripping 273 MB again is wasted work.
  dontStrip = true;

  # omnigraph-azure-admission is omitted: Azure Blob storage is a preview the
  # CLI refuses to write without that wrapper, and nothing here uses Azure.
  installPhase = ''
    runHook preInstall
    install -Dm755 omnigraph "$out/bin/omnigraph"
    install -Dm755 omnigraph-server "$out/bin/omnigraph-server"
    runHook postInstall
  '';

  meta = {
    description = "Graph database CLI and server";
    homepage = "https://www.omnigraph.dev";
    license = lib.licenses.mit;
    mainProgram = "omnigraph";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
