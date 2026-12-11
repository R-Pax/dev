{ config, lib, pkgs, ... }:

let
  nymVersion = "2026.17.0";

  nymCore = pkgs.stdenv.mkDerivation {
    pname = "nym-vpn-core";
    version = nymVersion;

    src = pkgs.fetchurl {
      url = "https://github.com/nymtech/nym-vpn-client/releases/download/nym-vpn-v${nymVersion}/nym-vpn-core-v${nymVersion}_linux_aarch64.tar.gz";
      hash = "sha256-Z0qsHpSLxDYIG2HuEfGXP8TnQ0QmBhq7Tiqo3ijenBo=";
    };

    sourceRoot = "nym-vpn-core-v${nymVersion}_linux_aarch64";
    dontConfigure = true;
    dontBuild = true;

    nativeBuildInputs = [ pkgs.autoPatchelfHook ];

    buildInputs = with pkgs; [
      dbus
      libmnl
      libnftnl
      openssl
      polkit
      stdenv.cc.cc.lib
    ];

    installPhase = ''
      install -Dm755 -t "$out/bin" \
        nym-vpnd \
        nym-vpnc \
        nym-socks5-proxy \
        nym-exclude
    '';

    meta.platforms = [ "aarch64-linux" ];
  };

  # ---------------------------------------------------------------------------
  # NymVPN SETTINGS
  # Edit this block. Boolean values are explicitly applied on every daemon
  # start, so an old value left in nym's state database cannot silently win.
  # ---------------------------------------------------------------------------
  settings = {
    enable = true;

    # Connect when NymVPN starts. Requires an account already configured with
    # nym-vpnc account set "24 passwords"
    autoConnect = true;

    tunnel = {
      # Full mixnet mode uses twoHop = false. true selects the two-hop mode
      twoHop = true;
      ipv6 = true;

      # Normally leave netstack disabled. Nym describes this as test-oriented
      netstack = false;

      # auto | on | off. `auto` tries the normal tunnel first, then a bridge
      bridgeMode = "auto";

      # auto | quic | tls | ssh. Used when a bridge is in use
      bridgeTransport = "auto";

      # Use location data when choosing nearby gateways
      geoLocation = false;

      # Prefer independent entry/exit gateways 
      gatewayIndependence = true;
    };

    mixnet = {
      # Lower loop-cover delay means more frequent loop-cover packets.
      # Nym's named rates are 200 ms (base), 40 ms (5x), 20 ms (10x), 10 ms (20x)
      loopCoverStreamAverageDelayMs = 200;

      # Average per-mixnode delay. Higher values increase latency
      averagePacketDelayMs = 15;

      # Message interval: 5-50 ms. UI equivalents: 30 ms ~0.7 Mbps,
      # 20 ms ~1 Mbps, 10 ms ~2 Mbps. 20 ms is the default 
      messageSendingAverageDelayMs = 20;

      # false keeps Poisson rate limiting enabled; true disables it
      disableRealTrafficPoissonRate = false;
    };

    adBlocking = false;

    privacy = {
      # Anonymous aggregate network statistics (disabled by default)
      networkStatistics = false;

      # Do not report those statistics while disconnected from the VPN
      allowStatisticsWhileDisconnected = false;
    };

    # Allow LAN access to preserve local discovery / AirPlay on end0
    # Set false to block access to local network devices while connected
    allowLan = true;

    dns = {
      # Whether Quad9 may be selected among Nym's default DNS servers
      allowQuad9 = true;

      # Optional custom DNS URLs, for example:
      # [ "https://dns.quad9.net/dns-query#dns.quad9.net" ]
      customEnabled = false;
      customServers = [ ];
    };

    gateway = {
      # null means automatic selection. Set e.g. "NL" to pin by country.
      entryCountry = null;
      exitCountry = null;

      # Used when the corresponding country is null (automatic selection).
      entryAutoExcludeJurisdiction = true;
      exitAutoExcludeJurisdiction = true;

      residentialExit = false;
    };
  };

  bool = value: if value then "on" else "off";
  cli = "${nymCore}/bin/nym-vpnc";

  gatewayArgs = lib.escapeShellArgs (
    (if settings.gateway.entryCountry == null then
      [ "--entry-auto-exclude-jurisdiction" (bool settings.gateway.entryAutoExcludeJurisdiction) ]
    else
      [ "--entry-country" settings.gateway.entryCountry ])
    ++
    (if settings.gateway.exitCountry == null then
      [ "--exit-auto-exclude-jurisdiction" (bool settings.gateway.exitAutoExcludeJurisdiction) ]
    else
      [ "--exit-country" settings.gateway.exitCountry ])
    ++ [ "--residential-exit" (bool settings.gateway.residentialExit) ]
  );

  customDnsArgs = lib.escapeShellArgs (
    lib.concatMap (server: [ "--url" server ]) settings.dns.customServers
  );

  applySettings = pkgs.writeShellScript "nym-vpn-apply-settings" ''
    set -euo pipefail

    cli="${cli}"
    ready=0

    # nym-vpnd starts before its local RPC socket is necessarily ready.
    for attempt in $(${pkgs.coreutils}/bin/seq 1 30); do
      if "$cli" tunnel get >/dev/null 2>&1; then
        ready=1
        break
      fi
      ${pkgs.coreutils}/bin/sleep 1
    done

    if [ "$ready" -ne 1 ]; then
      echo "nym-vpnd did not expose its CLI/RPC interface within 30 seconds" >&2
      exit 1
    fi

    # Core tunnel mode, transport and mixnet parameters.
    "$cli" tunnel set \
      --ipv6 ${bool settings.tunnel.ipv6} \
      --two-hop ${bool settings.tunnel.twoHop} \
      --netstack ${bool settings.tunnel.netstack} \
      --bridge-mode ${settings.tunnel.bridgeMode} \
      --transport-preference ${settings.tunnel.bridgeTransport} \
      --geo-location ${bool settings.tunnel.geoLocation} \
      --gateway-independence ${bool settings.tunnel.gatewayIndependence} \
      --loop-cover-stream-average-delay ${toString settings.mixnet.loopCoverStreamAverageDelayMs} \
      --average-packet-delay ${toString settings.mixnet.averagePacketDelayMs} \
      --message-sending-delay ${toString settings.mixnet.messageSendingAverageDelayMs} \
      --disable-real-traffic-poisson-rate ${bool settings.mixnet.disableRealTrafficPoissonRate}

    # Other daemon settings.
    "$cli" ad-block set ${bool settings.adBlocking}
    "$cli" network-stats set \
      --enabled ${bool settings.privacy.networkStatistics} \
      --allow-disconnected ${bool settings.privacy.allowStatisticsWhileDisconnected}
    "$cli" lan set ${if settings.allowLan then "allow" else "block"}
    "$cli" dns default quad9 set ${bool settings.dns.allowQuad9}

    # Clear stale custom DNS first, then apply exactly the configured list.
    "$cli" dns custom clear
    ${if settings.dns.customServers == [ ] then "" else ''
      "$cli" dns custom set ${customDnsArgs}
    ''}
    "$cli" dns custom ${if settings.dns.customEnabled then "enable" else "disable"}

    # Gateway constraints are set as a complete desired state each time.
    "$cli" gateway set ${gatewayArgs}

    # Set autoconnect last. Trigger an initial connect when enabled so a first
    # install does not need a second reboot to pick up autoConnect=true.
    "$cli" auto-connect set ${bool settings.autoConnect}
    if [ "${bool settings.autoConnect}" = "on" ]; then
      "$cli" connect || echo "NymVPN connect request was not accepted; daemon remains running" >&2
    else
      "$cli" disconnect || true
    fi
  '';

in
assert builtins.elem settings.tunnel.bridgeMode [ "auto" "on" "off" ];
assert builtins.elem settings.tunnel.bridgeTransport [ "auto" "quic" "tls" "ssh" ];
assert settings.mixnet.loopCoverStreamAverageDelayMs >= 0
  && settings.mixnet.loopCoverStreamAverageDelayMs <= 200;
assert settings.mixnet.averagePacketDelayMs >= 0
  && settings.mixnet.averagePacketDelayMs <= 200;
assert settings.mixnet.messageSendingAverageDelayMs >= 5
  && settings.mixnet.messageSendingAverageDelayMs <= 50;
assert (!settings.dns.customEnabled) || settings.dns.customServers != [ ];
lib.mkIf settings.enable {
  # Required for the Nym tunnel and for the prebuilt M4 kernel (CONFIG_TUN=m).
  boot.kernelModules = [ "tun" ];
  networking.firewall.checkReversePath = lib.mkDefault "loose";

  users.groups.nym-vpn = { };
  users.users.pax.extraGroups = [ "nym-vpn" ];

  # Nym's Linux split-tunnelling helper is a setuid-root executable upstream.
  # NixOS manages that privilege through security.wrappers rather than chmod.
  security.wrappers.nym-exclude = {
    source = "${nymCore}/bin/nym-exclude";
    owner = "root";
    group = "root";
    setuid = true;
  };

  systemd.tmpfiles.rules = [
    "L+ /usr/bin/ip - - - - ${pkgs.iproute2}/bin/ip"
  ];

  systemd.services.nym-vpnd = {
    description = "NymVPN daemon";
    after = [
      "NetworkManager.service"
      "systemd-resolved.service"
      "systemd-tmpfiles-setup.service"
    ];
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [
      iproute2
      iptables
      nftables
      coreutils
    ];

    # Runs as root, as the upstream service requires route and firewall access.
    serviceConfig = {
      ExecStart = "${nymCore}/bin/nym-vpnd -v run-as-service";
      ExecStartPost = "${applySettings}";
      Restart = "on-failure";
      RestartSec = "2s";
      LimitCORE = 0;
    };
  };

  environment.systemPackages = [ nymCore ];
}

