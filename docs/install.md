# Installing Talkie

The kit is one file, `talkie-<version>-x86_64`, with Talkie, its speech engines and Tcl/Tk. To build or run Talkie from a checkout, see [development.md](development.md).

## Requirements

- An x86-64 processor.
- glibc 2.28 or newer. Alpine and other musl systems do not work.
- An X display.
- A US keyboard layout. Talkie types the ASCII characters of a US keyboard. With another layout active, wrong characters appear.
- The [libraries below](#libraries).
- Disk space: 180 MB for the file and 363 MB unpacked, with one speech model. More models are optional.
- To download models: `curl` or `wget`, and `sha256sum`.

## Libraries

Talkie needs libstdc++, libasound, libX11, libXft, libXext, libXrender, fontconfig, freetype and zlib. Desktop installations usually have them. The commands also install the DejaVu fonts, which the tests used.

| Distribution | Command |
|---|---|
| Debian 12, Ubuntu 20.04 and 22.04 | `sudo apt-get install libstdc++6 libasound2 libx11-6 libxft2 libxext6 libxrender1 libfontconfig1 libfreetype6 zlib1g fonts-dejavu-core` |
| Debian 13, Ubuntu 24.04 and 26.04 | `sudo apt-get install libstdc++6 libasound2t64 libx11-6 libxft2 libxext6 libxrender1 libfontconfig1 libfreetype6 zlib1g fonts-dejavu-core` |
| AlmaLinux 8 and 9, Amazon Linux 2023 | `sudo dnf install libstdc++ alsa-lib libX11 libXft libXext libXrender fontconfig freetype zlib dejavu-sans-fonts` |
| AlmaLinux 10, Fedora 43 and 44 | `sudo dnf install libstdc++ alsa-lib libX11 libXft libXext libXrender fontconfig freetype zlib-ng-compat dejavu-sans-fonts` |
| openSUSE Leap 15.6 and 16.0, Tumbleweed | `sudo zypper install libstdc++6 libasound2 libX11-6 libXft2 libXext6 libXrender1 fontconfig libfreetype6 libz1 dejavu-fonts` |
| Arch | `sudo pacman -Syu gcc-libs alsa-lib libx11 libxft libxext libxrender fontconfig freetype2 zlib ttf-dejavu` |
| Void | `sudo xbps-install -S libstdc++ alsa-lib libX11 libXft libXext libXrender fontconfig freetype zlib dejavu-fonts-ttf` |

## Download and start

Download the kit from <https://apps.rkroll.com/talkie/>. Make it executable and run it:

```bash
chmod +x talkie-*-x86_64
./talkie-*-x86_64
```

The first start unpacks to `~/.cache/talkie/`, which must allow programs to run (not mounted `noexec`). Only one Talkie runs at a time; starting a second one raises the first one's window.

The kit contains the speech model Parakeet 110M and uses it on the CPU, so a new installation needs no download.

To start and stop dictation from a key binding, bind a key to `talkie-<version>-x86_64 toggle`.

## Models

Talkie can also download 18 models: five for `whisper-ov`, eight for `whisper-cpp` and five for `sherpa-onnx`. Settings lists those of the engine chosen under Engine, and marks the ones that are not installed with a download icon. [MODELS.md](../MODELS.md#downloads) lists them.

Downloaded models go to `~/.local/share/talkie/models/` (`$XDG_DATA_HOME/talkie/models/`). Put other models in the same folder, in a subfolder named for the engine: `vosk/`, `sherpa-onnx/`, `whisper-ov/` or `whisper-cpp/`. `TALKIE_MODELS` names a different folder.

## Typing: `/dev/uinput`

Talkie types through `/dev/uinput`. Many systems let only root open it. The window then says `Talkie cannot type` when it starts, and dictated text appears only in the window. These commands load the module at every boot and let the `input` group use it:

```bash
sudo modprobe uinput
echo uinput | sudo tee /etc/modules-load.d/uinput.conf
echo 'KERNEL=="uinput", GROUP="input", MODE="0660", OPTIONS+="static_node=uinput"' | sudo tee /etc/udev/rules.d/99-uinput.rules
sudo udevadm control --reload-rules
sudo udevadm trigger --sysname-match=uinput
sudo usermod -a -G input $USER
```

Log out and in again. A member of the `input` group can also read every keyboard and mouse, so any program you run can see what you type. Any program you run can also type into your windows through `/dev/uinput`.

Talkie sends the keys of a US keyboard, so switch to a US layout before you dictate. It leaves out characters that a US keyboard lacks, such as é and —, and the window names them.

## Microphone and sound server

Talkie records through ALSA. Its `default` device goes through PipeWire or PulseAudio when the ALSA plugin for that server is installed:

| Distribution | PipeWire | PulseAudio |
|---|---|---|
| Debian, Ubuntu | `pipewire-alsa` | `libasound2-plugins` |
| Fedora, AlmaLinux, Amazon Linux | `pipewire-alsa` | `alsa-plugins-pulseaudio` |
| Arch | `pipewire-alsa` | `pulseaudio-alsa` |
| openSUSE | `pipewire-alsa` | `alsa-plugins-pulse` |
| Void | `alsa-pipewire` | `alsa-plugins-pulseaudio` |

Ubuntu 20.04 and 22.04 and AlmaLinux 8 have no `pipewire-alsa` package.

Choose the microphone in Settings, on the Microphone page. Press Start and speak. The level bar beside the button moves, and the text appears under it.

## Graphics cards

Only `whisper-cpp` uses a graphics card. It needs the Vulkan loader and the card's Vulkan driver: Mesa for AMD and Intel, NVIDIA's own driver for NVIDIA.

| Distribution | Loader | AMD | Intel |
|---|---|---|---|
| Debian, Ubuntu | `libvulkan1` | `mesa-vulkan-drivers` | `mesa-vulkan-drivers` |
| Fedora, AlmaLinux, Amazon Linux | `vulkan-loader` | `mesa-vulkan-drivers` | `mesa-vulkan-drivers` |
| Arch | `vulkan-icd-loader` | `vulkan-radeon` | `vulkan-intel` |
| openSUSE | `libvulkan1` | `libvulkan_radeon` | `libvulkan_intel` |
| Void | `vulkan-loader` | `mesa-vulkan-radeon` | `mesa-vulkan-intel` |

Then, in Settings:

1. Set Engine to `whisper-cpp`.
2. Choose a model. An icon marks the ones that need a download.
3. Choose the card under Device. A card without a driver is not listed.

## Intel NPU

`whisper-ov` and Silero can run on an Intel NPU. Install Intel's NPU driver, including its compiler, and the Level Zero loader (`libze_loader.so.1`). The kit does not contain either. If they are outside the system's library folders, name their folder in `LD_LIBRARY_PATH` when you start Talkie. Your user must be able to open `/dev/accel/accel0`. Then choose NPU in Settings, as the Device on the Speech page, and on the Detecting speech page for Silero.

## Problems

```bash
./talkie-<version>-x86_64 --check
```

`--check` prints whether each engine loads, then the devices, microphones and `/dev/uinput` access it found. It exits 1 if an engine cannot load. A missing sound library shows as `microphones: cannot list` and does not change the exit status. It does not test the libraries the window needs. If the window does not open, run the kit from a terminal and read the error, which names the missing library.

If a file of the unpacked kit is missing or damaged, quit Talkie, delete the unpacked kits and start Talkie again. It unpacks a new copy:

```bash
rm -rf ~/.cache/talkie/kit-*
```

Talkie refuses to start from an unpacked kit that belongs to another user. Set `XDG_CACHE_HOME` to a folder of your own.

Talkie writes its messages to the terminal it was started from.

## Files

| Path | Contents |
|---|---|
| `~/.cache/talkie/kit-<id>/` | the unpacked kit |
| `~/.cache/talkie/ov/` | compiled models, safe to delete |
| `~/.local/share/talkie/models/` | models |
| `~/.talkie.conf`, or `$XDG_CONFIG_HOME/talkie.conf` if that variable is set | settings |
| `~/.talkie` | whether dictation is on |

The kit does not log the text you dictate to a file. `XDG_CACHE_HOME` and `XDG_DATA_HOME` move the cache and data folders.

## Upgrading and removing

To upgrade, quit Talkie, delete the old file, then start the new one. It unpacks and removes older `kit-*` folders that no running program uses. Settings and models are kept.

To remove Talkie, delete the kit file, `~/.cache/talkie/`, `~/.local/share/talkie/`, `~/.talkie` and the settings file. Remove `/etc/udev/rules.d/99-uinput.rules`, `/etc/modules-load.d/uinput.conf` and your `input` group membership if nothing else needs them.

## What was tested

In containers of AlmaLinux 8, 9 and 10, Amazon Linux 2023, Arch, Debian 12 and 13, Fedora 43 and 44, openSUSE Leap 15.6 and 16.0 and Tumbleweed, Ubuntu 20.04, 22.04, 24.04 and 26.04, and Void, each with the libraries above:

- `--check` loaded all four engines.
- Each engine transcribed one recording on the CPU, with the same text as a checkout.
- The window opened on a virtual X server.

Not tested in the containers: microphones, sound servers, typing, the effect of the udev rule, desktop environments, Wayland, graphics cards and the NPU. The sound server and Vulkan package names were found in each distribution's repositories but not installed. `udevadm verify` accepts the udev rule.
