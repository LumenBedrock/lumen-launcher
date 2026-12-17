# lumen-wingame

One helper the Linux launcher calls to run **Minecraft for Windows (GDK)** on Linux:
install the engine, sign in, list and download a version, licence-check and start it with lumen.dll.
Python 3 standard library only, host only (not inside the Flatpak sandbox).

Installed next to the launcher (`bin/lumen-wingame`, CMake). The Flatpak launcher copies it to
`~/Lumen/wingame/lumen-wingame` (only when it changed) and runs that copy on the host:
`flatpak-spawn --host --watch-bus --env=LUMEN_WINGAME_DIR=~/Lumen/wingame [--env=LUMEN_WINGAME_*] lumen-wingame ...`.
The host side then has the desktop session's environment (systemd user environment: `DISPLAY`, `WAYLAND_DISPLAY`,
`XDG_RUNTIME_DIR`, `HOME`), not the sandbox's; `LUMEN_WINGAME_HOST_<VAR>=x` in the launcher's environment sets `<VAR>=x`
for the helper (tests: a hidden display). Cancel (SIGTERM to flatpak-spawn) is forwarded to the helper itself, not its
process group; a crashed launcher sends flatpak-spawn SIGTERM too (PR_SET_PDEATHSIG), and `--watch-bus` sends SIGINT if
flatpak-spawn itself is killed. Once `run` reports `running`, the game outlives all of these (as outside the Flatpak);
before that they stop the whole start (see Cancelling).
No `python3` on the host: exit 127, which the launcher words for the player.

Chain: `xodus-cli run` (online licence check, decrypts the exe into memory) -> this helper again as
the "wine" program (stages the decrypted exe in /dev/shm) -> umu-run (Steam Linux Runtime) ->
GDK-Proton-xuser engine. lumen.dll is loaded by `lumen-inject.exe` running in the game's own Wine.

## Command line

```
lumen-wingame [--json] status
lumen-wingame [--json] engine-install
lumen-wingame [--json] login
lumen-wingame [--json] logout
lumen-wingame [--json] switch <account name>
lumen-wingame [--json] versions
lumen-wingame [--json] download <version>
lumen-wingame [--json] run <version> [--dll <path to lumen.dll>] [--offline]
lumen-wingame [--json] stop
```

`--json` may stand anywhere on the line. `<version>` is a name from `versions`, e.g. `1.26.65.1`
(digits and dots only, anything else is refused). `<account name>` is one entry of `accounts` from
`status`, as one argument (it may contain spaces).

## JSON schema (`--json`)

Same conventions as lumen-gdk in launcher mode (`win/lumengdk.h`, `lumengdk::parseLine` reads the
stderr lines unchanged):

- **stderr**: one JSON object per line, only these two kinds:
  - progress: `{"progress":{"phase":"<phase>","done":<int>,"total":<int>}}`
    (`total` 0 = no known size; `done`/`total` are bytes where a size exists)
  - error, at most one, always the last stderr line, only when the exit code is not 0:
    `{"error":{"code":"ERR_...","message":"<one sentence for the player>","detail":"<technical text for the log>"}}`
    (`detail` may be empty; it is a path or xodus-cli's last output line, and xodus-cli runs with
    `XODUS_LOG` removed, so it prints no tokens)
- **stdout**: exactly one JSON object on success (the result below), nothing on failure.
- **exit code**: 0 = ok, 1 = failed (see the error line), 2 = bad command line.

Child output (xodus-cli, umu, Wine, the game) never reaches stdout/stderr; it goes to
`~/Lumen/wingame/logs/<command>.log`.

Without `--json` the same information is printed for a person: `phase done/total` lines and
`error: message [CODE]` on stderr, the result as indented JSON on stdout.

### Results (stdout)

| command | result |
|---|---|
| `status` | `{"data_dir":"/home/u/Lumen/wingame","engine_ready":true,"signed_in":true,"installed":["1.26.65.1"],"running":false,"account":"Gamertag1","accounts":["Gamertag1","Account 2"]}` |
| `engine-install` | `{"engine_ready":true}` |
| `login` | `{"signed_in":true,"account":"Gamertag2"}` (the new account is now the active one) |
| `logout` | `{"signed_in":true,"account":"Gamertag1"}` (the account now active; `{"signed_in":false,"account":""}` when none is left) |
| `switch <name>` | `{"signed_in":true,"account":"Account 2"}` |
| `versions` | `{"versions":[{"version":"1.26.70.1","installed":false},{"version":"1.26.65.1","installed":true}]}` newest first |
| `download <v>` | `{"version":"1.26.65.1","path":"/home/u/Lumen/wingame/games/1.26.65.1"}` |
| `run <v>` | `{"exit_code":0}` once the game has ended (the command blocks while the game runs) |
| `stop` | `{"running":false}`: the game and everything else in our prefix was ended (SIGTERM, 2 s later SIGKILL) |

`engine_ready` = engine, umu, xodus-cli and the Wine prefix are all in place at the pinned versions.
`installed` = versions whose folder holds the game and its encrypted package.
`running` = the game's Wine process (Minecraft.Windows.exe in our prefix) is alive.

Accounts: every Microsoft account signed in here stays saved; one is active, and `download`/`run` use
it. `account` = the active one's display name (`""` when none is saved), `accounts` = all display names,
oldest first. The display name is the account's Xbox gamertag once the Xbox sign-in has run for it
(right after `login`, and at every `run` without `--offline`); until then it is `Account <n>`. `status`
reads only local files. `login` adds an account (or, for an account already saved, replaces its saved
sign-in: same Xbox user id = same account) and makes it active; `logout` removes only the active account
and makes the oldest remaining one active; `switch` makes another saved account active. `signed_in` is
about the active account. `login`, `logout` and `switch` are refused while the game runs.

`run` loads lumen.dll as soon as the game's window exists: `lumen-inject.exe` (taken from the folder of
`--dll`) finds the game by its window class, so it is retried every 2 s until it succeeds; lumen.dll
itself waits for the window before it starts. Cancelling: killing the helper during `engine-install`,
`login` or `download` also ends its xodus/umu child. `run` starts the game in its own session. SIGTERM or SIGINT
before the `running` line stops everything the start began (prefix processes, as `stop`) and ends with
`ERR_CANCELLED`, so no game is left without Lumen; after it, a killed helper leaves the game running (a crashed
launcher must not take the player's game). To close the game on purpose the launcher runs `stop`.

### Progress phases

| command | phases, in order |
|---|---|
| `engine-install` | `xodus`, `unpack`, `umu`, `unpack`, `engine`, `unpack` (bytes downloaded for the three names), then `prefix` (first run also fetches the ~900 MB Steam runtime; no size known) |
| `login` | `login` (the Microsoft sign-in window is open), then `xbox` (Xbox sign-in to learn the gamertag; its failure is no error, the name stays `Account <n>`) |
| `download` | `download` (bytes of the whole package, from xodus-cli's total bar) |
| `run` | `prefix` (only when `REG` changed: imported into the existing prefix), `gameinput` (only when the input redist is put into the prefix), `xbox` (Xbox Live sign-in for the game; not with `--offline`), `licence`, `starting`, `inject` (only with `--dll`), `running` |

Phases a step skips (already installed) are not printed.

### Error codes

Codes shared with lumen-gdk keep their meaning, so `lumengdk::plainError` already words them.

| code | when | commands |
|---|---|---|
| `ERR_AUTH_INTERACTION_REQUIRED` | not signed in, or the saved session expired: run `login` | download, run |
| `ERR_AUTH_CANCELLED` | the sign-in window was closed before finishing | login |
| `ERR_NO_DISPLAY` | the sign-in window found no desktop display (the helper also reads it from `systemctl --user show-environment`) | login |
| `ERR_AUTH_FAILED` | sign-in did not complete for another reason (detail has the last line) | login |
| `ERR_AUTH_SESSION_REFUSED` | Microsoft refused this PC's store session: `logout`, then `login` | download, run |
| `ERR_LICENSE_NOT_ENTITLED` | the signed-in account does not own Minecraft for Windows | download, run |
| `ERR_LICENSE_DEVICE_LIMIT` | the account has 10 store devices; remove some at account.microsoft.com/devices/content | download, run |
| `ERR_LICENSE_UNREADABLE` | Microsoft sent a licence xodus-cli cannot read; try again in a few minutes | download, run |
| `ERR_NO_NETWORK` | a server could not be reached (DNS, refused, unreachable) | engine-install, login, versions, download, run |
| `ERR_HASH_MISMATCH` | a downloaded engine/xodus/umu archive does not match its pinned SHA-256 (nothing installed) | engine-install |
| `ERR_DOWNLOAD_FAILED` | a pinned archive answered with an HTTP error | engine-install |
| `ERR_ENGINE_INSTALL_FAILED` | unpacking or the Wine prefix setup failed (detail says which) | engine-install |
| `ERR_ENGINE_MISSING` | `engine-install` has not completed | login, logout, download, run |
| `ERR_CATALOG_UNAVAILABLE` | the version list was unreadable | versions, download |
| `ERR_VERSION_UNKNOWN` | the version is not in the list | download |
| `ERR_VERSION_NOT_INSTALLED` | `download` that version first | run |
| `ERR_PACKAGE_MISSING` | the game's encrypted package is gone; `download` it again | run |
| `ERR_WRITE_TARGET` | the disk is full | engine-install, download |
| `ERR_DOWNLOAD_FAILED` | the download failed on every mirror (detail has xodus-cli's last line) | download |
| `ERR_GAME_ALREADY_RUNNING` | the game is running already | engine-install, login, logout, switch, download, run |
| `ERR_ACCOUNT_UNKNOWN` | no saved account has that display name | switch |
| `ERR_DLL_MISSING` | `--dll` file or `lumen-inject.exe` beside it not found | run |
| `ERR_INJECT_FAILED` | lumen.dll was not loaded within `LUMEN_WINGAME_INJECT_TIMEOUT`; the game is stopped again | run |
| `ERR_GAME_START_FAILED` | xodus-cli ended before the game started for no reason above, or the game closed before lumen.dll was loaded | run |
| `ERR_CANCELLED` | SIGTERM/SIGINT before `running`: everything the start had begun was stopped | run |
| `ERR_INTERNAL` | a bug in the helper (detail has the exception) | all |
| `ERR_USAGE` | bad command line (exit code 2) | all |

## Files

Everything lives under `~/Lumen/wingame` (`LUMEN_WINGAME_DIR` moves it):

```
engine/      GDK-Proton-xuser (PROTONPATH)        engine.pin   sha256 of the installed archive
umu/umu-run  umu-launcher zipapp; umu/steamrt3    umu.pin
xodus/       xodus-cli + its GPL licence files    xodus.pin
accounts/    0700, one folder per saved Microsoft account, see "Saved accounts" below
xbox/        0700: device-key.json = this PC's P-256 key for Xbox Live (0600, kept: a new key is a new device
             to Xbox; shared by all accounts, as on a Windows PC)
prefix/      the Wine prefix (worlds live here: drive_c/users/steamuser/AppData/Roaming/Minecraft Bedrock)
steamcompat/ STEAM_COMPAT_CLIENT_INSTALL_PATH
games/<ver>/ the game as xodus-cli streams it; Minecraft.Windows.exe stays encrypted on disk,
             .xodus-streaming.msixvc beside it is what `xodus-cli run` decrypts from at every start
logs/        one log per command (game.log for run)
```

Pinned downloads (URL + SHA-256 in the helper's `PINS`): xodus-cli 64d39eb87a56-p15 and engine
GDK-Proton-xuser wow64-archs-native28 from github.com/Wyze3306/BedrockOnLinux releases, umu-launcher
1.4.3 zipapp from github.com/Open-Wine-Components/umu-launcher. umu then fetches the Steam Linux
Runtime itself (its own checks). Version list: MinecraftBedrockArchiver/GdkLinks `urls.json`; every
URL taken from it must be on `*.xboxlive.com`, end in `.msixvc` and carry the Minecraft for Windows
content id, the account's own licence is still needed to decrypt.

### Saved accounts

```
accounts/active                 the active account's <n> (plain text)
accounts/<n>/                   <n> = 1, 2, 3, ... (order of adding; only number-named folders count)
  xodus-home/                   HOME of xodus-cli for this account
    .xodus-keyring.ron          the Microsoft sign-in (0600). Never deleted except by `logout`
  device.json                   the Xbox Live tokens handed to the engine (0600), made at login/run
  account.json                  {"name": "<gamertag>", "xuid": "<Xbox user id>"}, not secret; missing = "Account <n>"
  xodus-home.replaced/          the older sign-in, when a second `login` of the same account replaced it
accounts/.device/xodus-home/    keyring of the last account signed out (user removed, store device kept)
```

Every keyring holds the account's session and this PC's Microsoft Store device registration. Each new
`login` starts from a copy of the active account's keyring (or of `accounts/.device` when none is
active), so xodus-cli replaces only the user and keeps the store device: adding an account does not
register another device (an account may hold 10). The first sign-in on a PC registers one.

Older helpers kept one sign-in in `xodus-home/` and `xbox/device.json`; the first command after the
update moves them (rename, nothing copied or deleted) to `accounts/<n>/` and makes it active.

Adding an existing keyring by hand as another account (helper not running):
```
n=2   # the next free number
mkdir -m 700 -p ~/Lumen/wingame/accounts/$n/xodus-home
install -m 600 <old xodus home>/.xodus-keyring.ron ~/Lumen/wingame/accounts/$n/xodus-home/
lumen-wingame --json status                 # accounts: [..., "Account 2"]
lumen-wingame --json switch "Account 2"     # then a run without --offline fills in its gamertag
```

### What the prefix gets

`engine-install` makes it with `wineboot -u` (cryptbase.dll from the engine seeded first), then imports
`REG` from the helper with `regedit`:

- `HKLM\Software\Microsoft\Windows NT\CurrentVersion\OEM` `ConsoleMode` = 8: the game reads it to pick
  its store backend. Missing (as on a real PC) = "win10.onestore"/"uwp.store"; 8 = "xboxone.store",
  which WineGDK serves. A prefix without it stayed at 39% of the loading bar.
- `HKLM\Software\Microsoft\GamingServices` `IgnoreVersionMismatch` = 1 (1.26.65 asks for a newer
  Gaming Services than the engine reports).
- `HKLM\Software\Wine\WineGDK` `RefreshToken` = `xodus-xbl`: without the value the engine's XUser answers
  every sign-in with 0x80070002 ("Error Code: Llama"); this constant (engine patch 0021) makes it take the
  Xbox user from `xbox/device.json` and never refresh a Microsoft token itself. Not a secret.
- WinHttp `DefaultSecureProtocols` = 0xA00 and `SchannelTLS\Protocols\TLS 1.3\Client` `DisabledByDefault` = 1:
  Wine's WinHTTP stays on TLS 1.2 (as BedrockOnLinux writes them).
- GameInput `RedistDir` (both views) and the `GameInputRedistService` service entry; the files come
  from the game's own `Installers/GameInputRedist.msi` at the first `run`.

`prefix/.lumen-ready` holds a hash of `REG`. When `REG` changes, `status` reports `engine_ready:false`
and `engine-install` (or the next `run`) imports `REG` again into the existing prefix (no new wineboot, worlds stay).

## Environment switches

| variable | use |
|---|---|
| `LUMEN_WINGAME_DIR` | data folder (default `~/Lumen/wingame`) |
| `LUMEN_WINGAME_PIN_XODUS`, `_PIN_UMU`, `_PIN_ENGINE` | `"<url> <sha256>"` replaces that pin (tests, or a local `file://` archive) |
| `LUMEN_WINGAME_XODUS` | use this xodus-cli binary instead of the pinned one (tests, rig) |
| `LUMEN_WINGAME_INDEX_URL` | version list URL (tests) |
| `LUMEN_WINGAME_RIG=1` | test rig only: hidden X server settings (`MESA_VK_WSI_DEBUG=sw`, vkd3d present-wait off) and no sound |
| `LUMEN_WINGAME_INJECT_TIMEOUT` | seconds to wait for the game window before injection fails (default 300) |
| `LUMEN_WINGAME_XBL_BASE` | tests only: send the Xbox Live requests to `<base>/<host><path>` (the fake server) |

## Xbox Live sign-in for the game

`run` (not `--offline`) hands the game a signed-in Xbox user before it starts, so servers, friends and
Realms work. Design, sources and what each field means: `mcbe-qol/docs/win/xbox-signin-linux.md`.

1. `xodus-cli xbl-ticket --client-id <MSAAppId>` (from the game's `MicrosoftGame.Config`, else
   `0000000040159362`) turns the saved Microsoft sign-in into two RPS tickets (stdout, never logged).
2. On the host's TLS (Wine's gets reset by Microsoft's auth hosts): device.auth (`RpsTicket d=`), then
   user.auth and SISU for profile, PlayFab, multiplayer, Realms and licensing in parallel; an audience SISU
   refuses is asked from XSTS (device-bound, then user only). Every request carries the ES256
   proof-of-possession `Signature` made with this PC's P-256 key (pure Python, checked against openssl in the test).
3. `xbox/device.json` (0600, replaced in one step, under 64 KiB, every value a string) and
   `WINEGDK_PREAUTH_DEVICE=Z:\...\xbox\device.json` for the engine; the prefix has `RefreshToken=xodus-xbl`.

A saved `device.json` is reused while every token has at least 3 hours left (the engine cannot renew a
token in the game; a longer session can lose online features until the game is restarted). Anything that
fails starts the game offline, with one line in `logs/game.log`:
`xbox: offline start, sign-in step failed: <step>: <HTTP status / XErr / reason>`. Success writes
`xbox: signed in (profile, playfab, multiplayer, realms, licensing); shortest token valid N h` or
`xbox: reusing the saved sign-in; ...`. No token, XUID or gamertag is ever written to a log.

## Limits (not built)

- Host only: no Flatpak sandbox. xodus-cli's sign-in window needs the host's WebKitGTK 4.1.
- The game runs on X11 (`PROTON_ENABLE_WAYLAND=0`, `WAYLAND_DISPLAY` removed): a Wayland session needs XWayland.
- The GameInput redist is put into the prefix once; a newer one in a later game's MSI is not taken.
- `download` has no stall timeout and no free-space check before it starts (xodus-cli's own check is mapped).
- A new engine pin only replaces the engine; the prefix is updated by Proton itself, never rebuilt (worlds live in it).

## Offline test

`./test.sh` runs every subcommand against a fake xodus-cli, fake umu-run, fake Wine and fake
archives in a temporary folder (no network, no game, nothing outside that folder). The Xbox sign-in
runs against `fake/xbl-server` (request shapes, every signature verified by openssl through
`fake/check-xbl-signatures`, expiry handling, every failure starting the game offline, file modes);
with no fake server running, Xbox requests go to a closed local port. It also checks the
helper with `py_compile`, and, if `~/Lumen/win/games/1.26.65/Installers/GameInputRedist.msi`
exists, that the GameInput extractor gets the known files out of the real MSI.

## Live test steps (advisor)

Each step needs his OK where it signs in or starts the game. Run from this folder.

1. Pins: `curl -fsIL <url>` for the three URLs in `PINS` (the xodus release tag
   `xodus-64d39eb87a56-p15` is assumed, the other two follow BedrockOnLinux's own URL scheme).
   Fix the URL if one is 404; the hashes are the ones of the archives on this PC.
2. `./lumen-wingame --json engine-install` (or with `LUMEN_WINGAME_PIN_ENGINE="file://$HOME/projects/tools/win/engine/dl/GDK-Proton-xuser-wow64-archs-native28.tar.gz 1dfbacaced7a2a3e3fcc4e23a1727ee82b3a98f0fa88fc6bcf0675c7c9c66fb0"`
   to skip the 417 MB download). Expect `engine`, `prefix` progress, then `{"engine_ready":true}`;
   check `prefix/system.reg` has `IgnoreVersionMismatch` and `GameInput\RedistDir`.
3. `./lumen-wingame --json status`.
4. Sign-in without spending a new store device: drop an existing xodus keyring in as an account
   (see "Saved accounts"), then `status` must say `"signed_in":true` after `switch`. A real `login`
   (webview window, maybe a pkexec password prompt that may be cancelled) only when he wants to test that path.
5. `./lumen-wingame --json versions`: check the list parses and names look like `1.26.65.1`.
6. `./lumen-wingame --json download <newest that Lumen supports>` (about 2.5 GB): progress lines
   must climb; then `status` lists it.
7. Not entitled: needs an account without the game; otherwise check `logs/download.log` wording
   against the `NOT_OWNED` pattern when it happens.
8. Hidden display run: `Xvfb :99 ...` as in `mcbe-qol/tools/gdk_run.sh`, then
   `DISPLAY=:99 LUMEN_WINGAME_RIG=1 ./lumen-wingame --json run <ver> --dll ~/projects/mcbe-qol/build-lumen-win/lumen.dll`;
   expect `xbox`, `licence`, `starting`, `inject`, `running`; `lumen-win.log` in
   `prefix/drive_c/users/steamuser/AppData/Local/Lumen` shows mod_init; mouse look works in a world
   (GameInput redist from the game's MSI).
9. Same on his normal desktop without `LUMEN_WINGAME_RIG` (sound on, normal window).
10. `run` while the game is open -> `ERR_GAME_ALREADY_RUNNING`; network off -> `ERR_NO_NETWORK`.
11. Xbox sign-in (his OK: it asks login.live.com and Xbox Live with his account): the step list with the
    log lines that mean success is in `mcbe-qol/docs/win/xbox-signin-linux.md`, section 7.
