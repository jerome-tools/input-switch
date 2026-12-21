#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Switch Monitor Input
# @raycast.mode silent

# Optional parameters:
# @raycast.icon 🖥️
# @raycast.packageName InputSwitch
# @raycast.description Switch the monitor between this Mac and the other device.

/Applications/InputSwitch.app/Contents/MacOS/InputSwitch toggle
