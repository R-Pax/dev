{ pkgs, ... }:
{
  users.mutableUsers = true;
  users.users."pax" = {
    shell = pkgs.zsh;
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" "video" "audio" "input" ];
  };
}
