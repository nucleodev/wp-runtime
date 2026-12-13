# Package development guide

## Development environment setup

### Installing mise

Install and activate mise using the [official installation guide](https://mise.jdx.dev/installing-mise.html).

### Installing project dependencies

> On first use, run `mise trust` before running `mise install`.

```bash
mise install
```

After installing dependencies, mise normally runs the `setup` post-install hook. It creates a root `.env` from
`.env.example` if one is not already present, configures the local Git hooks with `hk`, and may configure the
project's Docker Compose plugin. To avoid conflicts with `hk`, the setup removes an existing repository-local
`core.hooksPath` setting. Review that setting before installation if you use custom Git hooks.

## Development shortcut

When mise is activated, the project configuration provides the `wpr-dev` shell alias for the checkout's `bin/wpr`.

Images built by the checkout get a `-dev` tag suffix (for example, `php8.3-node22-dev`) and the
`wp-runtime.build.environment=development` label, so they never replace the images of an installed `wpr`.

Optionally, create a global symlink from the repository root if you prefer a command outside the activated project:

```bash
mkdir -p "${HOME:-/home/$USER}/bin"
ln -s "$(pwd)/bin/wpr" "${HOME:-/home/$USER}/bin/wpr-dev"
```

Ensure that directory is on your `PATH`.

## Validate changes

From the repository root, run:

```bash
mise run format --check
mise run shellcheck
```

The first command checks shell formatting without changing files; run `mise run format` to apply formatting.
The ShellCheck task checks Git-tracked shell scripts. The installed pre-commit hook also runs shfmt and ShellCheck;
it can apply formatting fixes and stage them.

## Submit a change

1. Create a branch for your change from `main`, named `<type>/<short-description>` in kebab-case (for example,
   `fix/decouple-container-credentials`).
2. Make your changes and run the relevant validation commands above.
3. Push your branch and open a pull request targeting `main`, describing the change and how you validated it.

Use one of the following branch types:

| Type        | Use for                                                     |
|-------------|-------------------------------------------------------------|
| `feat/`     | New functionality                                           |
| `fix/`      | Bug fixes                                                   |
| `docs/`     | Documentation-only changes                                  |
| `refactor/` | Code changes that neither fix a bug nor add functionality   |
| `chore/`    | Maintenance, such as tooling, dependencies, CI, and release |

## Publishing

After a pull request is merged into `main`, the release workflow reads the version from `wpr.usage.kdl`:

- If a stable release for that version is already published, the workflow succeeds without creating a release.
- If a draft exists, the workflow builds the package and updates the draft. If its tag already exists, the tag must
  point to the commit being packaged; otherwise the workflow fails to prevent a mismatch.
- If neither a release nor a tag exists, the workflow builds the package and creates a draft.
- If the tag exists without a release, a published prerelease uses the version, or GitHub cannot be queried, the
  workflow fails and requires investigation.

Update the version when you are ready to prepare a new release; changes can accumulate on `main` in the meantime.
Review the draft and publish it manually. An already published package is never replaced by the workflow.

## Versioning

| Change type                                                   | Bump      |
|---------------------------------------------------------------|-----------|
| Breaks compatibility with the previous version                | **MAJOR** |
| Adds functionality without breaking compatibility             | **MINOR** |
| Fixes or improves behavior without changing the public API    | **PATCH** |

While the version is `0.x`, the public API is not considered stable: changes that break compatibility bump the
**MINOR** version (for example, `0.1.8` to `0.2.0`), and all other changes bump the **PATCH** version.
