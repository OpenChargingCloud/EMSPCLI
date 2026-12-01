# Installing the EMSP as a systemd service

A step-by-step guide for a Linux machine with systemd: from a build on any
machine to an EMSP that starts with the machine, restarts after a crash, and
is administered over SSH. What a node does under systemd, and why, is
explained in WWCP_Node's
[Running under systemd](../libs/WWCP_Node/README.md#running-under-systemd);
the EMSP's own summary is in the [README](../README.md#running-it-under-systemd).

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
there is to copy. For an ARM server, `--runtime linux-arm64`.


## 2. Put it on the server

```
sudo mkdir -p /opt/emspcli
sudo cp -r publish/emspcli/. /opt/emspcli/
sudo chmod +x /opt/emspcli/EMSPCLI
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
sudo sh -c '/opt/emspcli/EMSPCLI --systemd-unit --any --authorize-ssh-key root=/etc/emspcli/you.pub > /etc/systemd/system/emspcli.service'
```

`--any` listens on every address rather than on the loopback alone: the CPOs
and the drivers reach the EMSP from elsewhere. The other switches of
`EMSPCLI --help` work here as well - `--port`, `--ssh-port`, `--https` and
the rest. Paths on this command line are paths on the server; they are not
looked at when the unit is written.

Read the unit before using it: its comments say where things go, and which
capability it grants and why. To change the command line later, write the
unit again the same way, then `sudo systemctl daemon-reload` and
`sudo systemctl restart emspcli`.


## 5. Start it

```
sudo systemctl daemon-reload
sudo systemctl enable --now emspcli
systemctl status emspcli
journalctl -u emspcli -f
```

The service is `Type=notify`: `systemctl start` returns once the EMSP listens,
and `systemctl status` shows a line of its own state.
`journalctl -u emspcli -p warning` shows the warnings alone.

Then sign in:

```
ssh -p 22355 root@127.0.0.1
```

The web interface is on port 2355, `http://<server>:2355/`.


## 6. Open the ports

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

Keep the port of OCPI above 1024. The unit grants the capability for a port
below 1024 only to the ports of the web interface, of SSH and of the
redirect, because it is written from the command line and never reads the
configuration file.


## Where things are

| | |
|---|---|
| `/opt/emspcli/` | the program, read-only for the service |
| `/etc/systemd/system/emspcli.service` | the unit |
| `/etc/emspcli/` | what you give it: your SSH key |
| `/var/lib/emspcli/` | what it keeps: `configuration.json` and its OCPI files, `accounts/`, `pki/` with the MO root, the certificate store, the SSH host key - 0700, for the service alone |
| `/var/log/emspcli/` | its log files, which are never deleted by the EMSP |

The service runs as a user systemd makes for it (`DynamicUser=yes`), so
systemd keeps these two directories in `/var/lib/private/emspcli` and
`/var/log/private/emspcli` and links them where the table says.
`--config`, `--accounts` and `--log-file` still put things elsewhere - on a
path the service may write to.


## Updating it

Build anew as in step 1, then:

```
sudo systemctl stop emspcli
sudo rm -rf /opt/emspcli
sudo mkdir -p /opt/emspcli
sudo cp -r publish/emspcli/. /opt/emspcli/
sudo chmod +x /opt/emspcli/EMSPCLI
sudo systemctl start emspcli
```

What the EMSP keeps stays in `/var/lib/emspcli`, the host key among it, so SSH
clients still recognise it. A newer version may write a different unit: write
it again as in step 4 and compare before `daemon-reload`.


## Backing it up

Everything worth keeping is in `/var/lib/emspcli`, private keys among it -
keep the backup as safe as the server:

```
sudo systemctl stop emspcli
sudo tar -C /var/lib/private -czf emspcli-state.tar.gz emspcli
sudo systemctl start emspcli
```


## Removing it

```
sudo systemctl disable --now emspcli
sudo rm /etc/systemd/system/emspcli.service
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
