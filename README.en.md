# vmssh

[![CI](https://github.com/StevenSGS/vmssh/actions/workflows/ci.yml/badge.svg)](https://github.com/StevenSGS/vmssh/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/shell-bash-1f425f.svg)](bin/vmssh)

[Español](README.md) · **English**

One entry point for every local machine: VMs, containers and jails.

`vmssh` discovers the machines already present on the system — vm-curator,
hand started QEMU, libvirt, quickemu, VirtualBox, Docker/Podman/LXC
containers and desktop VMs — decides how each one is reached, and gets in
with one command. There is no list in the code: if the tool is installed,
its machines show up.

```console
$ vmssh status --scan
registered 5 VM(s)

$ vmssh status
ID                     PORT    USER    VM          FWD  SSH      BACKEND
alpine-test            -       steven  stopped     no   no-vm    curator
debian-lab             22201   steven  running     yes  ok       curator
debian-lab-2           -       steven  stopped     no   no-vm    libvirt
ubuntu-dev             22202   steven  running     yes  ok       libvirt
windows-11             -       steven  stopped     no   no-vm    libvirt
```

![Status, port allocation and detail](docs/screenshots/01-status.png)

## Why it exists

Having VMs spread across four or five hypervisors is normal after a while on
Linux. What is not normal is having to remember which is which every time:

```sh
# before
virsh -c qemu:///session start dev
VBoxManage startvm "dev" --type headless
qemu-system-x86_64 -qmp unix:/tmp/qemu.sock ...
ssh -p 22204 user@127.0.0.1
```

`vmssh` turns that into:

```sh
vmssh connect dev
```

The decisions that were missing:

| Decision | Behaviour |
|---|---|
| Where does it listen? | `127.0.0.1`. Never `0.0.0.0` |
| Which key? | One per VM, generated, mode `600` |
| Two hypervisors with a VM called "dev"? | The second becomes `dev-2` |
| Port already taken? | Another one is picked in the configured range |
| VM disappeared? | `prune` reports it; it never deletes silently |
| No ssh at all (a container)? | `exec` runs inside, with no alias or port |

## Install

Needs only `bash` and `ssh`. Each backend needs its own tool (`virsh`,
`VBoxManage`, `quickemu`…), detected at runtime.

```sh
git clone https://github.com/StevenSGS/vmssh.git
cd vmssh
./install.sh
```

Installs to `~/.local/bin/vmssh` and `~/.local/lib/vmssh/`. Supports `--prefix`
and `--uninstall`.

## Usage

```sh
vmssh backends                 # which hypervisors exist here
vmssh status --scan            # discover and register VMs
vmssh status                   # table
vmssh status debian-lab        # one VM in detail
vmssh status --json            # for another program to consume

vmssh ensure debian-lab        # create the port and alias, do not log in
vmssh ensure debian-lab --dry-run
vmssh connect debian-lab       # start if needed and log in
vmssh connect app --yes 'ps aux'     # in a container: non-interactive exec
vmssh sudo debian-lab 'apt update'   # sudo with the dialog on the host
vmssh provision debian-lab     # install the key and askpass helper in the guest

vmssh prune                    # VMs that no longer exist (dry run)
vmssh prune --apply
vmssh remove debian-lab
vmssh uninstall
```

![Backends, dry run, SSH block and prune](docs/screenshots/02-backends.png)

All three access modes in one table. A container gets no port and no
`~/.ssh/config` block:

![forward, direct and exec in the same listing](docs/screenshots/04-access-modes.png)

And against a real engine, not a stub:

![real docker: exec state and propagated exit code](docs/screenshots/05-containers.png)

## Access modes

Not every target is a reachable sshd. `vmssh` knows three ways in, and each
backend declares its own:

| Mode | How it gets in | Port | `~/.ssh/config` block | Alias |
|---|---|---|---|---|
| `forward` | ssh to a loopback port the hypervisor forwards to guest 22 | allocated from `22200-22299` | yes, `HostName 127.0.0.1` | `ssh vm-<id>` |
| `direct` | ssh straight to the address the guest already has | the guest's own (22 or otherwise) | yes, with that address | `ssh vm-<id>` |
| `exec` | `exec` inside the container or jail, no sshd | not applicable | none written | `vmssh connect <id>` |

A backend with no `be_<name>_access` is treated as `forward`, which is what
every backend did before modes existed.

In `exec`, `ensure` has nothing to prepare and says so; `connect` executes
inside, and anything after the id is passed as the command:

```sh
vmssh connect app sh -c 'uname -a'
```

`sudo` uses the same channel, so it inherits the container's tty:

```sh
vmssh sudo app 'apk add curl'
```

`status` shows the mode in the `SSH` column (`exec`) and leaves the port and
forward columns as `-`, because they do not exist. `vmssh backends` prints each
backend's mode whether or not it is installed.

## Backends

| Backend | Tool | Mode | Tested in CI |
|---|---|---|---|
| `curator` | vm-curator | forward | no |
| `manual` | `qemu-system-*` with QMP | forward | no |
| `libvirt` | `virsh` | forward | no |
| `quickemu` | `quickemu` | forward | no |
| `vbox` | `VBoxManage` | forward | no |
| `docker` | `docker` | exec | yes, real container |
| `podman` | `podman` | exec | yes, real container |
| `lxc` | `lxc` | exec | no |
| `lxd` | `lxc` + LXD daemon | exec | no |
| `jails` | `jls` (FreeBSD) | exec | no |
| `vmware` | `vmrun` | direct | no |
| `hyperv` | PowerShell | direct | no |
| `parallels` | `prlctl` | direct | no |
| `utm` | `utmctl` | direct | no |
| `bhyve` | `vm` (vm-bhyve) | direct | no |

"Tested in CI" means the suite really drives it on this machine or in the CI
container. The rest is covered by a stub that honours the contract: the core is
tested, the hypervisor's CLI is not.

## Adding a hypervisor

A backend is **one file** in `lib/backends/`. The core does not know what QEMU or
VirtualBox are: it calls the same functions on all of them.

```sh
# lib/backends/my-hypervisor.sh
be_my_label()     { printf 'My hypervisor\n'; }
be_my_available() { command -v myctl >/dev/null 2>&1; }
be_my_list()      { myctl list | awk '{print $1"\t"$2"\t"$3}'; }
be_my_running()   { myctl state "$1" | grep -q running; }
be_my_dir()       { myctl path "$1"; }
be_my_ensure_forward() { myctl forward "$1" "$2"; }
be_my_start()     { myctl start "$1"; }
```

The full contract is in [`lib/backends/contract.sh`](lib/backends/contract.sh).
Bundled backends: `curator`, `manual`, `libvirt`, `quickemu`, `vbox`, `docker`,
`podman`, `lxc`, `lxd`, `jails`, `vmware`, `hyperv`, `parallels`, `utm`, `bhyve`.

For another access mode, replace `ensure_forward` with what applies:

```sh
# direct: the guest already has an address
be_my_access()   { printf 'direct\n'; }
be_my_endpoint() { printf '%s\t22\n' "$(mictl ip "$1")"; }

# exec: there is no ssh
be_my_access() { printf 'exec\n'; }
be_my_exec()   { mictl exec "$1" "${@:2}"; }
```

## State on disk

```
~/.local/state/vmssh/
├── registry.tsv      id, backend, port, user, key, native name, access mode
├── known_hosts       VMs only
├── backups/          copy of ~/.ssh/config before every change
└── .lock             one vmssh at a time
```

`~/.ssh/config` gets one block per VM. In `forward` the target is a loopback
port; in `direct`, the guest's real address; in `exec` nothing is written:

```
Host vm-debian-lab
  HostName 127.0.0.1
  Port 22201
  User steven
  IdentityFile ~/.ssh/id_ed25519_vm_debian-lab
  IdentitiesOnly yes
  StrictHostKeyChecking no
  UserKnownHostsFile ~/.local/state/vmssh/known_hosts
```

## Tests

```sh
bats tests/
```

![Suite: 22 tests, 0 failures](docs/screenshots/03-tests.png)

The tests need no hypervisor: every backend is replaced by a stub that honours
the same contract. They cover the registry, id collisions, idempotent rewriting
of `~/.ssh/config`, port allocation, `prune` and all three access modes.
`tests/containers.bats` is the exception: it starts a real `alpine` with Docker
or Podman, checks it shows up in `status --scan` and that `connect` execs without
hanging, and skips entirely when no engine is present.

## Compatibility

Needs only `bash` and `ssh`.

| Platform | Status |
|---|---|
| Linux | Yes |
| macOS | Yes, depending on the hypervisor available |
| FreeBSD | Yes, with the `jails` and `bhyve` backends |
| Termux | Yes, with `ssh` |
| Windows | Yes, with WSL or Hyper-V through PowerShell |

Each backend requires its tool: `virsh`, `VBoxManage`, `quickemu`, `socat` for the
ones that speak QMP, `docker`, `podman`, `lxc`, `jls`, `vmrun`, `prlctl`,
`utmctl`, `vm` or PowerShell.

## License

MIT — see [LICENSE](LICENSE).
