{ lib, appimageTools, fetchurl }:

let
  pname = "signal-desktop-beta";
  version = "8.37.0-beta.1";
  src = fetchurl {
    url = "https://updates.signal.org/desktop/signal-desktop-beta_arm64.AppImage";
    hash = "sha256-fhRWj7zS51p0VmjXdrbK0IZNQEw8bbLVGx78JbM6Mq4=";
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraInstallCommands = ''
    mkdir -p $out/share/applications
    cat > $out/share/applications/${pname}.desktop <<EOF
    [Desktop Entry]
    Name=Signal Beta
    Exec=${pname} %U
    Icon=signal-desktop-beta
    Type=Application
    Categories=Network;InstantMessaging;
    EOF
  '';

  meta = {
    description = "Signal Private Messenger (beta)";
    homepage = "https://signal.org/";
    license = lib.licenses.agpl3Plus;
    platforms = [ "aarch64-linux" ];
    mainProgram = "signal-desktop-beta";
  };
}
