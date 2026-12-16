# The shared workflows

Genbox repositories call these workflows and actions instead of keeping copies.

| File                                                                      | Does                                                                                                                      |
|---------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------|
| [`workflows/shared-validate.yml`](shared-validate.yml)                    | Builds, tests, packs, and reports coverage and documentation                                                              |
| [`workflows/shared-codeql.yml`](shared-codeql.yml)                        | Compiles the repository for CodeQL and uploads the results                                                                |
| [`actions/setup-dotnet/action.yml`](../actions/setup-dotnet/action.yml)   | Installs the pinned SDK and any extra versions, configures package caching, and reports whether the repository is private |
| [`actions/publish-nuget/action.yml`](../actions/publish-nuget/action.yml) | Signs in to NuGet.org and pushes a package set                                                                            |

Each repository owns its `ci.yml`, `codeql.yml`, and `nuget-publish.yml`, which hold the triggers, permissions, and
inputs. The starter templates
in [Genbox.Sdk](https://github.com/Genbox/Sdk/tree/main/Src/Genbox.Sdk.Templates/Content/Shared/.github/workflows) are
the full callers.

Pin every reference to the full commit SHA of the newest release on
the [releases page](https://github.com/Genbox/.github/releases), and add the version as a comment. The examples below
write `<release-sha>` for it.

```yaml
uses: Genbox/.github/.github/workflows/shared-validate.yml@<release-sha> # 0.1.0
```

The shared jobs restore the project SDKs and Builder from NuGet.org, so callers pass no secrets.

## Configure the CI environment

The starter workflows read these optional repository variables from **Settings → Secrets and variables → Actions →
Variables**.

| Variable             | Default              | Example                                                                   |
|----------------------|----------------------|---------------------------------------------------------------------------|
| `CI_RUNNERS`         | `["ubuntu-latest"]`  | `["windows-latest","ubuntu-latest"]`                                      |
| `CI_DOTNET_VERSIONS` | No extra SDKs        | `11.0.x`, with each additional SDK version on its own line                |
| `CI_LFS`             | `false`              | `true` to download Git LFS files during checkout                          |
| `ENABLE_CODEQL`      | `false`              | `true` to also run CodeQL on pushes and pull requests to main, and weekly |
| `NUGET_USER`         | The repository owner | The NuGet.org username on the trusted publishing policy                   |

`CI_RUNNERS` is a nonempty JSON array of distinct runner labels. Each runner validates Debug and Release. Only the first
runner's Release job creates packages and documentation. CodeQL and publishing also use the first runner, and publishing
waits for all validation jobs.

Use GitHub-hosted runners for untrusted pull requests, since a pull request can run any code.
Restrict self-hosted runners to trusted workflows through runner groups and repository access.
See [hardening for self-hosted runners](https://docs.github.com/en/actions/reference/security/secure-use#hardening-for-self-hosted-runners).

`global.json` selects the SDK. `dotnet Build.cs` needs a .NET 10 SDK or later, since file-based apps arrived with
.NET 10. [Additional SDK versions](https://github.com/actions/setup-dotnet/tree/v6.1.0#using-the-global-json-file-input)
also install their runtimes. Builder installs the tools it needs. A repository with local tools of its own adds a
`dotnet tool restore` step after setup.

## Build and test

```yaml
name: CI
on: [push, pull_request]
permissions:
  contents: read
jobs:
  validate:
    uses: Genbox/.github/.github/workflows/shared-validate.yml@<release-sha>
    with:
      configuration: Release
```

The job runs the repository's `Build.cs`. These inputs change what it does:

| Input                   | Default         | Effect                                                                          |
|-------------------------|-----------------|---------------------------------------------------------------------------------|
| `runner`                | `ubuntu-latest` | Runner label of the job                                                         |
| `configuration`         | `Release`       | `Debug` or `Release`                                                            |
| `dotnet-versions`       | None            | Additional SDKs, one version per line                                           |
| `lfs`                   | `false`         | Downloads Git LFS files during checkout                                         |
| `pack`                  | `false`         | Packs and uploads the packages as the `nuget-packages` artifact                 |
| `release`               | `false`         | Packs with the release checks and requires the package version to equal the tag |
| `coverage`              | `false`         | Uploads a coverage report. It runs when Builder ran, even if Builder failed     |
| `docs`                  | `false`         | Builds the docs action named `api` and uploads its site for download            |
| `pages`                 | `false`         | With `docs`, also uploads the site as the GitHub Pages artifact                 |
| `artifact-suffix`       | `default`       | Distinguishes the artifacts of the jobs in a matrix                             |
| `cache-dependency-path` | None            | Lock file glob for package caching                                              |
| `timeout-minutes`       | `30`            | Time limit of the job                                                           |

Only one job per workflow run may set `pack` or `release`, and only one may set `pages`. These artifacts have fixed
names, so a second upload fails. They upload last, after every other step has succeeded, so rerunning a job that failed
earlier uploads them once.

Test results hold only `.trx` reports. Coverage and documentation are separate downloads. On reruns, these artifacts and
the build logs get an attempt suffix such as `-attempt-2`. Test results, coverage reports, documentation downloads, and
build logs are kept for 14 days. The separate GitHub Pages deployment artifact is kept for 1 day. Packages are kept
for 7 days and release packages for 90 days.

To publish documentation, pass `docs: true` and `pages: true`, and deploy with `actions/deploy-pages` in a later job.
Set the Pages source to **GitHub Actions** and allow release tags in the `github-pages` environment. The starters create
no documentation site.

## Package caching and build logs

NuGet packages are cached across runs when the caller passes `cache-dependency-path`. Only failed jobs in private
repositories upload binary build logs. [Binary logs](https://learn.microsoft.com/en-us/visualstudio/msbuild/obtaining-build-logs-with-msbuild)
can contain environment variables and the imported MSBuild files.

The setup action reads the visibility from the triggering event, or from the GitHub API for scheduled runs, whose event
names no repository. When it cannot tell, build logs stay off.

## Publish a NuGet release

The release workflow of a repository keeps its file name, its tag trigger, and its publish job. NuGet trusted publishing
identifies the workflow by its file name, so the job stays in the repository's own `nuget-publish.yml`.
See [NuGet trusted publishing](https://learn.microsoft.com/en-us/nuget/nuget-org/trusted-publishing).

The workflow calls the repository's CI workflow with `release: true`. The publish job needs `needs: validate`,
`id-token: write`, and `environment: nuget`. It checks out the repository, downloads the package set to
`artifacts/ci/packages`, and runs the publish action:

```yaml
    - uses: Genbox/.github/.github/actions/publish-nuget@<release-sha>
      with:
        user: ${{ vars.NUGET_USER || github.repository_owner }}
```

The action pushes every package, then every symbol package. It skips versions that exist, so a second run finishes a
failed one.

Before the first release, set up both sides of the trust:

- In the repository settings, create the `nuget` environment. Under **Deployment branches and tags**, allow only
  selected tags with the pattern `[0-9]*.[0-9]*.[0-9]*`. A run from any other ref cannot enter the environment.
- On NuGet.org, create a trusted publishing policy for the repository owner, the repository, the workflow file
  `nuget-publish.yml`, and the environment `nuget`. NuGet.org then issues a key only to a run of that workflow in that
  environment.

## CodeQL

Run CodeQL manually with **Run workflow**, or set `ENABLE_CODEQL`. The shared workflow compiles the repository with
Builder's `codeql-build` action and uploads the results. The caller grants `contents: read`, `actions: read`, and
`security-events: write`, and passes `cache-dependency-path`, such as `Src/**/packages.lock.json`.

## Release the shared workflows

After merging to `main`, tag the commit with a stable version without a `v` prefix:

```bash
git tag 0.1.0
git push origin 0.1.0
```

A change that callers must adapt to gets the next major version, such as `2.0.0`.

After validation, the release workflow publishes the release with generated notes. It then moves the series alias, such
as `v1`, to the newest published release of that series, and only forward along `main`. Version tags are protected
against updates and deletion. The `v*` aliases are not, because the workflow moves them.

Rerunning the workflow is safe. A version that already has a stable release skips publication and only updates the
alias. A draft or prerelease of the version, or a failed release lookup, stops the workflow. Alias updates of one series
run one at a time and derive the target from the published releases, so a rerun fixes a stale alias.

The shared workflows run the steps of the setup action inline instead of calling it, because callers require SHA pinning
and a commit cannot pin itself. Change both together.

## Checks

The `Check shared workflows` workflow runs on pull requests and pushes to `main`, and before every release. It lints the
workflows with actionlint and runs [`check-actions.ps1`](../scripts/check-actions.ps1), which:

- requires both public action directories
- validates the action metadata against a pinned GitHub Action schema from SchemaStore
- requires the composite actions and the workflows to pin remote actions and reusable workflows to full commit SHAs and
  Docker images to SHA-256 digests. Local paths beginning with `./` need no pin
- parses the `pwsh` and `bash` scripts of the actions, and the `pwsh` steps of the workflows, which actionlint does not
  check

It replaces GitHub expressions with placeholders before parsing, and does not validate expression syntax or input
references.
