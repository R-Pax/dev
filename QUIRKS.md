# Known problems in the nixOS build

1. The Fedora partition doesn't get deleted and takes up a lot of space.
- On the radar for a fix soon
2. Sleeping doesn't work
- On the radar for a fix soon

# Known quirks

1. Disk UUIDs are hardcoded, they need to be updated on every install
- On the radar for a fix soon
2. The Signal package installs the latest version which messes up the hash when there are new updates
- I'll keep it this way until the aarch64 version leaves beta
3. nym blocks all traffic when not logged in or turned off
- Since I'm currently the only person using this it will stay like this 
4. Hyprpaper doesn't automatically start 
- On the radar for a fix soon
