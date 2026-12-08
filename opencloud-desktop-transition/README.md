# opencloud-desktop-transition

One-off transition package. [OpenCloud Desktop](https://github.com/opencloud-eu/desktop) is now packaged by Arch Linux in [`extra/opencloud-desktop`](https://packages.archlinux.org/extra/x86_64/opencloud-desktop), so this repository no longer ships it.

This package owns no files. It declares `replaces=('opencloud-desktop-bin')` and `depends=('opencloud-desktop')`, so a regular `pacman -Syu` retires `opencloud-desktop-bin` from this repository and installs the official package from `extra` in a single transaction. Nothing else is required.

## Removing it

Once the hand-off has happened, this package can be removed at your convenience:

```bash
pacman -R opencloud-desktop-transition
```

Use a plain `-R`, **not** `-Rns`. `opencloud-desktop` was pulled in as a dependency of this package, so `-Rns` considers it an unneeded dependency and removes the application along with it. After a plain `-R`, `opencloud-desktop` stays installed (flagged as an orphan by `pacman -Qdt`, which is expected — just don't run `pacman -Rns $(pacman -Qdtq)`).

The package can also be left installed indefinitely; it owns no files and costs nothing.
