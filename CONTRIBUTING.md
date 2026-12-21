# Contributing to Genbox projects

Use the repository's issue templates to report a bug or suggest a feature. Feature requests are open to
[sponsors](https://github.com/sponsors/Genbox). For bug reports, include the version, environment, and steps needed to
reproduce the issue.

For pull requests, describe the change and how you verified it. Follow the project's local contribution guide when one
is available.

## Build, test, and benchmark

Genbox projects use [Genbox.Sdk](https://github.com/Genbox/Sdk). Use the .NET SDK pinned in `global.json`. The project
SDKs and Builder come from NuGet.org.

`dotnet Build.cs` runs Builder with the settings in the repository's `Build.cs`. Everything after `--` goes to Builder.

```powershell
dotnet Build.cs -- test --configuration Debug
dotnet Build.cs -- pack --configuration Release
dotnet Build.cs -- benchmark
dotnet Build.cs -- list
```

`build` compiles the configured solutions. `test` also runs the default tests. Neither creates packages.
Use `pack` to build, test and package the declared outputs. Add `--binlog` to diagnose a build locally.
A test action with a `Group` runs only when selected, for example
`dotnet Build.cs -- test --group live`. Use `list` to see all actions or `list --group live` for one group.
You can also run the .NET CLI directly.

```powershell
dotnet build MyLibrary.slnx -c Debug
dotnet test --project Src/MyLibrary.Tests/MyLibrary.Tests.csproj -c Debug
```

To select one test, append `--filter-method` with its fully qualified name to the project test command.

When dependencies change, local builds can update `packages.lock.json`. Review and commit the changes. Run
`dotnet Build.cs -- test --continuous-integration` to check the locks as CI does.

Benchmarks build in Release. Use fixed inputs and return or consume the results so the compiler keeps the work you
intend to measure. Compare runs from the same machine
only. [Builder benchmark configuration](https://github.com/Genbox/Sdk/blob/main/Docs/Builder.md#benchmarks)

## Projects and names

Use the SDK role in each project file. To add a project, create `Src/<Name>/<Name>.csproj` with its role and target
framework, add it to the solution with `dotnet sln MyLibrary.slnx add Src/MyLibrary/MyLibrary.csproj`, and run `dotnet restore`. The managed `global.json` already
pins every SDK role. A test project also needs a `Test` action in `Build.cs`.

Name supporting projects `<BaseProject>.Tests`, `<BaseProject>.Examples`, and `<BaseProject>.Benchmarks` to use the
SDK's sibling reference convention. Keep casing consistent because Linux CI matches files and directories
case-sensitively. The Library, SourceGenerator, Console, and Web roles grant their test and benchmark assemblies access
to internals, and the Console and Web roles also grant it to their examples.

Project files and folders keep the short name, and the SDK prefixes the assembly, the root namespace, and the package ID
with `Genbox.`. [Names](https://github.com/Genbox/Sdk/blob/main/Docs/Project-Configuration.md#names)

Put dependency versions on the `PackageReference` items, and repository-wide build settings in
`Src/Directory.Build.props`. Keep custom `.editorconfig`, `.gitignore`, and `.gitattributes` rules under `Src/`,
because `dotnet Build.cs -- update --apply` replaces the root files. Package versions come from Git tags.
In `Build.cs`, pass each expected package after its solution path, for example
`new Solution("MyLibrary.slnx", Package.Library("Genbox.MyLibrary"))`.

## Framework boundary

Libraries target .NET Standard 2.0. Fill API gaps with polyfills, such as C# extension members, instead of a second
target. Add `net10.0` as a second target only when the library needs an API that cannot be polyfilled, and keep the code
that only one target compiles small, behind conditional compilation. Tests, examples, and benchmarks target .NET 10. A
library that targets `net10.0` can declare Native AOT compatibility for that
target. [Library configuration](https://github.com/Genbox/Sdk/blob/main/Docs/Project-Configuration.md#native-aot-compatibility)

## Application boundaries

Executable applications own their interactions with external state. Parse and validate input, load and validate
configuration, and establish preconditions before calling libraries. Applications also select policy and defaults, wire
dependencies, manage resource lifetimes, and translate failures into appropriate output, logs, responses, or exit codes.

Libraries can rely on documented preconditions established by the application. Keep contract enforcement at the
boundary, and keep internal code focused on its operation.

## Document contracts

Document parameter requirements with `<param>`. Use `<remarks>` for requirements involving multiple parameters or shared
state. Identify which conditions the caller must establish. Use `Debug.Assert` to make important assumptions visible
during development.

```csharp
/// <summary>Reads the payload length from a message header.</summary>
/// <param name="header">A header containing at least four bytes.</param>
/// <remarks>The caller has validated the header length and protocol version.</remarks>
public static int ReadPayloadLength(ReadOnlySpan<byte> header)
{
    System.Diagnostics.Debug.Assert(header.Length >= 4);
    return System.Buffers.Binary.BinaryPrimitives.ReadInt32LittleEndian(header);
}
```

A stricter precondition, weaker guarantee, or narrower set of accepted inputs can break callers even when the signature
stays the same. Update contract documentation and tests with the behavior it describes. Promise specific exceptions or
outcomes only when they are part of the contract.

## Unit tests

Test observable functionality. Give each test a distinct behavior and use representative scenarios, meaningful edge
cases, and outcomes the component owns. Name test classes `<Subject>Tests` and methods
`<Method>_<Scenario>_<ExpectedBehavior>`. A name such as `Create_WithName_ReturnsPersonalizedGreeting` tells the reader
what to expect from the code. Review Verify snapshots as expected output and commit the approved
files. [Test configuration](https://github.com/Genbox/Sdk/blob/main/Docs/Project-Configuration.md#tests-and-reports)