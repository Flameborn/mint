# Using Mint from other apps

Hand Mint files with `NSWorkspace.open(_:withApplicationAt:configuration:)` or `open -a Mint path`. The bundle ID is `com.flameborn.mint`.

| Handed over | Mint opens |
|---|---|
| A folder | a window with a shell in it |
| An executable script ending in `.command` or `.tool` | a window that runs it |
| Any other file | a window in the folder it is in; the file is not run |

A script is typed at the first prompt of the user's shell, in the home folder, so it should change to the folder it needs. The shell stays when it ends, and Mint says its exit status if it failed. Let the script end with the exit status of what it ran; it need not start a shell. A script may delete itself.

If macOS marked the script as downloaded (quarantine), Mint asks before running it.
