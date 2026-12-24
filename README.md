# SimpleSnapshotTesting

English · [Deutsch](README_DE.md)

A local Swift package for XCTest and Swift Testing in the iOS Simulator
(iOS 17+, Swift 6.2+, Xcode 26+). In Xcode, choose **File → Add Package
Dependencies → Add Local**, open the `SimpleSnapshotTesting` folder, and
link the product to your test target only.

## Usage

Your test creates the `UIImage`. Mark the test method with `@MainActor`
for XCTest or `@Test @MainActor` for Swift Testing.

```swift
import SimpleSnapshotTesting

// Inside the test method:
assertSnapshot(image, named: "LoginView") // Default: .spatial
assertSnapshot(icon, named: "LoginIcon", comparison: .exact)
```

Calling `assertSnapshot` from `Login/LoginTests.swift` stores the reference
at `Login/__ReferenceSnapshots__/LoginView.png`. Omit the file extension.
Names must be unique within each directory, ignoring case. The package
does not append numbers or test names. If you wrap `assertSnapshot` in a
helper, forward the caller's `#fileID`, `#filePath`, `#function`, `#line`,
and `#column` using default arguments.

## Image comparison

**All calls that omit `comparison` now use `.spatial`, including existing calls.**
In normal mode, the package automatically replaces the reference with the
current image when it tolerates a difference. Set `SNAPSHOT_READ_ONLY=true`
for a first run without writing references. Use `comparison: .exact` to
keep the previous strict behavior.

Both methods compare sRGB pixels with 8 bits per RGBA channel and
premultiplied alpha. PNG compression, metadata, and UIKit scale factors
alone do not affect the result. Different pixel dimensions always count
as a significant change. With `.exact`, a single changed pixel is enough.

With `.spatial`, the difference for each pixel is the largest absolute
difference across its four channels (0 to 255). A change is significant
if any of the following conditions is met:

- One pixel differs by more than 80 levels.
- At least 32 consecutive pixels in a row or column each differ by more
  than 20 levels.
- In any 8 × 8 pixel area, at least 40 pixels each differ by more than
  20 levels.

The algorithm does not interpret image content. It may tolerate subtle
intentional color changes, and small changes can accumulate over successive
updates. Use `.exact` for color-sensitive tests.

For existing Display P3 references, `UIImage.pngData()` can round values
differently from direct conversion to sRGB. If an upright image with
floating-point color channels differs, the package also compares it via
UIKit's PNG encoding before applying the selected comparison rule.
New references use 8-bit sRGB.

## Modes

| Mode | Missing reference | Tolerated difference | Significant change |
|---|---|---|---|
| Normal | Create PNG, pass | Replace PNG, pass | Fail, keep original |
| `record: true` or `SNAPSHOT_RECORD=true` | Create PNG, pass | Replace PNG, pass | Replace PNG, pass |
| CI detected or `SNAPSHOT_READ_ONLY=true` | Fail | Pass, keep original | Fail, keep original |

The package never rewrites identical images or replaces corrupt references
or Git LFS pointers, even in record mode. Configure Git LFS in the project
that uses the package.

```swift
// Use once to accept an intentional change, then remove record: true.
assertSnapshot(image, named: "LoginView", record: true)
```

## CI and environment variables

The package automatically switches to read-only mode if the **test process**
sees at least one of the following:

- `CI`, `GITLAB_CI`, or `GITHUB_ACTIONS` is set to `true` (case-insensitive)
  or `1`.
- `JENKINS_URL` has a nonempty value.

Read-only mode takes precedence over `record: true` and `SNAPSHOT_RECORD=true`.
The simulator does not always inherit the CI runner's environment variables.
If they do not reach the test process, explicitly set `SNAPSHOT_READ_ONLY=true`
in the Xcode scheme or test plan used for CI.

To coordinate snapshot name registration across parallel test processes,
give them the same `SNAPSHOT_RUN_ID`, unique to that run. Otherwise, the
package uses `XCTestSessionIdentifier` or, if unavailable, a process-local
identifier. Registration uses temporary files outside the reference directory.

## Failure diagnostics

New references store versioned JSON in the PNG `Description` field.
When available, it includes iOS and Xcode versions and build numbers,
simulator model, screen resolution and scale, image scale, language,
region, appearance, and Dynamic Type. The package does not embed the
source path or the full process environment in the PNG.

If your test forces a particular appearance, such as Dark Mode for one
view, pass the traits used to render it. Otherwise, the package uses the
current trait collection at the call site. The image itself does not
provide this information.

```swift
assertSnapshot(image, named: "LoginDark", traits: view.traitCollection)
```

On failure, Xcode shows environment changes at the call site. These are
diagnostic clues, not proof of the cause or a reason to pass the test.
Existing PNGs without metadata still work.

The test report includes `failed.png`, `reference.png` if readable,
`difference.png` with changes highlighted in pink if the dimensions match,
and `comparison.json`. The JSON report includes the comparison mode and,
for spatial comparisons, the maximum channel difference, longest run, and
highest count in an 8 × 8 area. For tolerated differences, the test log
shows these metrics and whether the reference was updated.

## Running the package tests

Run the following command from the package directory, choosing an installed
simulator destination:

```sh
xcodebuild test -scheme SimpleSnapshotTesting \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5'
```
