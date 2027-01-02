# Settings

Two files at the root of the repository, both optional in content:

- `cantor.toml`: shared settings, committed. It also marks the root.
- `cantor.user.toml`: settings of one user or machine, not committed.

Later wins: `cantor.toml`, `cantor.user.toml`, command line. The format is a small subset of TOML: every value is a double-quoted string.

```toml
# cantor.toml
version = "0.1.0"

[env]
BUILD_MODE = "release"
```

```toml
# cantor.user.toml
jobs = "4"
store = "/Users/me/cantor-store"
```

| Key | Meaning |
| --- | --- |
| `version` | the cantor version the repository needs ([installation](installation.md)) |
| `platform` | default target platform |
| `cache`, `local-cache`, `remote-cache` | `"rw"`, `"ro"` or `"off"`, as the options of the same name |
| `jobs` | as `-j` |
| `forbid` | dependencies on the host that no target or test may declare: any of `"host-commands host-shell network"`, separated by spaces. `cantor.toml` only ([query host](commands.md#query)) |
| `sandbox` | `"optional"`: run commands also on a machine without a sandbox, which then see undeclared files; such results are cached apart. `cantor.user.toml` only ([installation](installation.md)) |
| `store` | absolute path of the local store. Default: a directory per repository under `~/.cache/cantor/store/`. `CANTOR_STORE` wins |
| `remote-store` | `"http(s)://host[:port]/bucket"` or `"off"`. `CANTOR_REMOTE_STORE` wins ([remote](remote.md)) |
| `remote-control-store` | the same form: a second bucket for results, which workers need not write. `CANTOR_REMOTE_CONTROL_STORE` wins ([remote](remote.md)) |
| `broker` | `"host:port"`, `"ws://…"`, `"wss://…"` or `"local"` |
| `max-in-flight` | as `--max-in-flight` |
| `worker-wait` | as `--worker-wait` |
| `linux-base-image`, `linux-worker-image` | the images of Linux workers in containers, by digest. `CANTOR_LINUX_BASE_IMAGE` and `CANTOR_LINUX_WORKER_IMAGE` win ([platforms](commands.md#platforms)) |

Tables:

- `[env]`: configuration settings, passed to `targets` of every `BUILD.u` (`cantor.Configuration.setting`). They are not the environment of your shell, and commands see only what a rule gives them.
- `[base-environments]`: platform = base environment of the workers of an external broker ([remote](remote.md#external-broker)).
- `[libs]`: rule libraries, either a pin of a Unison Share release or a [directory of the repository](build-files.md#sharing-functions-between-buildu-files) ([design](../design/build-sources/rule-libraries.md)). Set in `cantor.toml`; `cantor.user.toml` cannot change them.
- `[closure]`: written by `cantor pin`, in `cantor.toml` only.

Do not put credentials in these files: they are read from the environment only.
