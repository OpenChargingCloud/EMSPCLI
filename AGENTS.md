# AGENTS.md — EMSPCLI

Guidelines for AI coding agents working in this repository. What the software
does is in [README.md](README.md), what an EMSP is and can be told in
[libs/EMSP/README.md](libs/EMSP/README.md). This file holds what is easy to get
wrong.

## 1. What this repository is

The command line of an **E-Mobility Service Provider** (EMSP): the drivers'
side of OCPI roaming. It is deliberately thin: `EMSPCLI/Program.cs`, the CI,
the deployment docs - and the exact combination of libraries it is built from,
pinned as submodules in `libs/`.

| Looking for | Look in |
|---|---|
| Switches, banner, start | `EMSPCLI/Program.cs` |
| The EMSP, one topic per file: OCPI, contracts, drivers, tickets | `libs/EMSP/EMSP/EMSP.*.cs` |
| Its JSON API, its roles | `libs/EMSP/EMSP/HTTPAPI/`, `libs/EMSP/EMSP/EMSPAccess.cs` |
| Its web interface (TypeScript, SCSS, lit-html, webpack) | `libs/EMSP/EMSP/Frontend/` |
| Its tests | `libs/EMSP/EMSPTests/` |
| What every node shares: configuration, log, accounts, certificate store, DNS, NTS, SSH, shared web pages (`@node/...`), test kit | `libs/WWCP_Node` |
| OCPI 2.1.1, 2.2.1, 2.3.0 | `libs/WWCP_OCPI` |
| The format of charging tickets, shared with stations and apps | `libs/WWCP_Core/WWCP_CoreData/ChargingTickets` |
| HTTP, WebSocket, TLS, DNS, SSH | `libs/Hermod` |
| Network Time Security | `libs/Norn` |
| Signatures in CBOR, CBOR, digital calibration certificates, one-time passwords | `libs/COSE.NET`, `MetrologicalCBOR.NET`, `DCC.NET`, `TOTP.NET` |

**Fix a defect where it is, not here.** A workaround in `EMSPCLI/` for
something a library does wrong is the wrong change. Commit and push in the
library first, then advance its pin here. A submodule with an `AGENTS.md` of
its own is governed by that one.

Of `libs/WWCP_POI` only POI2 and POI3 belong in `EMSPCLI.slnx`. Do not add the
old implementation back.

## 2. Build

.NET 11 SDK and Node.js 22.12 or newer (the CI uses 24); on Windows with
`core.longpaths` on.

```sh
git submodule update --init --recursive
npm install --global typescript@6 sass@1
bash scripts/compile-ocpi-css.sh
dotnet build EMSPCLI.slnx --configuration Release
```

- The web interfaces of `libs/WWCP_OCPI` run `tsc` from the `PATH` and embed CSS
  that is not in its repository: without the second and third line a fresh
  checkout does not build. On a machine that has both, the build is green even
  when a workflow forgot them. Look at the CI after pushing.
- The build runs `npm ci` and webpack when their inputs changed, and embeds the
  web interface into the assembly. `-p:SkipFrontendBuild=true` skips that and
  reuses `dist/`.
- `Directory.Build.props` stamps every assembly with its commit, and with
  `-dirty` when `git status` reports anything at all, **untracked files
  included**. Put scratch files and logs outside the working tree.
- The nightly job `submodules-at-their-tips` is green even when its build
  failed. Read its summary.

## 3. Tests

The gate is `.github/workflows/ci.yml`, on Windows and in a Debian 13
container. Run the same steps after a Release build:

```sh
dotnet test libs/WWCP_Node/WWCP_Node_Tests/WWCP_Node_Tests.csproj --configuration Release --no-build
dotnet test libs/EMSP/EMSPTests/EMSPTests.csproj --configuration Release --no-build
npm --prefix libs/EMSP/EMSP/Frontend run typecheck
npm --prefix libs/EMSP/EMSP/Frontend run typecheck:test
npm --prefix libs/EMSP/EMSP/Frontend test
bash scripts/smoke-test.sh    # Linux; scripts/smoke-test.ps1 on Windows
```

- **`--no-build` tests the last build that succeeded.** Check the build's
  result first.
- **A fix comes with a test that is red without it.**
- **No test talks to the network.** Build EMSPs with `TestEMSPs`, whose time
  client is off, and derive a fixture from `AEMSPTests`.
- Never write a port down. An EMSP started by hand in a test goes through
  `TestPorts.StartedOnFreshPorts`, which makes it anew when a port was taken:
  suites run side by side.
- Read JSON holding timestamps with `DateParseHandling.None`, and parse them
  with `CultureInfo.InvariantCulture`. Otherwise a test passes in English and
  fails in German.
- What every kind of node answers alike is tested by WWCP_Node's test kit, which
  `EMSPConformance` runs. Do not test it again in `EMSPTests`.
- The shared pages have tests of their own in `libs/WWCP_Node/Frontend`; the
  EMSP's `npm test` does not run them. After a change there, run both.
- A new page with a form goes into `withForms` in `src/pages/pages.test.ts`.
- When pins move, run every suite of the solution. Hermod's is long and runs in
  its own repository and in `nightly.yml`: leave it out unless Hermod itself is
  what you changed, and say so. `WWCP_OCPI_Tests` and `WWCP_OCPIv3.0_Tests` are
  not in the solution: run them by path when WWCP_OCPI moves.
- Report what was run and on which platform. A suite that was not run was not
  green.

## 4. Submodule pins

A pin is a statement that this combination was tested.

- Pin only commits that are on the library's `master` and pushed to all of its
  remotes; anything else breaks every clone and the CI with "not our ref".
- Commit exactly the commits that were built and tested. If a library's
  `master` moves meanwhile, the tested commit is still the one to pin.
- Fetch right before committing. If `origin/master` moved a pin since the tests
  ran, stop and test again: committing would silently take that pin back.
- Move a submodule forward only by fast-forward, and stage each `libs/<name>`
  by name.
- A new library needs an entry in `.gitmodules` **and** its projects in
  `EMSPCLI.slnx`.
- MetrologicalCBOR.NET is built once: `Directory.Build.props` points COSE.NET at
  `libs/MetrologicalCBOR.NET`, not at the copy it carries as a submodule of its
  own. Two copies would be two assemblies of one name.

## 5. Security

- **Never commit runtime state or credentials.** Run from a checkout, an EMSP
  writes its accounts, `pki/` with the MO root and the ticket issuer, `ocpi/`,
  `cards/`, `drivers/`, `connections/`, `certificates/`, `ssh/`, logs and
  `configuration.json` beside the solution. `.gitignore` lists them, with
  reasons; whatever new file an EMSP writes belongs there too.
- **Do not delete `pki/` to "start clean".** A new MO root or ticket issuer
  makes every contract and ticket of that installation worthless.
- **The first start prints the password of `root`, and possibly an SSH private
  key, once.** Do not copy that console output into an answer, an issue, a
  commit or a CI log.
- Files holding secrets are readable by their owner alone: use WWCP_Node's
  `OwnerOnly`.
- A driver who asks for another driver's card, key or ticket gets the same 404
  as for one that does not exist. Keep it that way in new routes.
- A new route says which permission it needs (`TryAuthorize`, `EMSPAccess`),
  and comes with a test of who is refused.
- The schemas of ISO 15118 are ISO's. Never commit or publish them; nothing in
  this solution needs them.

## 6. Dependencies

- The frontends stay on **TypeScript 6.x** until the maintainer decides
  otherwise: ts-loader 9 does not build with TypeScript 7.
- `@types/node` follows the Node.js version the CI uses, not the newest.
- Run `npm audit` after updating packages. A vulnerable transitive package is
  fixed by an `overrides` entry in `package.json`, as `css-what` is.

## 7. Style

- C#: block-scoped namespaces, `#region` per member, BCL type names (`String`,
  `Boolean`, `UInt32`), aligned declarations, nullable reference types, the
  AGPL header at the top of every file. Match the file you are in.
- Comments say why, not what. Messages are whole sentences.
- Code, comments, documentation, log and commit messages are in **English**.
  Talk to the maintainer in **German** unless asked otherwise.
- `*.sh` and `.gitmodules` keep LF line endings.
- A change of behaviour changes the `README.md` it belongs to, or `docs/`, with
  it. The charging tickets follow the paper
  [Charging Tickets](https://github.com/OpenChargingTechnology/Whitepapers/tree/master/ChargingTickets):
  where code and paper part, say so.

## 8. Git

- Commit and push only when the maintainer asks for it. An approval covers that
  one change.
- Sign commits, name the paths explicitly, and never use `git add -A`,
  `--no-verify` or `--no-gpg-sign`.
- The subject says what changed; for a pin, `Advance <library>: <what it
  brings>`. The body is wrapped at 72 columns and says what was tested.
- This repository and every library have three remotes. Push to all of them, in
  this order, and check each one's result: `origin` (GitHub), `git1`
  (`git1.graphdefined.com:5001`), `git2` (`git2.graphdefined.com:5002`).
- `libs/Hermod` takes changes as GitHub pull requests, not as pushes to
  `master`.
- Other people and agents may be working in the same checkout or in a library.
  Do not discard, stash or commit changes that are not yours.
