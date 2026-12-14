# EMSPCLI as a systemd service

These steps set up the EMSP on a Linux machine with systemd. It then:

* starts at boot,
* is restarted if it crashes,
* tells systemd when it is ready,
* writes its log into the journal,
* reads renewed certificates without a restart.

The commands below are for that Linux machine. Every step was tried in a
`debian:13` container with systemd. A longer walk through the same steps,
with the reasons behind them, is [Install-systemd.md](Install-systemd.md).


## What the service does

* **`Type=notify`.** The EMSP tells systemd `READY=1` once the web interface
  and SSH answer, so `systemctl start` waits for that. When it is told to
  stop, it says `STOPPING=1`. `systemctl status` shows a status line:
  `EMSP on http://any:2355/, command line on ssh://any:22355.`
* **The watchdog.** With `WatchdogSec=` in the unit, the EMSP checks in at
  half that interval. If the check-ins stop, systemd restarts it.
* **The journal.** Every line carries its priority, so
  `journalctl -u emspcli -p warning` shows warnings and worse.
* **Its own files.** The configuration, the OCPI files, the accounts, `cards/`,
  `drivers/`, the MO root and ticket issuer below `pki/`, `connections/`,
  `ocpp-client-trust/`, `websocket-logins.json`, the certificate store and the
  SSH host key go to `/var/lib/emspcli`. The log files go to
  `/var/log/emspcli`. Both directories belong to the service alone.
* **No prompt.** systemd gives the EMSP no terminal. Its command line is
  served over SSH only, on port 22355 by default.
* **Hardening.** It runs as a user made for it (`DynamicUser=yes`) and sees
  the rest of the system read-only. It gets no capability, unless a port of
  the command line is below 1024.

The EMSP listens on three ports, and opens no other:

| Port | What | Switched on |
|---|---|---|
| 2355 | the web interface and the JSON API, OCPI's HTTP routes among them | always; `--port` moves it |
| 22355 | SSH: the command line, and OCPI over SSH | unless `--no-ssh`; `--ssh-port` moves it |
| 2359 | the WebSocket port of OCPI, where the CPOs connect | only by the `webSocketServer` section of `configuration.json`, which also moves it |


## 1. Build it

The build needs the .NET 11 SDK and Node.js, because the web interface is
built along with the EMSP. Build on any machine that has them:

```
git clone --recurse-submodules https://github.com/OpenChargingCloud/EMSPCLI.git
cd EMSPCLI
dotnet publish EMSPCLI --configuration Release --runtime linux-x64 --self-contained --output publish/emspcli
```

`--self-contained` takes the .NET runtime along, so the target machine needs
none. Use `--runtime linux-arm64` for an ARM machine. The program is
`cloud.charging.open.EMSP`, after its assembly. Copy the result to the target
machine:

```
sudo mkdir -p /opt/emspcli
sudo cp -r publish/emspcli/. /opt/emspcli/
sudo chmod +x /opt/emspcli/cloud.charging.open.EMSP
```


## 2. Bring your SSH key

At its first start, the EMSP creates the account `root` - an account of the
EMSP, not of the machine. Give it your public key:

```
sudo mkdir -p /etc/emspcli
sudo cp ~/.ssh/id_ed25519.pub /etc/emspcli/you.pub
```

The password of `root` is made up all the same. It is written to
`/var/lib/emspcli/first-start.txt` (0600), never into the journal. Without a
key, a private key made up for `root` is written there as well.


## 3. Write the unit

`--systemd-unit` writes the unit to stdout instead of starting the EMSP.
Every other switch on the same command line ends up on its `ExecStart=`
line:

```
/opt/emspcli/cloud.charging.open.EMSP --systemd-unit --any --authorize-ssh-key root=/etc/emspcli/you.pub \
  | sudo tee /etc/systemd/system/emspcli.service
```

`--any` serves the web interface and SSH on every address of the machine,
not only on 127.0.0.1: the CPOs and the drivers reach the EMSP from
elsewhere. `--port`, `--ssh-port`, `--https` and the rest of
`cloud.charging.open.EMSP --help` work here as well. Paths on this command line are paths on
the target machine; they are not looked at when the unit is written.

Look at the unit before you go on. The comments at its top say where things
go, and which capability it grants and why. To turn the watchdog on,
uncomment `WatchdogSec=30s`.


## 4. Let systemd hold the ports (optional)

With a socket unit, systemd binds the ports and hands them to the EMSP when
it starts it. They are bound before the EMSP runs and stay bound while it
restarts, so a CPO or a browser connecting in the meantime waits instead of
being refused. A port below 1024 then needs no capability.
`--systemd-socket` writes the unit. Give it the same switches as in step 3:

```
/opt/emspcli/cloud.charging.open.EMSP --systemd-socket --any \
  | sudo tee /etc/systemd/system/emspcli.socket
```

It holds the web interface and SSH, on 127.0.0.1, or on every address with
`--any`. The EMSP takes each socket by its port, and the journal says so:
`The web interface accepts on the socket systemd handed over: [::]:2355`.

**The WebSocket port of OCPI.** Add `--ocpi-socket` once the
`webSocketServer` section of `configuration.json` switches the WebSocket
server on (step 6):

```
/opt/emspcli/cloud.charging.open.EMSP --systemd-socket --any --ocpi-socket \
  | sudo tee /etc/systemd/system/emspcli.socket
```

It adds `ListenStream=2359`, on every address with and without `--any`, as
the WebSocket server listens on every address where the file names none.
Without the server switched on, nobody takes that socket. The journal then
warns at every start (`systemd handed over the socket [::]:2359 ... and no
listener of this EMSP is on port 2359`), and a client connecting to 2359
waits without an answer. A port the file names instead of 2359 needs a
`ListenStream=` line of its own.

Without the socket unit the EMSP binds its ports itself, and nothing
changes.


## 5. Start it

With the socket unit:

```
sudo systemctl daemon-reload
sudo systemctl enable --now emspcli.socket emspcli.service
```

Without it:

```
sudo systemctl daemon-reload
sudo systemctl enable --now emspcli.service
```

Then check that it runs:

```
systemctl status emspcli
journalctl -u emspcli -f
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:2355/
```

Read the password of the first start once, then delete the file:

```
sudo cat /var/lib/emspcli/first-start.txt
sudo rm /var/lib/emspcli/first-start.txt
```

Then sign in with your key. The EMSP answers with its prompt `EMSP>`, and
`help` lists what can be typed there:

```
ssh -p 22355 root@127.0.0.1
```

The web interface is at `http://<server>:2355/`. It warns in the journal
that it is served over plain HTTP on every address: put `--https` on the
command line of step 3, or a reverse proxy in front of it.


## 6. Let the CPOs connect over a WebSocket (optional)

The WebSocket server of OCPI is off until `configuration.json` switches it
on. Either switch it on in the web interface, on the page of the CPOs that
connect, or write the section into the file. The file belongs to the user
systemd made for the service, so a file written by root must be handed to
it:

```
sudo systemctl stop emspcli.socket emspcli.service
echo '{ "webSocketServer": { "enabled": true, "clientAuthentication": [ "httpAuthWithoutTLS" ] } }' \
  | sudo tee /var/lib/emspcli/configuration.json
sudo chown --reference=/var/lib/emspcli/ssh /var/lib/emspcli/configuration.json
sudo chmod 600 /var/lib/emspcli/configuration.json
sudo systemctl start emspcli.socket emspcli.service
```

Where the file exists already, add the section beside what it holds. The
journal then says `The WebSocket server of OCPI will listen on
0.0.0.0:2359`, and, with the socket unit of step 4 written with
`--ocpi-socket`, that it accepts on the socket systemd handed over. Each CPO
still needs a login of its own: the journal says `No CPO has a login here`
until one is made.


## 7. Open the ports

Open in the machine's firewall what is needed, for example with ufw:

```
sudo ufw allow 2355/tcp
sudo ufw allow 2359/tcp
sudo ufw allow from 192.0.2.0/24 to any port 22355 proto tcp
```


## Reloading

```
sudo systemctl reload emspcli
```

reads again, without a restart and in the same process: the certificate
store - a renewed TLS certificate is served from then on -, the connections
of the CPOs, the chains it accepts for their client certificates, and its
log file, which is reopened by its name for logrotate. The journal says
`Reloading: the log file, the certificates, the connections and the accepted
chains of this EMSP.` and then `Reloaded.` The configuration file is not
read again, because its ports may be held by sockets: a change there takes
`sudo systemctl restart emspcli`.


## Updating

```
sudo systemctl stop emspcli.socket emspcli.service
sudo rm -rf /opt/emspcli
sudo mkdir -p /opt/emspcli
sudo cp -r publish/emspcli/. /opt/emspcli/
sudo chmod +x /opt/emspcli/cloud.charging.open.EMSP
sudo systemctl start emspcli.socket emspcli.service
```

Stop the socket unit along with the service: while it holds the ports, the
first connection starts the service again - with half a program, in the
middle of the copy. What the EMSP keeps in `/var/lib/emspcli` stays, the SSH
host key among it, so SSH clients still recognise it.

Write the units again, as in steps 3 and 4, if the switches changed or a
newer version writes them differently. Then run
`sudo systemctl daemon-reload`.


## Backing it up

Everything worth keeping is in `/var/lib/emspcli`, private keys among it.
Keep the backup as safe as the server:

```
sudo systemctl stop emspcli.socket emspcli.service
sudo tar -C /var/lib/private -czf emspcli-state.tar.gz emspcli
sudo systemctl start emspcli.socket emspcli.service
```


## Removing it

```
sudo systemctl disable --now emspcli.socket emspcli.service
sudo rm -f /etc/systemd/system/emspcli.service /etc/systemd/system/emspcli.socket
sudo systemctl daemon-reload
sudo rm -rf /opt/emspcli /etc/emspcli
```

The data stays in `/var/lib/private/emspcli` and `/var/log/private/emspcli`
until you delete them yourself - with them the accounts, the MO root and
every contract issued below it.


## When it does not start

* `systemctl status emspcli` and `journalctl -u emspcli -e` say why.
* A configuration or a command line the EMSP refuses ends it with exit code
  1 or 2, and so does a port somebody else holds. The unit does not restart
  those: starting again changes nothing, so it stays failed until that is
  fixed. Then `sudo systemctl reset-failed emspcli` and start it again.
* A crash is restarted after five seconds.
* With the socket unit, a warning about a socket no listener takes is a
  `ListenStream=` of a port the EMSP does not listen on. Most often that is
  2359 with the WebSocket server switched off: switch it on (step 6), or
  write the socket unit again without `--ocpi-socket`.


## Under the hood

The EMSP does not use libsystemd. The code is in WWCP_Node, so every kind of
node has it, and is explained in WWCP_Node's
[Running under systemd](../libs/WWCP_Node/README.md#running-under-systemd):

* [SystemdEnvironment](../libs/WWCP_Node/WWCP_Node/Systemd/SystemdEnvironment.cs)
  reads what systemd tells the process: `INVOCATION_ID`, `NOTIFY_SOCKET`,
  `WATCHDOG_USEC`, `JOURNAL_STREAM`, `STATE_DIRECTORY`, `LISTEN_FDS`.
* [SystemdNotifier](../libs/WWCP_Node/WWCP_Node/Systemd/SystemdNotifier.cs)
  sends `READY=1`, `STOPPING=1` and `WATCHDOG=1` (sd_notify).
* [SystemdSockets](../libs/WWCP_Node/WWCP_Node/Systemd/SystemdSockets.cs)
  takes over the sockets of a `.socket` unit (sd_listen_fds). The web
  interface, SSH and the WebSocket server of OCPI - the node's message
  server - each take their own by their port. The EMSP opens no listener of
  its own.
* [SystemdUnit](../libs/WWCP_Node/WWCP_Node/Systemd/SystemdUnit.cs) writes the
  units for `--systemd-unit` and `--systemd-socket`. The EMSP adds the line of
  `--ocpi-socket` with `MoreListens` (`EMSP.SystemdListensOf`). It needs no
  port below 1024 and nothing of the machine beyond what every node gets, so
  it passes no `MorePorts` and no `ServiceNeeds`.
