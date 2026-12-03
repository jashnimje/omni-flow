# Screen mirror server

`scrcpy-server-v5.0.1` is the unmodified server from the scrcpy 5.0.1 release (Apache-2.0, see `assets/third_party/scrcpy/`). The live mirror pushes it to a TV or phone over ADB and runs it there to stream the screen as H.264.

- Source: https://github.com/Genymobile/scrcpy/releases/download/v5.0.1/scrcpy-server-v5.0.1
- Size: 733930 bytes
- SHA-256: `764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536`, as published in the release's `SHA256SUMS.txt` and as the asset digest.

The engine pins this hash (`scrcpyServerSha256` in `packages/omniflow_engine/lib/src/devices/mirror/scrcpy_server.dart`) and refuses any other file, so updating the server means changing the file, its size and its hash together. The server refuses to start unless the version it is given matches its own.
