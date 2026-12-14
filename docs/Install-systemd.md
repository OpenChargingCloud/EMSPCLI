# Installing the EMSP as a systemd service

A step-by-step guide for a Linux machine with systemd: from a build on any
machine to an EMSP that starts with the machine, restarts after a crash, is
administered over SSH, and reads renewed certificates without a restart. What a node does under systemd, and why, is
explained in WWCP_Node's
[Running under systemd](../libs/WWCP_Node/README.md#running-under-systemd);
the EMSP's own summary is in the [README](../README.md#running-it-under-systemd),
and the same steps in short, as tried in a container, in [systemd.md](systemd.md).

The names below are the ones the EMSP picks for itself: the service is
`emspcli`, the program lies in `/opt/emspcli`, what it keeps in
`/var/lib/emspcli`, its log files in `/var/log/emspcli`.


## 1. Build it

On the build machine - Windows, Linux or macOS - with the .NET 11 SDK and
Node.js, in a checkout with its submodules:

```
dotnet publish EMSPCLI --configuration Release --runtime linux-x64 --self-contained --output publish/emspcli
```

`--self-contained` takes the .NET runtime along, so that the server needs
none. Without it, install the .NET 11 runtime on the server instead. The web
interface is built by npm and embedded, so `publish/emspcli` is everything
there is to copy. For an ARM server, `--runtime linux-arm64`. The program in
it is `cloud.charging.open.EMSP`, after its assembly.


## 2. Put it on the server

```
sudo mkdir -p /opt/emspcli
sudo cp -r publish/emspcli/. /opt/emspcli/
sudo chmod +x /opt/emspcli/cloud.charging.open.EMSP
```

`/opt/emspcli` belongs to root and stays read-only for the service.


## 3. Bring your SSH key

Under systemd there is no prompt at the console: the command line of the EMSP
is served over SSH alone. Give the account `root` of the EMSP - an account of
the EMSP, not of the machine - your public key, so that no password and no
key pair have to be made up at the first start:

```
sudo mkdir -p /etc/emspcli
sudo cp ~/.ssh/id_ed25519.pub /etc/emspcli/you.pub
```

Without it, the first start writes the password of `root`, and a private key
made up for it, to `/var/lib/emspcli/first-start.txt` - not into the journal,
which the groups adm and systemd-journal can read. Read it once with
`sudo cat`, then delete it.


## 4. Write the unit

The EMSP writes its own unit. Everything on the command line beside
`--systemd-unit` becomes the command line the service starts with:

```
sudo sh -c '/opt/emspcli/cloud.charging.open.EMSP --systemd-unit --any --authorize-ssh-key root=/etc/emspcli/you.pub > /etc/systemd/system/emspcli.service'
```

`--any` listens on every address rather than on the loopback alone: the CPOs
and the drivers reach the EMSP from elsewhere. The other switches of
`cloud.charging.open.EMSP --help` work here as well - `--port`, `--ssh-port`, `--https` and
the rest. Paths on this command line are paths on the server; they are not
looked at when the unit is written.

Read the unit before using it: its comments say where things go, and which
capability it grants and why. To change the command line later, write the
unit again the same way, then `sudo systemctl daemon-reload` and
`sudo systemctl restart emspcli`.


## 5. Let systemd hold the ports (optional)

With socket activation systemd opens the ports itself and hands them to the
EMSP when it starts it. They are open before the EMSP is and stay open while
it restarts: a CPO or a browser connecting meanwhile waits rather than being
refused. And a port below 1024 needs no capability of the service this way.
The EMSP writes this unit as well, with the same switches as the service:

```
sudo sh -c '/opt/emspcli/cloud.charging.open.EMSP --systemd-socket --any > /etc/systemd/system/emspcli.socket'
```

It holds the ports of the command line - the web interface, SSH and, with
`--https`, the redirect. The WebSocket port of OCPI, where the CPOs connect,
is switched on by the `webSocketServer` section of the configuration file
alone (see step 6 of [systemd.md](systemd.md) for the exact commands), and is
off where it says nothing. Where it is on, add `--ocpi-socket`:

```
sudo sh -c '/opt/emspcli/cloud.charging.open.EMSP --systemd-socket --any --ocpi-socket > /etc/systemd/system/emspcli.socket'
```

It adds `ListenStream=2359`, on every address with `--any` and without it,
as the WebSocket server listens on every address where the file names none.
A port the file names instead of 2359 is a `ListenStream=` of its own.

Each socket is taken by the listener of the EMSP on the same port; one that
none takes is said as a warning in the journal at every start - 2359 with
the WebSocket server switched off, say -, and a client connecting to it
waits without an answer.


## 6. Start it

```
sudo systemctl daemon-reload
sudo systemctl enable --now emspcli
systemctl status emspcli
journalctl -u emspcli -f
```

With the socket unit of step 5, start both:
`sudo systemctl enable --now emspcli.socket emspcli.service`.

The service is `Type=notify`: `systemctl start` returns once the EMSP listens,
and `systemctl status` shows a line of its own state.
`journalctl -u emspcli -p warning` shows the warnings alone.

Then sign in:

```
ssh -p 22355 root@127.0.0.1
```

The web interface is on port 2355, `http://<server>:2355/`.


## 7. Open the ports

| Port | What | Who needs it |
|---|---|---|
| 2355 | the web interface and the JSON API, OCPI's HTTP routes among them | drivers, operators, CPOs |
| 2359 | the WebSocket port of OCPI, where the CPOs connect | CPOs |
| 22355 | SSH: the command line, and OCPI over SSH | administrators, CPOs over SSH |

`--port` and `--ssh-port` move the first and the last, the section
`webSocketServer` of the configuration file the second. Open what is needed
in the machine's firewall, for example with ufw:

```
sudo ufw allow 2355/tcp
sudo ufw allow 2359/tcp
sudo ufw allow from 192.0.2.0/24 to any port 22355 proto tcp
```

A port below 1024 - 443 for the web interface, say - takes one of two
ways. With the socket unit of step 5 every port may be below 1024, as long
as the socket unit names it. Without it, the service unit grants the
capability for the ports of the web interface, of SSH and of the redirect
alone: it is written from the command line and never reads the configuration
file, so keep the port of OCPI above 1024 then.


## 8. Renewing certificates without a restart

```
sudo systemctl reload emspcli
```

reads again what the EMSP keeps in files and may change while it runs: the
certificate store - a renewed TLS certificate is served from then on - the
connections of the CPOs, the chains it accepts for their client
certificates, and its log file, opened anew by its name. The configuration
file is not read again: its ports and addresses take
`sudo systemctl restart emspcli`. What could not be read is said in the
journal, and the rest is read all the same.


## Where things are

| | |
|---|---|
| `/opt/emspcli/` | the program, read-only for the service |
| `/etc/systemd/system/emspcli.service` | the unit |
| `/etc/systemd/system/emspcli.socket` | its ports, with socket activation |
| `/etc/emspcli/` | what you give it: your SSH key |
| `/var/lib/emspcli/` | what it keeps: `configuration.json`, `ocpi/`, `accounts/`, `cards/`, `drivers/`, `pki/` (MO root, contracts, ticket issuer and CPO roots), `connections/`, `ocpp-client-trust/`, `websocket-logins.json`, `certificates/`, `ssh/`, `known-servers.json` - 0700, for the service alone |
| `/var/log/emspcli/` | its log files, which are never deleted by the EMSP |

The service runs as a user systemd makes for it (`DynamicUser=yes`), so
systemd keeps these two directories in `/var/lib/private/emspcli` and
`/var/log/private/emspcli` and links them where the table says.
`--config`, `--accounts` and `--log-file` still put things elsewhere - on a
path the service may write to.


## Updating it

Build anew as in step 1, then:

```
sudo systemctl stop emspcli.socket emspcli.service
sudo rm -rf /opt/emspcli
sudo mkdir -p /opt/emspcli
sudo cp -r publish/emspcli/. /opt/emspcli/
sudo chmod +x /opt/emspcli/cloud.charging.open.EMSP
sudo systemctl start emspcli.socket emspcli.service
```

What the EMSP keeps stays in `/var/lib/emspcli`, the host key among it, so SSH
clients still recognise it. Without the socket unit, `emspcli` alone is
stopped and started. With it, stop the socket unit as well: while it holds
the ports, the first connection starts the service again - with half a
program, in the middle of the copy.
A newer version may write different units: write them again as in steps 4
and 5 and compare before `daemon-reload`.


## Backing it up

Everything worth keeping is in `/var/lib/emspcli`, private keys among it -
keep the backup as safe as the server:

```
sudo systemctl stop emspcli.socket emspcli.service
sudo tar -C /var/lib/private -czf emspcli-state.tar.gz emspcli
sudo systemctl start emspcli.socket emspcli.service
```


## Removing it

```
sudo systemctl disable --now emspcli.socket emspcli
sudo rm -f /etc/systemd/system/emspcli.service /etc/systemd/system/emspcli.socket
sudo systemctl daemon-reload
sudo rm -rf /opt/emspcli /etc/emspcli
```

`/var/lib/emspcli` and `/var/log/emspcli` stay until you delete them as well -
with them the accounts, the MO root and every contract issued below it.


## When it does not start

- `systemctl status emspcli` and `journalctl -u emspcli -e` say why.
- The unit does not restart exit codes 1 and 2: a configuration or a command
  line the EMSP refused, or a port somebody else holds. Starting again
  changes none of them, so it stays failed until that is fixed.
- A crash is restarted after five seconds.
- With socket activation, a warning in the journal about a socket no
  listener takes is a `ListenStream=` of a port the EMSP does not listen on -
  check the port of the `webSocketServer` section against the socket unit,
  and whether that section switches the WebSocket server on at all.
