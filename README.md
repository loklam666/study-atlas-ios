# Study Atlas for iPhone

A native SwiftUI study programme browser with school and department navigation, searchable curricula, cohort charts, side-by-side comparison and personal shortlists. Requires iOS 17 or later. Uses system materials on older versions and the system glass API where available.

## Try it with sample data

Use a Mac with Xcode 26, the iOS SDK, a supported iPhone simulator and Python 3. The repository uses only system frameworks and a small Python build step.

1. Run `python3 Build/project.py --verify` to check the Xcode project.
2. Run `bash Build/ios.sh simulator` to create an isolated example catalog, exercise PDF navigation and render the example screens. Screenshots are written to `out/previews`.
3. Run `bash Build/ios.sh device` to compile an unsigned arm64 device executable. It is a build input without accounts, a sample catalog or any institution's configuration. It requires packaging and signing before it can run on a device.

The generated fixtures use fictional institutions and example values. Simulator previews are gated at compile time. A release build will never grant a simulated identity. The default device build has no configured backend.

## Responsibilities

- `Domain` and `Catalog` handle normalisation, campus-level ranks, search, local SQLite reads and cohort matching.
- `Session` and `Transport` handle session restoration, token refresh and role checks.
- `Plan` and `Model` coordinate isolated workspaces, snapshot reuse and revision conflicts.
- `Delivery`, `Sheet` and `SimpleReport` generate local files with a restricted set of fields.

Provide deployment-specific resources outside this repository. The included workflow only checks the public example. To add or remove a source file, regenerate the project using `python3 Build/project.py`.
