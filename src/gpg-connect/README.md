# GPG Connect (gpg-connect)

A custom [devcontainer feature](https://github.com/devcontainers/features) that allows the importing of public GPG keys from provided source files on the host machine, and connects the container to the host's GPG agent (Linux and Windows hosts).

This feature does two things:
1) **Imports public GPG keys.** Public GPG keys are exported from the host machine into files that this feature will read upon container creation, then git will be configured to sign with the matching key.
2) **Connects to the host's GPG agent.** On every container start, GPG inside the container is wired up to the agent's *extra socket* on the host which allows for signing to happen inside the devcontainer as if it were signing on the host.

## Support
| Host | Status | Connection |
| --- | --- | --- |
| Linux | Supported | The mounted unix socket is linked into place |
| Windows (Gpg4win + Docker Desktop) | Supported, new | A relay inside the container forwards to the agent over TCP |
| macOS | Not yet supported | Docker Desktop cannot share host unix sockets with containers |

>[!NOTE]
> Windows support is new. While the relay logic is covered by automated tests which stand in for a Windows agent, this feature has not yet been run against a real Gpg4win + Docker Desktop setup. Please report any findings, successes included.

## Usage
1) **Export public keys.** Create export files containing the keys you wish to import. This can be done via either:
    * The provided [export script](export-gpg-keys.sh). On Windows, run it from a POSIX shell such as Git Bash. Ensure you have Gpg4win's `gpg` on your `PATH`.
    * Manual creation of the required './tmp/.gpg-export.gpg' and './tmp/gpg-export.meta' files either in the container workspace itself or in the directory to be mounted as the container's workspace.
2) **Add the feature and at least one mount to the 'devcontainer.json' file** The host's extra socket is mounted at a neutral path inside the container, `/run/gpg-host/S.gpg-agent.extra`. Pick the JSON configuration from below for your OS.

**Windows**
```json
{
    "features": {
        "ghcr.io/lunei-solei-devcontainers/features/gpg-connect:1": { }
    },
    "mounts": [
        "source=${localEnv:APPDATA}/gnupg/S.gpg-agent.extra,target=/run/gpg-host/S.gpg-agent.extra,type=bind"
    ]
}
```

**Linux**
```json
{
    "features": {
        "ghcr.io/lunei-solei-devcontainers/features/gpg-connect:1": { }
    },
    "mounts": [
        "source=${localEnv:XDG_RUNTIME_DIR}/gnupg/S.gpg-agent.extra,target=/run/gpg-host/S.gpg-agent.extra,type=bind"
    ]
}
```

> [!NOTE]
> If your agent's extra socket lives somewhere else, find it by running the following in a terminal on the host and use that path as the 'source':
>```
> gpgconf --list-dir agent-extra-socket
>```

3) **Ensure host agent is running.** On Windows the GPG agent only starts on demand and the socket file does not exist until it has. The export script starts it for you. Otherwise, run this on the host before creating the container:

```
gpgconf --launch gpg-agent
```

## Options

| Option | Default | Description |
| --- | --- | --- |
| `hostSocketPath` | '/run/gpg-host/S.gpg-agent.extra' | Path inside the container where the host's extra socket is mounted. If you change it, change the mount's `target` to match. |
| `hostAddress` | 'host.docker.internal' | Name the container uses to reach the host when relaying over TCP. Podman users should use 'host.containers.internal' instead. |