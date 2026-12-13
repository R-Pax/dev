# Known problems in the nixOS installer

1. Disk UUIDs are hardcoded, they need to be updated on every install
- On the radar for a fix soon
2. The Signal package installs the latest version which messes up the hash when there are new updates
- I'll keep it this way until the aarch64 version leaves beta
3. nym blocks all traffic when not logged in or turned off
- Since I'm currently the only person using this it will stay like this 
4. Hyprpaper doesn't automatically start 
- On the radar for a fix soon
5. Sleeping doesn't work
- On the radar for a fix soon
6. Turning the display off for more than 5 minutes makes nixOS shut down but not the computer
- On the radar for a fix soon (might be harder than expected)
7. Helium fingerprint scrambling does not work
- I have no idea what's causing this
