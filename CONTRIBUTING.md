# Package development guide

## Development environment setup

### Installing [mise](https://mise.jdx.dev/installing-mise.html)

**Bash/ZSH terminal:**

```bash
curl https://mise.run | sh
echo "eval \"\$(${HOME:-/home/$USER}/.local/bin/mise activate $(basename "$SHELL"))\"" >> "${HOME:-/home/$USER}/.$(basename "$SHELL")rc"
```

**Fish terminal:**

```bash
curl https://mise.run | sh
echo "${HOME:-/home/$USER}/.local/bin/mise activate fish | source" >> "${HOME:-/home/$USER}/.config/fish/config.fish"
```

### Installing project dependencies

> On first use, run `mise trust` before running `mise install`.

```bash
mise install
```

## Global development shortcut

```bash
ln -s "$(pwd)/bin/wpr" "${HOME:-/home/$USER}/bin/wpr-dev"
```

## Publishing

> IMPORTANT
>
> When a pull request is merged into `main`, the release workflow creates or updates a draft GitHub release
> using the version defined in `wpr.usage.kdl`.
> Review and publish the draft release manually to make the package available.
>
> If a release is already published for the same version, the workflow fails to avoid overwriting it.

## Versioning

| Change type                                                   | Bump      |
|---------------------------------------------------------------|-----------|
| Breaks compatibility with the previous version                | **MAJOR** |
| Adds functionality without breaking compatibility             | **MINOR** |
| Fixes or improves behavior without changing the public API    | **PATCH** |
