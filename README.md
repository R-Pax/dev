# Multi-platform config files

This repo includes a reproducible config for macOS, arch (very alpha) & nixOS (wip).

# Setting the configs up

## macOS & Arch

```
cd ~/Documents
git clone https://github.com/R-Pax/dev
sudo bash macOS.sh/arch.sh
```

## nixOS 

1. From macOS 27 on an M4 Mac mini:

```
curl -fsSL https://install.gravitylinux.org | sh
```

2. From fedora, 
```
git clone https://github.com/R-Pax/NixOS-Installer 
cd NixOS-Installer
```

3.
```
sudo bash install-nixos-m4.sh
```

4. From nixOS
```
git clone https://github.com/R-Pax/dev
cd dev
sudo nixos-rebuild switch --flake ./Documents/dev/nix#nixos-m4
```


