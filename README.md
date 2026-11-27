# vmssh

[![CI](https://github.com/StevenSGS/vmssh/actions/workflows/ci.yml/badge.svg)](https://github.com/StevenSGS/vmssh/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/shell-bash-1f425f.svg)](bin/vmssh)

**Español** · [English](README.en.md)

Un solo punto de entrada para todas las máquinas locales: VMs, contenedores y jails.

`vmssh` descubre las máquinas ya presentes en el sistema —vm-curator, QEMU a mano, libvirt, quickemu, VirtualBox, contenedores Docker/Podman/LXC y VMs de escritorio—, decide el modo de acceso de cada una y permite entrar con un solo comando. No hay una lista en el código: si la herramienta está instalada, sus máquinas aparecen.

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

![Estado, asignación de puertos y detalle](docs/screenshots/01-status.png)

## Por qué existe

Las VMs repartidas entre cuatro o cinco hipervisores son lo habitual en un equipo con Linux. Lo que no es habitual es tener que recordar cuál es cuál en cada sesión:

```sh
# antes
virsh -c qemu:///session start dev
VBoxManage startvm "dev" --type headless
qemu-system-x86_64 -qmp unix:/tmp/qemu.sock ...
ssh -p 22204 usuario@127.0.0.1
```

`vmssh` reduce eso a:

```sh
vmssh connect dev
```

Las decisiones que el entorno deja abiertas:

| Decisión | Comportamiento |
|---|---|
| ¿Dónde escucha? | `127.0.0.1`. Nunca en `0.0.0.0` |
| ¿Qué llave? | Una por VM, generada sola, `600` |
| ¿Y si dos hipervisores tienen una VM "dev"? | La segunda pasa a `dev-2`, sin sobrescribir |
| ¿Y si el puerto está ocupado? | Se busca otro en el rango configurado |
| ¿Y si la VM desapareció? | `prune` lo reporta; nunca borra en silencio |
| ¿Y si no tiene ssh (un contenedor)? | Se entra por `exec`, sin alias ni puerto |

## Instalación

Solo requiere `bash` y `ssh`. Cada backend requiere su herramienta (`virsh`, `VBoxManage`, `quickemu`…), detectada en tiempo de ejecución.

```sh
git clone https://github.com/StevenSGS/vmssh.git
cd vmssh
./install.sh
```

Instala en `~/.local/bin/vmssh` y `~/.local/lib/vmssh/`. Con `--prefix` y `--uninstall`.

## Uso

```sh
vmssh backends                 # qué hipervisores hay en esta máquina
vmssh status --scan            # descubrir y registrar VMs
vmssh status                   # tabla
vmssh status debian-lab        # detalle de una
vmssh status --json            # para consumir desde otro programa

vmssh ensure debian-lab        # crear puerto y alias, sin entrar
vmssh ensure debian-lab --dry-run
vmssh connect debian-lab       # arrancar si hace falta y entrar
vmssh connect app --yes 'ps aux'     # en un contenedor: exec no interactivo
vmssh sudo debian-lab 'apt update'   # sudo con diálogo en el host
vmssh provision debian-lab     # instalar la llave y el askpass en la invitada

vmssh prune                    # VMs que ya no existen (dry-run)
vmssh prune --apply
vmssh remove debian-lab
vmssh uninstall
```

![Backends, dry-run, bloque SSH y prune](docs/screenshots/02-backends.png)

Los tres modos de acceso conviven en la misma tabla. Un contenedor no lleva puerto ni bloque en `~/.ssh/config`:

![forward, direct y exec en el mismo listado](docs/screenshots/04-access-modes.png)

Y con un motor real, no un stub:

![docker real: estado exec y código de salida propagado](docs/screenshots/05-containers.png)

## Modos de acceso

No todo destino es un sshd accesible. `vmssh` reconoce tres formas de entrar, y cada backend declara la suya:

| Modo | Cómo se entra | Puerto | Bloque en `~/.ssh/config` | Alias |
|---|---|---|---|---|
| `forward` | ssh a un puerto de loopback que el hipervisor reenvía al 22 de la invitada | asignado en `22200-22299` | sí, `HostName 127.0.0.1` | `ssh vm-<id>` |
| `direct` | ssh directo a la IP que la invitada ya tiene | el de la invitada (22 o el suyo) | sí, con esa IP | `ssh vm-<id>` |
| `exec` | `exec` dentro del contenedor o jail, sin sshd | no aplica | no se escribe | `vmssh connect <id>` |

Un backend sin `be_<name>_access` se trata como `forward`, que es lo que hacían todos antes de que existieran los modos.

En `exec` el `ensure` no tiene nada que preparar y lo dice; `connect` ejecuta dentro, y lo que venga después del id se pasa como comando:

```sh
vmssh connect app sh -c 'uname -a'
```

Con `sudo` el canal es el mismo, así que hereda el tty del contenedor:

```sh
vmssh sudo app 'apk add curl'
```

`status` muestra el modo en la columna `SSH` (`exec`) y deja el puerto y el forward en `-`, porque no existen. `vmssh backends` enseña el modo de cada backend aunque no esté instalado.

## Backends

| Backend | Herramienta | Modo | Probado en CI |
|---|---|---|---|
| `curator` | vm-curator | forward | no |
| `manual` | `qemu-system-*` con QMP | forward | no |
| `libvirt` | `virsh` | forward | no |
| `quickemu` | `quickemu` | forward | no |
| `vbox` | `VBoxManage` | forward | no |
| `docker` | `docker` | exec | sí, contenedor real |
| `podman` | `podman` | exec | sí, contenedor real |
| `lxc` | `lxc` | exec | no |
| `lxd` | `lxc` + daemon LXD | exec | no |
| `jails` | `jls` (FreeBSD) | exec | no |
| `vmware` | `vmrun` | direct | no |
| `hyperv` | PowerShell | direct | no |
| `parallels` | `prlctl` | direct | no |
| `utm` | `utmctl` | direct | no |
| `bhyve` | `vm` (vm-bhyve) | direct | no |

«Probado en CI» significa que la suite lo ejerce de verdad en esta máquina o en el contenedor de CI. El resto se cubre con un stub que respeta el contrato: el núcleo está probado, la CLI del hipervisor no.

## Cómo se añade un hipervisor

Un backend es **un fichero** en `lib/backends/`. El núcleo no sabe qué es QEMU ni VirtualBox: llama a las mismas funciones en todos.

```sh
# lib/backends/mi-hipervisor.sh
be_mi_label()     { printf 'Mi hipervisor\n'; }
be_mi_available() { command -v mictl >/dev/null 2>&1; }
be_mi_list()      { mictl list | awk '{print $1"\t"$2"\t"$3}'; }
be_mi_running()   { mictl state "$1" | grep -q running; }
be_mi_dir()       { mictl path "$1"; }
be_mi_ensure_forward() { mictl forward "$1" "$2"; }
be_mi_start()     { mictl start "$1"; }
```

Para otro modo de acceso se sustituye `ensure_forward` por lo que corresponda:

```sh
# direct: la invitada ya tiene dirección
be_mi_access()   { printf 'direct\n'; }
be_mi_endpoint() { printf '%s\t22\n' "$(mictl ip "$1")"; }

# exec: no hay ssh
be_mi_access() { printf 'exec\n'; }
be_mi_exec()   { mictl exec "$1" "${@:2}"; }
```

El contrato completo está en [`lib/backends/contract.sh`](lib/backends/contract.sh). Backends incluidos: `curator`, `manual`, `libvirt`, `quickemu`, `vbox`, `docker`, `podman`, `lxc`, `lxd`, `jails`, `vmware`, `hyperv`, `parallels`, `utm`, `bhyve`.

## Estado en disco

```
~/.local/state/vmssh/
├── registry.tsv      id, backend, puerto, usuario, llave, nombre nativo, modo de acceso
├── known_hosts       solo de las VMs
├── backups/          copia de ~/.ssh/config antes de cada cambio
└── .lock             un solo vmssh a la vez
```

`~/.ssh/config` recibe un bloque por VM. En `forward` el destino es un puerto de loopback; en `direct`, la dirección real de la invitada; en `exec` no se escribe nada:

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

![Suite: 22 tests, 0 fallos](docs/screenshots/03-tests.png)

Los tests no necesitan ningún hipervisor: cada backend se sustituye por un stub con el mismo contrato. Se cubren registro, colisiones de id, reescritura idempotente de `~/.ssh/config`, asignación de puertos, `prune` y los tres modos de acceso. `tests/containers.bats` es la excepción: arranca un `alpine` real con Docker o Podman, comprueba que aparece en `status --scan` y que `connect` ejecuta sin colgarse, y se salta entero si no hay motor.

## Compatibilidad

Solo necesita `bash` y `ssh`.

| Plataforma | Estado |
|---|---|
| Linux | Sí |
| macOS | Sí, según el hipervisor disponible |
| FreeBSD | Sí, con los backends `jails` y `bhyve` |
| Termux | Sí, con `ssh` |
| Windows | Sí, con WSL o con Hyper-V mediante PowerShell |

Cada backend requiere su herramienta: `virsh`, `VBoxManage`, `quickemu`, `socat` para los que hablan QMP, `docker`, `podman`, `lxc`, `jls`, `vmrun`, `prlctl`, `utmctl`, `vm` o PowerShell.

## Licencia

MIT — ver [LICENSE](LICENSE).
