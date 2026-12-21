# The shared workflows

Genbox repositories call these instead of keeping copies.

| File                                                                              | Does                                                         |
|-----------------------------------------------------------------------------------|--------------------------------------------------------------|
| [`workflows/shared-validate.yml`](shared-validate.yml)                            | Builds, tests, packs, and reports coverage                   |
| [`actions/publish-nuget/action.yml`](../actions/publish-nuget/action.yml)         | Signs in to NuGet.org and pushes the validated packages      |
| [`actions/publish-psgallery/action.yml`](../actions/publish-psgallery/action.yml) | Pushes a PowerShell module package to the PowerShell Gallery |

Each repository owns its `ci.yml` and `nuget-publish.yml`. The starter templates in
[Genbox.Sdk](https://github.com/Genbox/Sdk/tree/main/Src/Genbox.Sdk.Templates/Content/Shared/.github/workflows) are the
full callers.

Pin every reference to the full commit SHA of the newest [release](https://github.com/Genbox/.github/releases), with the
version as a comment. The examples below write `<release-sha>` for it.

## Build and test

```yaml
name: CI
on:
  push:
    branches: [main]
  pull_request:
permissions:
  contents: read
jobs:
  validate:
    uses: Genbox/.github/.github/workflows/shared-validate.yml@<release-sha> # 0.1.0
```

The workflow runs the repository's `Build.cs` in Debug and Release on each runner, with the SDK from `global.json`. It
checks out Git LFS files and the full history for MinVer, and caches packages by the lock files under `Src/`.

| Input      | Default             | Effect                                                                                     |
|------------|---------------------|--------------------------------------------------------------------------------------------|
| `runners`  | `["ubuntu-latest"]` | JSON array of distinct runner labels. The first one packs and collects coverage in Release |
| `pack`     | `true`              | Pack and upload the packages. Disable it for repositories that declare no packages         |
| `coverage` | `true`              | Collect coverage. Disable it for repositories without tests                                |

A repository that needs Windows or macOS sets `runners` in its own `ci.yml`:

```yaml
    with:
      runners: '["ubuntu-latest","windows-latest"]'
```

Packing uploads the `nuget-packages` and `powershell-modules` artifacts, whichever the repository declares. On a tag it
also validates the release metadata and requires the version to match the tag.

The workflow owns the concurrency groups. A new run cancels the previous one on the same ref, except on tags. Do not add
a group with the same name in the caller.

## Publish a NuGet release

NuGet trusted publishing identifies the workflow by its file name, so the publish job stays in the repository's own
`nuget-publish.yml` and cannot move to a reusable workflow. It calls the repository's CI workflow, then runs the action:

```yaml
  publish:
    needs: validate
    runs-on: ubuntu-latest
    environment: nuget
    permissions:
      id-token: write
    steps:
      - uses: Genbox/.github/.github/actions/publish-nuget@<release-sha> # 0.1.0
```

The action skips versions that exist, so a rerun finishes a failed release. It needs a .NET SDK on the runner, which the
GitHub-hosted images have.

Before the first release:

- In the repository settings, create the `nuget` environment and allow only tags matching `[0-9]*.[0-9]*.[0-9]*` to
  deploy.
- On NuGet.org, create a [trusted publishing](https://learn.microsoft.com/en-us/nuget/nuget-org/trusted-publishing)
  policy under the `Genbox` account for the repository, the workflow file `nuget-publish.yml`, and the environment
  `nuget`.

## Publish a PowerShell module

Add this job to `nuget-publish.yml`. It runs after the NuGet publish job, because a Gallery version cannot be deleted.

```yaml
  publish-psgallery:
    needs: [validate, publish]
    if: ${{ !contains(github.ref_name, '-') }}
    runs-on: ubuntu-latest
    environment: psgallery
    permissions: {}
    steps:
      - uses: Genbox/.github/.github/actions/publish-psgallery@<release-sha> # 0.1.0
        with:
          module: Genbox.Example
          api-key: ${{ secrets.PSGALLERY_API_KEY }}
```

The action publishes one stable module per repository. It requires the package id to equal `module` and the version to
equal the tag, and it skips a version that exists. It needs PowerShell 7.5 or later, or 7.4 with PSResourceGet 1.1.

Before the first release:

- On the PowerShell Gallery, create an API key with only the **Push** scope and the module id as its glob pattern. The
  Gallery warns only 10 days before a key expires, so plan the rotation.
- In the repository settings, create the `psgallery` environment with the same tag rule as `nuget`, and add the key as
  its environment secret `PSGALLERY_API_KEY`.

[`test-publish-psgallery.ps1`](../scripts/test-publish-psgallery.ps1) rehearses the action against a temporary folder.
Never rehearse against the PowerShell Gallery.

## Release the shared workflows

Merge to `main`, then push a stable version tag without a `v` prefix:

```bash
git tag 0.2.0
git push origin 0.2.0
```

[validate.yml](validate.yml) lints the workflows, requires pinned actions, rehearses the Gallery publish, and then creates
the GitHub release for the tag.

Callers keep their pinned commit until they update it. For the SDK and its starter templates, run
`Scripts/Update-Versions.ps1` in [Genbox.Sdk](https://github.com/Genbox/Sdk), which moves the pins to the new release.
