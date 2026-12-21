# InputSwitch

A software KVM switch for your Mac. One monitor, two devices: your Mac and a PS5, a work laptop, a gaming PC... Press **⌥Q** (Option + Q) and the monitor switches to the other device. Press it again to come back.

It talks to the monitor over DDC/CI, the same cable that carries the picture, so there's no extra hardware and no pressing the monitor's fiddly buttons.

- **Windows follow you.** On a MacBook, while the monitor shows the other device, macOS treats it as switched off, so your windows move to the laptop screen instead of staying stuck on a monitor you can't see. Switch back and they return.
- **Brightness slider** in the menu bar, which works even while the monitor shows the other device.
- **Works from anywhere:** a command line for Raycast, Alfred, Shortcuts or a Stream Deck.

## Install

1. Install [m1ddc](https://github.com/waydabber/m1ddc), which does the talking to the monitor:
   ```bash
   brew install m1ddc
   ```
2. Download **InputSwitch.zip** from the [latest release](../../releases/latest), unzip it and drag **InputSwitch** into **Applications**.
3. Open it. The first time, macOS will say it can't verify the developer (the app isn't notarized by Apple): go to **System Settings → Privacy & Security**, scroll down, click **Open Anyway** next to InputSwitch, then open it again.

Needs a Mac with Apple Silicon (m1ddc's DDC support is Apple Silicon only) and macOS 13 or newer. DDC/CI must be turned on in your monitor's own menu; it usually is by default.

## Set it up (once)

Click the ⇄ icon in the menu bar.

1. **This Mac:** while the monitor shows your Mac, choose **This Mac → Use the input it's showing now**.
2. **Other device:** switch the monitor to the other device with its own buttons, then choose **Other device → Use the input it's showing now**. Rename it (PS5, Work laptop…) from the same menu.

You can also pick an input from the list (HDMI 1, DisplayPort 1, USB-C…). Reading it from the monitor is safer, because some brands use their own numbers.

Then press **⌥Q**. Tick **Open at Login** so it's always there.

## Command line

```bash
/Applications/InputSwitch.app/Contents/MacOS/InputSwitch toggle   # switch to the other one
/Applications/InputSwitch.app/Contents/MacOS/InputSwitch other    # show the other device
/Applications/InputSwitch.app/Contents/MacOS/InputSwitch mac      # show this Mac
/Applications/InputSwitch.app/Contents/MacOS/InputSwitch status
```

A ready-made [Raycast script command](raycast/input-switch.sh) is in `raycast/`: in Raycast, open **Settings → Extensions → Script Commands → Add Directories** and pick that folder.

## Good to know

- **The monitor doesn't switch:** check that DDC/CI is on in its menu, and try another cable or port. Some USB-C hubs and docks don't pass DDC through.
- **More than one external monitor:** InputSwitch switches the first one m1ddc finds.
- **Stuck with no picture on the monitor?** Press ⌥Q again, or log out and back in: hiding the monitor from macOS only lasts until then. Unplugging and replugging it also brings it back.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh install   # build, copy to /Applications, launch
./build.sh zip       # build InputSwitch.zip for sharing
```

## License

MIT
