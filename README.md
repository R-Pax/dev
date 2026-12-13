# Multi-platform config files

This repo includes a reproducible config for macOS, arch (very alpha) & nixOS [wip](./QUIRKS.md).

# Structure

## macOS & Arch

Every config file lives under the arch or macOS directories. 
The bash scripts will download the programs from the respective package manager and then
symlink the files to their expected destination.

## nix 

Configuration.nix has every program package listed, including some non-official
packages such as vesktop.nix and helium.nix. 

nix's configuration files (not program configs) live under dev/nix, the program 
configs live under dev/nix/home/conf, dev/nix/home/link.nix will grab those 
files and copy them to their expected locations.

# Setting the configs up

## macOS & Arch

```
cd ~/Documents
git clone https://codeberg.org/R-Pax/dev
cd dev
sudo bash macOS.sh/arch.sh
```

## nixOS 

1. From macOS 27 on an M4 Mac mini:

```
curl -fsSL https://install.gravitylinux.org | sh
```

2. From Fedora:
!!! You will need to update the disk UUID @lines 38 & 39 for this to work
```
git clone https://codeberg.org/R-Pax/dev
cd dev
sudo bash ./nix/install.sh
```

3. From nixOS
You'll need to either log in to your nym account: 
```
nym-vpnc account set "passwd passwd passwd"
```
or disable it if you're not a nym user:
``` 
nym-vpnc auto-connect set off
nym-vpnc disconnect
nym-vpnc status
```

After you can build the flake with:
```
sudo nixos-rebuild switch --flake ./Documents/dev/nix#nixos-m4
```


