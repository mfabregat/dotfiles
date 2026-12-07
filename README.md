# Archive

Snapshot of the configuration branches that existed before the repo was
consolidated around Debian on the `main` branch.

| Directory | Original ref |
|---|---|
| `main/` | old `main` / `origin/main` |
| `fedora/` | `origin/fedora` |
| `arch/` | `origin/arch` |
| `port/` | local `port` before the Debian consolidation commit |
| `port-origin/` | `origin/port` |

These directories are plain snapshots, not active stow packages. To reuse a
file, copy it into the new tree or inspect it with `git show archive:<path>`.
The original commit histories are not reachable from this branch.
