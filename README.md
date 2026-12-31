[![test](https://github.com/actions-mn/setup-flavors/actions/workflows/test.yml/badge.svg)](https://github.com/actions-mn/setup-flavors/actions/workflows/test.yml)

# setup-flavors

> **Deprecated**: use [`actions-mn/setup@v1`](https://github.com/actions-mn/setup) with the
> `extra-flavors` input (plus `github-packages-token` for private flavors) instead.
> It installs Metanorma and the extra flavors together in one cross-platform action.
> This action remains available for workflows that add flavors to an existing
> Ruby/metanorma installation.

Setup extra flavors that aren't come with default `metanorma` installation, like this

```yml
- uses: actions-mn/setup-flavors@v1
  with:
    extra-flavors: nist
    github-packages-token: ${{ secrets.METANORMA_CI_PAT_TOKEN }}
```

Or (to use bundler)

```yml
- uses: actions-mn/setup-flavors@v1
  with:
    extra-flavors: bsi
    github-packages-token: ${{ secrets.METANORMA_CI_PAT_TOKEN }}
    use-bundler: true
```

Or (for public gems)

```yml
- uses: actions-mn/setup-flavors@v1
  with:
    extra-flavors: ribose
```

## Migration

Replace this action with `actions-mn/setup@v1`:

```yml
- uses: actions-mn/setup@v1
  with:
    installation-method: gem
    extra-flavors: bsi
    github-packages-token: ${{ secrets.METANORMA_CI_PAT_TOKEN }}
```

## Platforms

Supported on Linux and macOS runners (including Linux containers).
Windows runners are not supported and fail with a clear error.

> NOTE: this action only works for metanorma from ruby-gems

> NOTE: if `metanorma-cli` installed with `bundle install` make sure to path `use-bundler: true` to the action
